set -euo pipefail
cd /home/runner
credentials=(.runner .credentials .credentials_rsaparams)
as_runner=(setpriv --reuid=runner --regid=runner --init-groups)

case "$1" in
  register)
    read -r ACTIONS_RUNNER_INPUT_TOKEN || [ -n "$ACTIONS_RUNNER_INPUT_TOKEN" ]
    export ACTIONS_RUNNER_INPUT_TOKEN
    labels=()
    [ -z "$RUNNER_LABELS" ] || labels=(--labels "$RUNNER_LABELS")
    "${as_runner[@]}" ./config.sh --unattended --replace --url "$RUNNER_URL" --name "$RUNNER_NAME" --work _work "${labels[@]}" < /dev/null
    missing=()
    for file in "${credentials[@]}"; do
      if [ -e "$file" ]; then
        install -m 600 "$file" /state/
      else
        missing+=("$file")
      fi
    done
    if [ "${#missing[@]}" -gt 0 ]; then
      echo "registration did not write: ${missing[*]}" >&2
      exit 1
    fi
    ;;
  run)
    for file in "${credentials[@]}"; do
      install -o runner -g runner -m 600 "/state/$file" "$file"
    done
    exec "${as_runner[@]}" ./run.sh
    ;;
  *)
    echo "usage: $0 register|run" >&2
    exit 2
    ;;
esac
