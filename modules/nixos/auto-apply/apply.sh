profile=/nix/var/nix/profiles/system
history=$STATE_DIRECTORY/history
public='' private=''

record() {
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date --utc +%FT%TZ)" "$1" "$public" "$private" "${2:--}" >> "$history"
  echo "$1 public=$public private=$private system=${2:--}"
}

head_of() {
  local url=${1#git+} revision
  revision=$(git ls-remote --exit-code "$url" "refs/heads/$AUTO_APPLY_BRANCH") || return 1
  printf '%s\n' "${revision%%[[:space:]]*}"
}

load_deploy_key() {
  local token folder=${AUTO_APPLY_DEPLOY_KEY%/*} key=${AUTO_APPLY_DEPLOY_KEY##*/} held
  if [ ! -r "$AUTO_APPLY_IDENTITY" ]; then
    echo "$AUTO_APPLY_IDENTITY does not exist, so there is no way to read the private repository. Nothing to do."
    exit 0
  fi
  mkdir -p "$HOME/.config/infisical"
  install -m 600 "$AUTO_APPLY_IDENTITY" "$HOME/.config/infisical/machine.env"
  token=$("$AUTO_APPLY_LOGIN")
  if ! held=$(INFISICAL_TOKEN=$token timeout 30 infisical export --format=json --silent \
    --projectId "$AUTO_APPLY_PROJECT" --env "$AUTO_APPLY_ENVIRONMENT" --path "${folder:-/}" 2>/dev/null); then
    echo "Infisical accepted the login but has no ${folder:-/} this identity can read. Nothing to do."
    exit 0
  fi
  (umask 077; jq -r --arg key "$key" '.[] | select((.key // .secretKey) == $key) | (.value // .secretValue)' <<< "$held" > "$HOME/deploy-key")
  unset held token
  if ! grep -q . "$HOME/deploy-key"; then
    echo "Infisical has no $key in ${folder:-/}, so there is no way to read the private repository. Nothing to do."
    exit 0
  fi
  export GIT_SSH_COMMAND="ssh -F none -i $HOME/deploy-key -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=30"
}

activate() {
  local status=0
  "$1/bin/switch-to-configuration" test || status=$?
  [ "$status" = 0 ] || echo "switch-to-configuration exited with $status" >&2
  [ "$status" = 0 ] || [ "$status" = 4 ]
}

failing_units() {
  systemctl list-units --plain --no-legend --state=failed,auto-restart | cut -d' ' -f1 | sort
}

healthy() {
  local before=$1 broken check=/etc/auto-apply/health-check tries
  sleep "$AUTO_APPLY_SETTLE"
  broken=$(comm -13 <(printf '%s\n' "$before") <(failing_units))
  if [ -n "$broken" ]; then
    echo "these units fail now and did not before: ${broken//$'\n'/ }" >&2
    return 1
  fi
  for tries in 1 2 3 4 5 6; do
    if head_of "$AUTO_APPLY_FLAKE" >/dev/null && head_of "$AUTO_APPLY_PRIVATE" >/dev/null; then break; fi
    if [ "$tries" = 6 ]; then
      echo "the repositories can no longer be reached" >&2
      return 1
    fi
    sleep 10
  done
  if [ -x "$check" ] && ! timeout 300 "$check"; then
    echo "$check failed" >&2
    return 1
  fi
}

make_default() {
  nix-env --profile "$profile" --set "$1" && "$1/bin/switch-to-configuration" boot
}

roll_back() {
  local system=$1 running=$2 default=$3
  echo "rolling back to $running" >&2
  activate "$running" || echo "the rollback to $running did not activate cleanly" >&2
  if [ "$(readlink -f "$profile")" != "$default" ]; then
    make_default "$default" || echo "$default could not be made the boot default again" >&2
  fi
  record rolled-back "$system"
}

touch "$history"
last_time='' last_result='' last_public='' last_private='' last_system=''
IFS=$'\t' read -r last_time last_result last_public last_private last_system < <(tail -n 1 "$history") || true

if [ "$last_result" = switching ]; then
  public=$last_public private=$last_private
  default=$(readlink -f "$profile")
  if [ "$default" = "$last_system" ]; then
    echo "an earlier run stopped after $last_system passed its checks, finishing it"
    make_default "$last_system"
    record applied "$last_system"
    last_result=applied
  else
    echo "an earlier run stopped while switching to $last_system"
    roll_back "$last_system" "$default" "$default"
    last_result=rolled-back
  fi
fi

if [ -n "$AUTO_APPLY_DEPLOY_KEY" ]; then load_deploy_key; fi

public=$(head_of "$AUTO_APPLY_FLAKE") || { echo "could not read $AUTO_APPLY_BRANCH of $AUTO_APPLY_FLAKE" >&2; exit 1; }
private=$(head_of "$AUTO_APPLY_PRIVATE") || { echo "could not read $AUTO_APPLY_BRANCH of $AUTO_APPLY_PRIVATE" >&2; exit 1; }

if [ "$public $private" = "$last_public $last_private" ]; then
  case $last_result in
    applied | rolled-back) exit 0 ;;
    building | build-failed)
      if [ $(($(date +%s) - $(date --date "$last_time" +%s))) -lt "$AUTO_APPLY_RETRY" ]; then exit 0; fi
      ;;
  esac
fi

at() { printf '%s?ref=%s&rev=%s' "$1" "$AUTO_APPLY_BRANCH" "$2"; }

record building
if ! nix build --store local --max-jobs "$AUTO_APPLY_MAX_JOBS" --cores "$AUTO_APPLY_CORES" \
  --no-write-lock-file --print-build-logs --out-link "$STATE_DIRECTORY/result" \
  --override-input private "$(at "$AUTO_APPLY_PRIVATE" "$private")" \
  "$(at "$AUTO_APPLY_FLAKE" "$public")#nixosConfigurations.\"$AUTO_APPLY_MACHINE\".config.system.build.toplevel"; then
  record build-failed
  exit 1
fi
system=$(readlink -f "$STATE_DIRECTORY/result")
running=$(readlink -f /run/current-system)
default=$(readlink -f "$profile")

if [ "$system" = "$running" ] && [ "$system" = "$default" ]; then
  record applied "$system"
  exit 0
fi

failing=$(failing_units)
record switching "$system"
if activate "$system" && healthy "$failing" && make_default "$system"; then
  record applied "$system"
  exit 0
fi
roll_back "$system" "$running" "$default"
exit 1
