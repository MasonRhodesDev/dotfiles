{ pkgs }:
let
  fake = name: text: pkgs.writeShellScriptBin name text;
  fakes = [
    (fake "sleep" "")
    (fake "systemctl" "")
    (fake "git" ''
      case $(cat "$FAKE/offline") in
        always) exit 2 ;;
        on-new) [ "$(readlink -f "$FAKE/current")" != "$FAKE/systems/new" ] || exit 2 ;;
      esac
      printf '%s\trefs/heads/main\n' "$(cat "$FAKE/''${3##*/}")"
    '')
    (fake "nix" ''
      echo build >> "$FAKE/builds"
      [ ! -e "$FAKE/outage-in-build" ] || echo always > "$FAKE/offline"
      while [ "$1" != --out-link ]; do shift; done
      ln -sfn "$FAKE/systems/$(cat "$FAKE/target")" "$2"
    '')
    (fake "nix-env" ''ln -sfn "$4" "$2"'')
  ];
  switch = pkgs.writeShellScript "switch-to-configuration" ''
    system=$(dirname "$(dirname "$0")")
    case $1 in
      test)
        ln -sfn "$system" "$FAKE/current"
        [ ! -e "$FAKE/outage-after-switch" ] || echo always > "$FAKE/offline" ;;
      boot)
        [ "$(cat "$FAKE/unbootable")" != "''${system##*/}" ] || exit 1
        echo "''${system##*/}" > "$FAKE/boot" ;;
    esac
  '';
in
pkgs.runCommand "check-auto-apply-outcomes" { nativeBuildInputs = fakes; } ''
  export FAKE=$TMPDIR/fake HOME=$TMPDIR STATE_DIRECTORY=$TMPDIR/state
  export AUTO_APPLY_BRANCH=main AUTO_APPLY_FLAKE=git+https://example.invalid/public AUTO_APPLY_PRIVATE=git+ssh://example.invalid/private
  export AUTO_APPLY_DEPLOY_KEY= AUTO_APPLY_MACHINE=box AUTO_APPLY_RETRY=3600 AUTO_APPLY_OUTAGE_RETRIES=3 AUTO_APPLY_SETTLE=1 AUTO_APPLY_MAX_JOBS=1 AUTO_APPLY_CORES=1
  history=$STATE_DIRECTORY/history
  sed "s|/nix/var/nix/profiles/system|$FAKE/profile|; s|/run/current-system|$FAKE/current|; s|/etc/auto-apply/|$FAKE/etc/|" \
    ${../modules/nixos/auto-apply/apply.sh} > $TMPDIR/apply.sh
  [ "$(grep -c "$FAKE/" $TMPDIR/apply.sh)" = 3 ] || { echo "FAIL apply.sh no longer names the three paths this check redirects"; exit 1; }

  failures=0
  fail() { echo "FAIL $1"; sed 's/^/  history: /' $history; sed 's/^/  said: /' $FAKE/said; failures=$((failures + 1)); }
  fresh() {
    rm -rf $FAKE $STATE_DIRECTORY
    mkdir -p $STATE_DIRECTORY
    for system in old new newer; do
      mkdir -p $FAKE/systems/$system/bin
      cp ${switch} $FAKE/systems/$system/bin/switch-to-configuration
    done
    ln -s $FAKE/systems/old $FAKE/current
    ln -s $FAKE/systems/old $FAKE/profile
    echo none > $FAKE/offline
    echo none > $FAKE/unbootable
    echo old > $FAKE/boot
    echo base > $FAKE/public
    merge new
  }
  merge() { echo $1 > $FAKE/target; echo "revision-of-$1" > $FAKE/private; }
  apply() { status=0; ${pkgs.runtimeShell} -o errexit -o nounset -o pipefail $TMPDIR/apply.sh > $FAKE/said 2>&1 || status=$?; }
  an_hour_later() { sed -i 's/^[^\t]*/2000-01-01T00:00:00Z/' $history; }
  results() { cut -f 2 $history | xargs; }
  last() { tail -n 1 $history | cut -f 2,4 | tr '\t' ' '; }
  running() { basename "$(readlink -f $FAKE/current)"; }

  fresh
  apply
  [ "$status $(last) $(running) $(cat $FAKE/boot)" = "0 applied revision-of-new new new" ] || fail "a good pair is applied"

  fresh
  touch $FAKE/outage-after-switch
  apply
  [ "$status" != 0 ] && [ "$(running)" = old ] && [ "$(cat $FAKE/boot)" = old ] || fail "an outage after the switch rolls back"
  rm $FAKE/outage-after-switch; echo none > $FAKE/offline
  before=$(results)
  apply
  [ "$(results)" = "$before" ] || fail "a pair rolled back for an outage is not tried again at once"
  an_hour_later
  apply
  [ "$status $(last) $(running)" = "0 applied revision-of-new new" ] || fail "a pair rolled back for an outage is tried again later"

  fresh
  touch $FAKE/outage-after-switch
  for _ in {1..8}; do echo none > $FAKE/offline; apply; an_hour_later; done
  [ "$(grep -c switching $history)" = 4 ] || fail "a pair that meets an outage each time is switched to once and tried again 3 times, not $(grep -c switching $history) times in all"
  rm $FAKE/outage-after-switch; echo none > $FAKE/offline
  merge newer
  apply
  [ "$(last)" = "applied revision-of-newer" ] || fail "a newer pair goes ahead after the retries ran out"

  fresh
  echo on-new > $FAKE/offline
  apply
  [ "$status" != 0 ] && [ "$(running)" = old ] || fail "a system that breaks the network is rolled back"
  an_hour_later
  before=$(results)
  apply
  [ "$(results)" = "$before" ] || fail "a system that breaks the network itself is not tried again"

  fresh
  touch $FAKE/outage-in-build
  apply
  [ "$status" != 0 ] && [ "$(running)" = old ] && ! grep -q switching $history || fail "no switch happens while the repositories are out of reach"
  rm $FAKE/outage-in-build; echo none > $FAKE/offline
  apply
  [ "$(last) $(running)" = "applied revision-of-new new" ] || fail "a postponed pair is applied once the repositories answer"

  for next in newer new; do
    fresh
    ln -sfn $FAKE/systems/new $FAKE/current
    ln -sfn $FAKE/systems/new $FAKE/profile
    echo new > $FAKE/unbootable
    printf '2000-01-01T00:00:00Z\tswitching\tbase\trevision-of-new\t%s\n' $FAKE/systems/new > $history
    apply
    [ "$status" != 0 ] && [ "$(last)" = "default-failed revision-of-new" ] || fail "a system that cannot become the boot default is recorded, and the run fails"
    if [ $next = new ]; then
      before=$(results)
      apply
      [ "$status" != 0 ] && [ "$(results)" = "$before" ] || fail "every poll reports the missing boot default without trying again"
      an_hour_later
      echo none > $FAKE/unbootable
    else
      merge newer
    fi
    apply
    [ "$status $(last) $(running) $(cat $FAKE/boot)" = "0 applied revision-of-$next $next $next" ] || fail "after a failed boot default, $next is applied"
  done

  [ "$failures" = 0 ] || exit 1
  touch $out
''
