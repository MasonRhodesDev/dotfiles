set -euo pipefail
cd /home/runner
credentials=(.runner .credentials .credentials_rsaparams)
as_runner=(setpriv --reuid=runner --regid=runner --init-groups)
no_job_ran=75

case "$1" in
  register)
    read -r ACTIONS_RUNNER_INPUT_TOKEN || [ -n "$ACTIONS_RUNNER_INPUT_TOKEN" ]
    export ACTIONS_RUNNER_INPUT_TOKEN
    labels=()
    [ -z "$RUNNER_LABELS" ] || labels=(--labels "$RUNNER_LABELS")
    "${as_runner[@]}" ./config.sh --unattended --replace --url "$RUNNER_URL" --name "$RUNNER_NAME" --work _work "${labels[@]}" < /dev/null
    missing=()
    for file in "${credentials[@]}"; do
      [ -s "$file" ] || missing+=("$file")
    done
    if [ "${#missing[@]}" -gt 0 ]; then
      echo "registration did not write: ${missing[*]}" >&2
      exit 1
    fi
    install -m 600 "${credentials[@]}" /state/
    ;;
  run)
    for file in "${credentials[@]}"; do
      install -o runner -g runner -m 600 "/state/$file" "$file"
    done
    set -m
    RUNNER_MANUALLY_TRAP_SIG=1 "${as_runner[@]}" ./run.sh --once &
    listener=$!
    trap 'kill -TERM "$listener" 2>/dev/null || true' TERM INT
    while kill -0 "$listener" 2>/dev/null; do
      wait "$listener" || true
    done
    if compgen -G "_diag/Worker_*.log" >/dev/null; then
      exit 0
    fi
    echo "the runner exited without running a job" >&2
    exit "$no_job_ran"
    ;;
  *)
    echo "usage: $0 register|run" >&2
    exit 2
    ;;
esac
