attempt=$STATE_DIRECTORY/attempt
read -ra runners <<< "$ROLLOUT_RUNNERS"

state_of() { systemctl --user show --property ActiveState --value "$1"; }

started_with() {
  local pid
  pid=$(systemctl --user show --property MainPID --value "$1")
  if [ "$pid" = 0 ]; then return 0; fi
  { tr '\0' '\n' < "/proc/$pid/environ" | sed -n 's/^DOTFILES_DEFINITION=//p'; } 2>/dev/null || true
}

container_of() { docker container inspect --format '{{.Id}}' "${1%.service}" 2>/dev/null || true; }

has_job() {
  local container processes
  container=$(container_of "$1")
  [ -n "$container" ] || return 1
  processes=$(docker top "$container" -eo pid,args 2>/dev/null) || return 1
  [[ $processes == *Runner.Worker* ]]
}

wait_until_idle() {
  if has_job "$1"; then echo "$1 is running a job, waiting for it to finish"; fi
  while has_job "$1"; do sleep 2; done
}

wait_until_registered() {
  local unit=$1 previous=$2 deadline=$((SECONDS + ROLLOUT_REGISTER_TIMEOUT)) container
  while [ "$SECONDS" -lt "$deadline" ]; do
    case $(state_of "$unit") in
      inactive) echo "$unit has no registration to run with"; return 0 ;;
      failed) return 1 ;;
    esac
    container=$(container_of "$unit")
    if [ -n "$container" ] && [ "$container" != "$previous" ] \
      && [[ $(docker logs "$container" 2>&1 || true) == *"Listening for Jobs"* ]]; then
      echo "$unit is registered and listening"
      return 0
    fi
    sleep 1
  done
  return 1
}

github-runner-image

if [ "$(started_with docker.service)" != "$ROLLOUT_DOCKER_DEFINITION" ]; then
  echo "docker.service changed, stopping each runner once it is idle"
  for runner in "${runners[@]}"; do
    unit=${runner%%=*}
    [ "$(state_of "$unit")" = active ] || continue
    wait_until_idle "$unit"
    systemctl --user stop "$unit"
  done
  systemctl --user restart docker.service
fi

for runner in "${runners[@]}"; do
  unit=${runner%%=*} definition=${runner#*=}
  if [ "$(cat "$attempt" 2>/dev/null || true)" != "$runner" ]; then
    case $(state_of "$unit") in
      failed | activating)
        echo "$unit was already failing, leaving it to systemd"
        continue
        ;;
      active) if [ "$(started_with "$unit")" = "$definition" ]; then continue; fi ;;
    esac
  fi
  wait_until_idle "$unit"
  previous=$(container_of "$unit")
  echo "$runner" > "$attempt"
  echo "restarting $unit"
  systemctl --user restart "$unit"
  if ! wait_until_registered "$unit" "$previous"; then
    echo "$unit did not register within $ROLLOUT_REGISTER_TIMEOUT seconds, leaving the remaining runners as they are" >&2
    exit 1
  fi
  rm "$attempt"
done

for runner in "${runners[@]}"; do
  unit=${runner%%=*}
  if [ "$(state_of "$unit")" = active ] && [ "$(started_with "$unit")" != "${runner#*=}" ]; then
    echo "$unit still runs an earlier definition, keeping the old images" >&2
    exit 1
  fi
done

docker image ls --format '{{.Repository}}:{{.Tag}}' "${RUNNER_IMAGE%%:*}" | while read -r image; do
  if [ "$image" != "$RUNNER_IMAGE" ]; then docker image rm "$image" || echo "could not remove $image" >&2; fi
done
