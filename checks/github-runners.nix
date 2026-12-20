{ lib, pkgs, stub }:
let
  system = stub.stub-nixos.nixosConfiguration.config;
  services = lib.filterAttrs (name: _: lib.hasPrefix "github-runner-" name) system.systemd.user.services;
  unit =
    if services == { } then throw "check github-runners: stub-nixos has no github-runner service to check"
    else lib.head (lib.attrValues services);
  env = removeAttrs unit.environment [ "DOCKER_HOST" ];
  exports = lib.concatStrings (lib.mapAttrsToList (k: v: "export ${k}=${lib.escapeShellArg v}\n") env);
in
pkgs.runCommand "check-github-runners" { } ''
  set -u
  ${exports}
  fakes=$TMPDIR/fakes
  log=$TMPDIR/log
  mkdir -p "$fakes"

  cat > "$fakes/docker" <<'EOF'
  #!${pkgs.runtimeShell}
  echo "DOCKER_BUILDKIT=''${DOCKER_BUILDKIT-} $*" >> "$LOG/calls"
  case $1 in
    image) [ -e "$LOG/image" ] ;;
    build) touch "$LOG/image" ;;
    run)
      status=$(head -n 1 "$LOG/statuses")
      sed -i 1d "$LOG/statuses"
      exit "''${status:-99}" ;;
  esac
  EOF
  chmod +x "$fakes/docker"

  failures=0
  fail() { echo "FAIL $1"; sed 's/^/  said: /' "$log/err"; sed 's/^/  call: /' "$log/calls" 2>/dev/null; failures=$((failures + 1)); }

  start() {
    rm -rf "$log" "$TMPDIR/state"
    mkdir -p "$log" "$TMPDIR/state"
    touch "$log/calls"
    printf '%s\n' "$@" > "$log/statuses"
  }
  host() {
    LOG=$log STATE_DIRECTORY=$TMPDIR/state RUNNER_TOKEN_FILE=$TMPDIR/token PATH="$fakes:$PATH" \
      ${pkgs.runtimeShell} -o errexit -o nounset -o pipefail ${../modules/nixos/github-runners/host.sh} 2> "$log/err"
  }
  runs() { grep -c '^DOCKER_BUILDKIT= run ' "$log/calls" || true; }

  [ "${toString unit.serviceConfig.RestartPreventExitStatus}" = "$RUNNER_INCOMPLETE_STATUS" ] \
    || { echo "FAIL RestartPreventExitStatus is not RUNNER_INCOMPLETE_STATUS ($RUNNER_INCOMPLETE_STATUS)"; failures=$((failures + 1)); }
  [ "${unit.serviceConfig.Restart}" = on-failure ] \
    || { echo "FAIL Restart is ${unit.serviceConfig.Restart}, not on-failure"; failures=$((failures + 1)); }

  start
  touch "$log/image"
  status=0; host || status=$?
  [ "$status" = 0 ] && [ "$(runs)" = 0 ] && grep -q "is not registered" "$log/err" \
    || fail "no registration: exits $status with $(runs) runs, wants 0 with none"

  for present in ".runner" ".runner .credentials" ".credentials_rsaparams"; do
    start
    touch "$log/image"
    for file in $present; do echo x > "$TMPDIR/state/$file"; done
    status=0; host || status=$?
    [ "$status" = "$RUNNER_INCOMPLETE_STATUS" ] && [ "$(runs)" = 0 ] && grep -q "incomplete registration" "$log/err" \
      || fail "only $present: exits $status with $(runs) runs, wants $RUNNER_INCOMPLETE_STATUS with none"
  done

  start
  touch "$log/image"
  echo x > "$TMPDIR/state/.runner"; echo x > "$TMPDIR/state/.credentials"; : > "$TMPDIR/state/.credentials_rsaparams"
  status=0; host || status=$?
  [ "$status" = "$RUNNER_INCOMPLETE_STATUS" ] && grep -q "missing .credentials_rsaparams" "$log/err" \
    || fail "an empty .credentials_rsaparams: exits $status, wants $RUNNER_INCOMPLETE_STATUS naming it"

  start 0 0 75
  for file in .runner .credentials .credentials_rsaparams; do echo x > "$TMPDIR/state/$file"; done
  status=0; host || status=$?
  [ "$status" = 75 ] && [ "$(runs)" = 3 ] \
    || fail "three cycles: exits $status with $(runs) runs, wants 75 after 3"
  [ "$(grep '^DOCKER_BUILDKIT= run ' "$log/calls" | grep -c -- "--rm .*--cgroup-parent $RUNNER_SLICE .*--name $RUNNER_CONTAINER --volume $TMPDIR/state:/state:ro $RUNNER_IMAGE /github-runner.sh run$")" = 3 ] \
    || fail "every cycle runs a fresh --rm container in $RUNNER_SLICE with /state read only"
  [ "$(grep -c "^DOCKER_BUILDKIT=0 build --cgroup-parent $RUNNER_SLICE --tag $RUNNER_IMAGE " "$log/calls")" = 1 ] \
    || fail "a missing image is built once, by the legacy builder, in $RUNNER_SLICE"

  [ "$failures" = 0 ] || exit 1
  touch $out
''
