exec {lock}> "$XDG_RUNTIME_DIR/github-runner-image.lock"
flock "$lock"

if ! docker image inspect "$RUNNER_IMAGE" >/dev/null 2>&1; then
  DOCKER_BUILDKIT=0 docker build --cgroup-parent "$RUNNER_SLICE" --tag "$RUNNER_IMAGE" "$RUNNER_BUILD_CONTEXT"
fi
