{ pkgs }:
let
  fake = name: text: pkgs.writeShellScriptBin name text;
  fakes = [
    (fake "sleep" "")
    (fake "systemctl" "")
    (fake "git" ''
      case $(cat "$FAKE/offline") in
        always) exit 2 ;;
        on-*) [ "on-$(basename "$(readlink -f "$FAKE/current")")" != "$(cat "$FAKE/offline")" ] || exit 2 ;;
      esac
      printf '%s\trefs/heads/main\n' "$(cat "$FAKE/''${3##*/}")"
    '')
    (fake "nix" ''
      echo build >> "$FAKE/builds"
      [ ! -e "$FAKE/build-fails" ] || exit 1
      [ ! -e "$FAKE/outage-in-build" ] || echo always > "$FAKE/offline"
      while [ "$1" != --out-link ]; do shift; done
      ln -sfn "$FAKE/systems/$(cat "$FAKE/target")" "$2"
    '')
    (fake "nix-env" ''
      [ "$(cat "$FAKE/unsettable")" != "''${4##*/}" ] || exit 1
      ln -sfn "$4" "$2"
    '')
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
  for path in profile current etc/; do
    grep -q "$FAKE/$path" $TMPDIR/apply.sh || { echo "FAIL apply.sh no longer names the path this check redirects to $path"; exit 1; }
  done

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
    echo none > $FAKE/unsettable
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

  cut_off() {
    fresh
    ln -sfn $FAKE/systems/new $FAKE/current
    ln -sfn $FAKE/systems/new $FAKE/profile
    echo new > $FAKE/unbootable
    printf '2000-01-01T00:00:00Z\tswitching\tbase\trevision-of-new\t%s\n' $FAKE/systems/new > $history
    apply
  }

  for next in newer new; do
    cut_off
    [ "$status" != 0 ] && [ "$(last)" = "default-failed revision-of-new" ] || fail "a system that cannot become the boot default is recorded, and the run fails"
    if [ $next = new ]; then
      before=$(results)
      apply
      [ "$status" != 0 ] && [ "$(results)" = "$before" ] || fail "every poll reports the missing boot default without another history line"
      an_hour_later
      echo none > $FAKE/unbootable
    else
      merge newer
    fi
    apply
    [ "$status $(last) $(running) $(cat $FAKE/boot)" = "0 applied revision-of-$next $next $next" ] || fail "after a failed boot default, $next is applied"
  done

  cut_off
  merge newer
  touch $FAKE/build-fails
  apply
  [ "$status" != 0 ] && [ "$(last)" = "build-failed revision-of-newer" ] || fail "a newer pair is built although the boot default is missing"
  before=$(results)
  apply
  [ "$status" != 0 ] && [ "$(results)" = "$before" ] || fail "polls keep failing for the missing boot default after a newer pair failed to build"
  echo none > $FAKE/unbootable
  apply
  [ "$status $(cat $FAKE/boot) $(running)" = "0 new new" ] || fail "the boot default is set later although a newer pair failed to build since"
  builds=$(wc -l < $FAKE/builds)
  apply
  [ "$status $(wc -l < $FAKE/builds)" = "0 $builds" ] || fail "setting the boot default does not make the failed build start over early"
  rm $FAKE/build-fails
  an_hour_later
  apply
  [ "$status $(last) $(cat $FAKE/boot)" = "0 applied revision-of-newer newer" ] || fail "the newer pair is built again later and applied"

  cut_off
  echo revision-of-same > $FAKE/private
  apply
  [ "$status" != 0 ] && [[ " $(results) " != *" applied "* ]] || fail "a newer pair with the same system is not applied while the boot default is missing"
  apply
  [ "$status" != 0 ] || fail "polls keep failing for the missing boot default after a newer pair built the same system"
  echo none > $FAKE/unbootable
  apply
  [ "$status $(last) $(cat $FAKE/boot)" = "0 applied revision-of-same new" ] || fail "a newer pair with the same system is applied once the boot default is set"

  cut_off
  merge newer
  echo on-newer > $FAKE/offline
  apply
  [ "$status $(last) $(running)" = "1 rolled-back revision-of-newer new" ] || fail "a newer pair is rolled back to the system with no boot default"
  apply
  [ "$status" != 0 ] || fail "polls keep failing for the missing boot default after a newer pair was rolled back"
  echo none > $FAKE/unbootable
  apply
  apply
  [ "$status $(cat $FAKE/boot) $(running) $(grep -c switching $history)" = "0 new new 2" ] || fail "the boot default is set after a rollback, and the parked pair stays parked"

  cut_off
  merge newer
  touch $FAKE/build-fails
  apply
  echo none > $FAKE/unbootable
  ln -sfn $FAKE/systems/old $FAKE/current
  apply
  [ "$(cat $FAKE/boot) $(running) $(basename "$(readlink -f $FAKE/profile)")" = "new old new" ] || fail "after a reboot into the previous system, the profile target still becomes the boot default"
  apply
  [ "$status $(cat $FAKE/boot) $(running)" = "0 new old" ] || fail "the missing boot default stays resolved after a reboot into the previous system"

  cut_off
  echo none > $FAKE/unbootable
  ln -sfn $FAKE/systems/old $FAKE/current
  apply
  [ "$status $(last) $(cat $FAKE/boot)" = "0 applied revision-of-new new" ] && [ "$(grep -c switching $history)" = 2 ] || fail "after a reboot into the previous system, the newest pair is switched to and checked again"

  cut_off
  echo none > $FAKE/unbootable
  ln -sfn $FAKE/systems/newer $FAKE/current
  ln -sfn $FAKE/systems/newer $FAKE/profile
  echo newer > $FAKE/boot
  apply
  [ "$status $(cat $FAKE/boot) $(running)" = "0 newer newer" ] || fail "a system that someone switched to by hand is left alone"

  cut_off
  merge newer
  touch $FAKE/build-fails
  apply
  echo none > $FAKE/unbootable
  ln -sfn $FAKE/systems/old $FAKE/profile
  echo old > $FAKE/boot
  apply
  [ "$status $(last) $(cat $FAKE/boot) $(running)" = "0 default-replaced revision-of-new old new" ] || fail "a boot default that someone chose by hand is kept after a newer pair failed to build"
  before=$(results)
  apply
  [ "$status $(results)" = "0 $before" ] || fail "a replaced boot default is recorded once and leaves the failed build parked"

  cut_off
  merge newer
  echo newer > $FAKE/unbootable
  echo new > $FAKE/unsettable
  apply
  [ "$status $(last) $(running) $(basename "$(readlink -f $FAKE/profile)")" = "1 rolled-back revision-of-newer new newer" ] || fail "a rollback that cannot reset the profile leaves it at the newer system"
  apply
  [ "$status" != 0 ] && ! grep -q default-replaced $history || fail "a system that was rolled back does not count as a chosen boot default"
  echo none > $FAKE/unsettable
  apply
  [ "$status $(cat $FAKE/boot) $(basename "$(readlink -f $FAKE/profile)")" = "0 new new" ] || fail "the running system becomes the boot default after a rollback that could not reset the profile"

  cut_off
  AUTO_APPLY_DEPLOY_KEY=/folder/KEY AUTO_APPLY_IDENTITY=$FAKE/absent apply
  [ "$status" != 0 ] && grep -q "Nothing to do" $FAKE/said || fail "polls fail for the missing boot default when there is no deploy key"

  cut_off
  ln -sfn $FAKE/systems/newer $FAKE/current
  printf '2000-01-01T00:00:00Z\tswitching\tbase\trevision-of-newer\t%s\n' $FAKE/systems/newer >> $history
  merge newer
  apply
  [ "$status $(last) $(running)" = "1 rolled-back revision-of-newer new" ] || fail "a newer switch that was cut off is rolled back while the boot default is missing"
  echo none > $FAKE/unbootable
  apply
  [ "$status $(cat $FAKE/boot)" = "0 new" ] || fail "the boot default is set after a newer switch was cut off"

  [ "$failures" = 0 ] || exit 1
  touch $out
''
