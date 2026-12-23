{ lib, pkgs, stub }:
let
  system = stub.stub-nixos.nixosConfiguration.config;
  services = lib.filterAttrs (name: _: lib.hasPrefix "github-runner-" name) system.systemd.user.services;
  unit =
    if services == { } then throw "check github-runners: stub-nixos has no github-runner service to check"
    else lib.head (lib.attrValues services);
  env = removeAttrs unit.environment [ "DOCKER_HOST" ];
  exports = lib.concatStrings (lib.mapAttrsToList (k: v: "export ${k}=${lib.escapeShellArg v}\n") env);
  runnerVersion = "2.339.1";
  upstream = file: hash: pkgs.fetchurl {
    url = "https://raw.githubusercontent.com/actions/runner/v${runnerVersion}/src/Misc/layoutroot/${file}";
    inherit hash;
  };
  runSh = upstream "run.sh" "sha256-s51+DKkhoxiff+TgovaGtGcZ1MzCZH8VbxRAfsRRfo8=";
  runHelper = upstream "run-helper.sh.template" "sha256-j3fJ92SKbvRy0+XYq3aeaIAyzrdcL1oMbgCYK1tY2sM=";
  shell = "${pkgs.bashInteractive}/bin/bash";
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
  case " $* " in
    *" /github-runner.sh register "*)
      cat > "$LOG/stdin"
      for file in .runner .credentials .credentials_rsaparams; do echo x > "$STATE_DIRECTORY/$file"; done ;;
  esac
  case $1 in
    image) [ -e "$LOG/image" ] ;;
    build) sleep "''${BUILD_SECONDS:-0}"; [ ! -e "$LOG/build-fails" ] || { rm "$LOG/build-fails"; exit 1; }; touch "$LOG/image" ;;
    run)
      status=$(head -n 1 "$LOG/statuses")
      sed -i 1d "$LOG/statuses"
      exit "''${status:-99}" ;;
  esac
  EOF
  cat > "$fakes/systemctl" <<'EOF'
  #!${pkgs.runtimeShell}
  echo "systemctl $*" >> "$LOG/calls"
  EOF
  cat > "$fakes/github-runner-image" <<'EOF'
  #!${pkgs.runtimeShell}
  set -euo pipefail
  PATH=$PATH:${lib.makeBinPath [ pkgs.util-linux ]}
  ${builtins.readFile ../modules/nixos/github-runners/image.sh}
  EOF
  chmod +x "$fakes/docker" "$fakes/systemctl" "$fakes/github-runner-image"
  export XDG_RUNTIME_DIR=$TMPDIR/runtime
  mkdir -p "$XDG_RUNTIME_DIR"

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
  resets() { grep -cxF "systemctl --user reset-failed $RUNNER_UNIT" "$log/calls" || true; }
  literal() { printf '%s' "$1" | sed 's/[][\.*^$]/\\&/g'; }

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
  [ "$(resets)" = 2 ] \
    || fail "the restart counter is reset after each of the 2 completed jobs and not after the failed one, got $(resets)"
  cycle="--rm .*--cgroup-parent $(literal "$RUNNER_SLICE") .*--name $(literal "$RUNNER_CONTAINER") --volume $(literal "$TMPDIR/state:/state:ro $RUNNER_IMAGE /github-runner.sh run")$"
  [ "$(grep '^DOCKER_BUILDKIT= run ' "$log/calls" | grep -c -- "$cycle")" = 3 ] \
    || fail "every cycle runs a fresh --rm container in $RUNNER_SLICE with /state read only"
  [ "$(grep -c "^DOCKER_BUILDKIT=0 build --cgroup-parent $(literal "$RUNNER_SLICE") --tag $(literal "$RUNNER_IMAGE") " "$log/calls")" = 1 ] \
    || fail "a missing image is built once, by the legacy builder, in $RUNNER_SLICE"

  for failing in "" yes; do
    start
    [ -z "$failing" ] || touch "$log/build-fails"
    waiters=()
    for _ in 1 2 3 4 5; do
      BUILD_SECONDS=1 host & waiters+=($!)
    done
    failed=0
    for waiter in "''${waiters[@]}"; do wait "$waiter" || failed=$((failed + 1)); done
    builds=$(grep -c '^DOCKER_BUILDKIT=0 build ' "$log/calls" || true)
    [ "$failed" = "''${failing:+1}" ] || [ "$failed$failing" = 0 ] \
      || fail "five starts at once, first build failing: ''${failing:-no}: $failed of them fail"
    [ "$builds" = "''${failing:+2}" ] || [ "$builds$failing" = 1 ] \
      || fail "five starts at once build the image $builds times, first build failing: ''${failing:-no}"
  done
  grep -qx 'X-RestartIfChanged=false' ${pkgs.writeText "runner-unit" system.systemd.user.units."${lib.head (lib.attrNames services)}.service".text} \
    || { echo "FAIL a switch restarts the runner units itself, all at once"; failures=$((failures + 1)); }

  start 0 75
  touch "$log/image"
  echo one-time-token > "$TMPDIR/token"
  status=0; host || status=$?
  [ "$status" = 75 ] && [ "$(runs)" = 2 ] && [ ! -e "$TMPDIR/token" ] && [ "$(cat "$log/stdin")" = one-time-token ] \
    && ! grep -q one-time-token "$log/calls" \
    && grep -q -- "--name $(literal "$RUNNER_CONTAINER")-register --volume $(literal "$TMPDIR/state:/state") --env " "$log/calls" \
    || fail "a token registers with /state writable, on stdin only, deletes the file, then runs: exits $status with $(runs) runs"

  rollout_fakes=$TMPDIR/rollout-fakes
  mkdir -p "$rollout_fakes"
  cat > "$rollout_fakes/docker" <<'EOF'
  #!${pkgs.runtimeShell}
  echo "docker $*" >> "$LOG/calls"
  failing=$(cat "$LOG/failing")
  case "$*" in
    "container inspect"* | "container ls"* | top*)
      [ -e "$LOG/restarted" ] || [ "$failing" = 0 ] || [[ "$*" != $(cat "$LOG/failing-command")* ]] || {
        echo $((failing - 1)) > "$LOG/failing"
        echo "Cannot connect to the Docker daemon" >&2
        exit 1
      } ;;
  esac
  case $1 in
    container)
      id=$(cat "$LOG/container")
      if [ "$2" = ls ]; then echo "github-runner-x $id"; else echo "$id"; fi ;;
    top)
      polls=$(cat "$LOG/job-polls")
      [ "$polls" = 0 ] || { echo $((polls - 1)) > "$LOG/job-polls"; echo "7 /home/runner/bin/Runner.Worker"; }
      echo "1 /home/runner/bin/Runner.Listener" ;;
    logs) echo "Listening for Jobs" ;;
  esac
  EOF
  cat > "$rollout_fakes/systemctl" <<'EOF'
  #!${pkgs.runtimeShell}
  case "$*" in
    *"ActiveState"*) echo active ;;
    *"MainPID"*) if [ -e "$LOG/restarted" ] || [[ "$*" == *docker.service ]]; then cat "$LOG/current-pid"; else cat "$LOG/old-pid"; fi ;;
    "--user restart github-runner-x.service")
      cat "$LOG/job-polls" > "$LOG/restarted"
      echo second > "$LOG/container" ;;
  esac
  EOF
  printf '#!${pkgs.runtimeShell}\n' > "$rollout_fakes/sleep"
  printf '#!${pkgs.runtimeShell}\n' > "$rollout_fakes/github-runner-image"
  chmod +x "$rollout_fakes"/*
  DOTFILES_DEFINITION=current ${pkgs.coreutils}/bin/sleep 600 & current_pid=$!
  DOTFILES_DEFINITION=earlier ${pkgs.coreutils}/bin/sleep 600 & old_pid=$!

  rollout() {
    start
    : > "$log/err"
    echo "$1" > "$log/failing"
    echo "$2" > "$log/failing-command"
    echo 40 > "$log/job-polls"
    echo first > "$log/container"
    echo $current_pid > "$log/current-pid"
    echo $old_pid > "$log/old-pid"
    status=0
    LOG=$log STATE_DIRECTORY=$TMPDIR/state PATH="$rollout_fakes:$PATH" ROLLOUT_RUNNERS=github-runner-x.service=current \
      ROLLOUT_DOCKER_DEFINITION=current ROLLOUT_REGISTER_TIMEOUT=30 \
      ${pkgs.coreutils}/bin/timeout 120 ${pkgs.runtimeShell} -o errexit -o nounset -o pipefail ${../modules/nixos/github-runners/rollout.sh} > "$log/err" 2>&1 || status=$?
  }
  for command in container top; do
    for errors in 0 5; do
      rollout $errors $command
      [ "$status" = 0 ] && [ "$(cat "$log/restarted")" = 0 ] \
        || fail "docker $command fails $errors times during a job: the rollout exits $status and restarts with $(cat "$log/restarted" 2>&1) polls of the job left"
    done
    rollout 100000 $command
    [ "$status" != 0 ] && [ "$status" != 124 ] && [ ! -e "$log/restarted" ] && grep -q "did not say whether" "$log/err" \
      || fail "docker $command never answers: the rollout exits $status, wants a reported failure with no restart"
  done
  kill $current_pid $old_pid

  home=$TMPDIR/home
  state=$TMPDIR/container-state
  inside=$TMPDIR/inside
  mkdir -p "$inside"

  sed "s|/home/runner|$home|g; s|/state|$state|g" ${../modules/nixos/github-runners/container.sh} > "$TMPDIR/container.sh"
  grep -qxF "cd $home" "$TMPDIR/container.sh" && grep -qF "$state/" "$TMPDIR/container.sh" \
    || { echo "FAIL container.sh no longer uses /home/runner and /state, so this check cannot redirect them"; exit 1; }

  cat > "$inside/setpriv" <<'EOF'
  #!${pkgs.runtimeShell}
  while [[ ''${1-} == --* ]]; do shift; done
  exec "$@"
  EOF
  cat > "$inside/install" <<'EOF'
  #!${pkgs.runtimeShell}
  args=()
  while [ $# -gt 0 ]; do
    case $1 in
      -o | -g) shift 2 ;;
      *) args+=("$1"); shift ;;
    esac
  done
  exec ${pkgs.coreutils}/bin/install "''${args[@]}"
  EOF
  chmod +x "$inside/setpriv" "$inside/install"

  fresh() {
    rm -rf "$log" "$home" "$state"
    mkdir -p "$log" "$home/bin" "$state"
    touch "$log/calls"
    cp ${runSh} "$home/run.sh"
    cp ${runHelper} "$home/run-helper.sh.template"
    cat > "$home/bin/Runner.Listener" <<'EOF'
  #!${shell}
  echo "$*" > "$LOG/args"
  grep '^SigIgn:' /proc/$$/status > "$LOG/sigign"
  case $MODE in
    job) mkdir -p _diag; touch _diag/Worker_1-utc.log ;;
    idle)
      trap 'touch "$LOG/interrupted"; exit 0' INT
      touch "$LOG/ready"
      for _ in {1..200}; do sleep 0.1; done
      exit 1 ;;
  esac
  EOF
    cat > "$home/config.sh" <<'EOF'
  #!${shell}
  echo "$ACTIONS_RUNNER_INPUT_TOKEN" > "$LOG/token"
  for file in $WRITES; do echo x > "$file"; done
  EOF
    chmod +x "$home/run.sh" "$home/run-helper.sh.template" "$home/bin/Runner.Listener" "$home/config.sh"
    chmod u+w "$home/run.sh" "$home/run-helper.sh.template"
    sed -i '1s|.*|#!${shell}|' "$home/run.sh" "$home/run-helper.sh.template"
  }
  container() {
    LOG=$log PATH="$inside:$PATH" ${shell} "$TMPDIR/container.sh" "$@" > "$log/err" 2>&1
  }
  registered() { for file in .runner .credentials .credentials_rsaparams; do echo x > "$state/$file"; done; }

  for expected in "job 0" "nojob 75"; do
    read -r mode want <<< "$expected"
    fresh
    registered
    status=0; MODE=$mode container run || status=$?
    [ "$status" = "$want" ] && [ "$(cat "$log/args")" = "run --once" ] \
      || fail "container run, $mode: exits $status, wants $want after Runner.Listener run --once"
  done

  fresh
  registered
  LOG=$log MODE=idle PATH="$inside:$PATH" env --default-signal=INT --default-signal=QUIT \
    ${shell} "$TMPDIR/container.sh" run > "$log/err" 2>&1 &
  outer=$!
  for _ in {1..100}; do [ -e "$log/ready" ] && break; sleep 0.1; done
  [ -e "$log/ready" ] || fail "container run never started an idle listener"
  read -r _ ignored < "$log/sigign"
  [ $((16#$ignored & 2)) = 0 ] || fail "the listener starts with SIGINT ignored (SigIgn $ignored), so a stop cannot reach it"
  kill -TERM "$outer"
  for _ in {1..50}; do kill -0 "$outer" 2>/dev/null || break; sleep 0.1; done
  if kill -0 "$outer" 2>/dev/null; then
    fail "container run is still up 5 s after SIGTERM"
  else
    status=0; wait "$outer" || status=$?
    [ -e "$log/interrupted" ] && [ "$status" = 75 ] \
      || fail "SIGTERM to container.sh interrupts the idle listener: exits $status"
  fi

  fresh
  status=0; echo one-time-token | WRITES=".runner .credentials .credentials_rsaparams" RUNNER_URL=u RUNNER_NAME=n RUNNER_LABELS= container register || status=$?
  [ "$status" = 0 ] && [ "$(cat "$log/token")" = one-time-token ] && [ "$(ls -A "$state" | wc -l)" = 3 ] \
    || fail "container register: exits $status, wants 0 with all three files in /state"

  fresh
  status=0; echo one-time-token | WRITES=".runner .credentials" RUNNER_URL=u RUNNER_NAME=n RUNNER_LABELS= container register || status=$?
  [ "$status" = 1 ] && [ -z "$(ls -A "$state")" ] \
    || fail "a partial config.sh: exits $status, wants 1 with nothing in /state"

  [ "$failures" = 0 ] || exit 1
  touch $out
''
