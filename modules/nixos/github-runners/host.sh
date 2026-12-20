credentials=(.runner .credentials .credentials_rsaparams)

docker rm --force "$RUNNER_CONTAINER" "$RUNNER_CONTAINER-register" >/dev/null 2>&1 || true

if ! docker image inspect "$RUNNER_IMAGE" >/dev/null 2>&1; then
  DOCKER_BUILDKIT=0 docker build --cgroup-parent "$RUNNER_SLICE" --tag "$RUNNER_IMAGE" "$RUNNER_BUILD_CONTEXT"
fi

cpus=$RUNNER_CPUS
available=$(nproc)
if [ "$cpus" -gt "$available" ]; then
  cpus=$available
fi

common=(
  --rm --init --user 0
  --cgroup-parent "$RUNNER_SLICE"
  --memory "${RUNNER_MEMORY_MIB}m" --memory-swap "${RUNNER_MEMORY_MIB}m"
  --cpus "$cpus" --pids-limit "$RUNNER_PIDS"
  --label "dotfiles.github-runner=$RUNNER_NAME"
  --env HOME=/home/runner
  --volume "$RUNNER_CONTAINER_SCRIPT:/github-runner.sh:ro"
  --entrypoint /bin/bash
)

if [ -e "$RUNNER_TOKEN_FILE" ]; then
  exec 3< "$RUNNER_TOKEN_FILE"
  rm --force "$RUNNER_TOKEN_FILE"
  docker run -i "${common[@]}" --name "$RUNNER_CONTAINER-register" \
    --volume "$STATE_DIRECTORY:/state" \
    --env RUNNER_URL --env RUNNER_NAME --env RUNNER_LABELS \
    "$RUNNER_IMAGE" /github-runner.sh register <&3
  exec 3<&-
fi

missing=()
for file in "${credentials[@]}"; do
  [ -s "$STATE_DIRECTORY/$file" ] || missing+=("$file")
done

if [ "${#missing[@]}" -eq "${#credentials[@]}" ]; then
  echo "$RUNNER_NAME is not registered. Write a registration token to $RUNNER_TOKEN_FILE to register it." >&2
  exit 0
fi

if [ "${#missing[@]}" -gt 0 ]; then
  echo "$RUNNER_NAME has an incomplete registration in $STATE_DIRECTORY, missing ${missing[*]}. Write a registration token to $RUNNER_TOKEN_FILE and restart the unit to register it again." >&2
  exit "$RUNNER_INCOMPLETE_STATUS"
fi

while true; do
  docker run "${common[@]}" --name "$RUNNER_CONTAINER" \
    --volume "$STATE_DIRECTORY:/state:ro" \
    "$RUNNER_IMAGE" /github-runner.sh run
  systemctl --user reset-failed "$RUNNER_UNIT" || true
done
