set +x
profile=/nix/var/nix/profiles/system
history=$STATE_DIRECTORY/history
public='' private=''
unreachable=2

record() {
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date --utc +%FT%TZ)" "$1" "$public" "$private" "${2:--}" >> "$history"
  echo "$1 public=$public private=$private system=${2:--}"
}

head_of() {
  local url=${1#git+} revision
  revision=$(git ls-remote --exit-code "$url" "refs/heads/$AUTO_APPLY_BRANCH") || return 1
  printf '%s\n' "${revision%%[[:space:]]*}"
}

reachable() {
  local tries
  for tries in 1 2 3 4 5 6; do
    if head_of "$AUTO_APPLY_FLAKE" >/dev/null && head_of "$AUTO_APPLY_PRIVATE" >/dev/null; then return 0; fi
    if [ "$tries" != 6 ]; then sleep 10; fi
  done
  return 1
}

load_deploy_key() {
  local errors=$HOME/infisical-errors token folder=${AUTO_APPLY_DEPLOY_KEY%/*} key=${AUTO_APPLY_DEPLOY_KEY##*/} held
  if [ ! -r "$AUTO_APPLY_IDENTITY" ]; then
    echo "$AUTO_APPLY_IDENTITY does not exist, so there is no way to read the private repository. Nothing to do."
    exit 0
  fi
  mkdir -p "$HOME/.config/infisical"
  install -m 600 "$AUTO_APPLY_IDENTITY" "$HOME/.config/infisical/machine.env"
  token=$("$AUTO_APPLY_LOGIN")
  if ! held=$(INFISICAL_TOKEN=$token timeout 30 infisical export --format=json --silent \
    --projectId "$AUTO_APPLY_PROJECT" --env "$AUTO_APPLY_ENVIRONMENT" --path "${folder:-/}" 2> "$errors"); then
    if tr -s '[:space:]' ' ' < "$errors" | grep -q "Folder with path .* not found"; then
      echo "Infisical has no folder ${folder:-/}, so there is no way to read the private repository. Nothing to do."
      exit 0
    fi
    echo "could not read ${folder:-/} from Infisical: it is unreachable, or it refused this identity" >&2
    grep -e "Response Code" -e "Message" "$errors" >&2 || true
    exit 1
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
  local before=$1 broken check=/etc/auto-apply/health-check
  sleep "$AUTO_APPLY_SETTLE"
  broken=$(comm -13 <(printf '%s\n' "$before") <(failing_units))
  if [ -n "$broken" ]; then
    echo "these units fail now and did not before: ${broken//$'\n'/ }" >&2
    return 1
  fi
  if ! reachable; then
    echo "the repositories can no longer be reached" >&2
    return "$unreachable"
  fi
  if [ -x "$check" ] && ! timeout 300 "$check"; then
    echo "$check failed" >&2
    return 1
  fi
}

make_default() {
  nix-env --profile "$profile" --set "$1" && "$1/bin/switch-to-configuration" boot
}

roll_back() {
  local running=$1 default=$2
  echo "rolling back to $running" >&2
  activate "$running" || echo "the rollback to $running did not activate cleanly" >&2
  if [ "$(readlink -f "$profile")" != "$default" ]; then
    make_default "$default" || echo "$default could not be made the boot default again" >&2
  fi
}

older_than_retry() { [ $(($(date +%s) - $(date --date "$last_time" +%s))) -ge "$AUTO_APPLY_RETRY" ]; }

outages_of_pair() {
  local result past_public past_private count=0
  while IFS=$'\t' read -r _ result past_public past_private _; do
    if [ "$result $past_public $past_private" = "rolled-back-outage $public $private" ]; then count=$((count + 1)); fi
  done < "$history"
  echo "$count"
}

read_history() {
  local time result past_public past_private past_system
  last_time='' last_result='' last_public='' last_private='' last_system=''
  missing_public='' missing_private='' missing_system=''
  while IFS=$'\t' read -r time result past_public past_private past_system; do
    case $result in
      default-failed) missing_public=$past_public missing_private=$past_private missing_system=$past_system ;;
      applied | default-set | default-replaced) missing_system='' ;;
    esac
    case $result in
      default-set) ;;
      default-replaced) if [ "$last_result" = default-failed ]; then last_result=$result; fi ;;
      *) last_time=$time last_result=$result last_public=$past_public last_private=$past_private last_system=$past_system ;;
    esac
  done < "$history"
}

# shellcheck disable=SC2329
fail_while_default_is_missing() {
  read_history
  if [ -n "$missing_system" ]; then
    echo "$missing_system passed its checks but could not be made the boot default" >&2
    exit 1
  fi
}

chosen_since() {
  local target=$1 running=$2
  if [ "$target" = "$missing_system" ]; then return 1; fi
  if [ "$running" = "$missing_system" ] && [ "$target" = "$last_system" ] && [[ $last_result = rolled-back* ]]; then return 1; fi
}

retry_missing_default() {
  local running
  running=$(readlink -f /run/current-system)
  public=$missing_public private=$missing_private
  if chosen_since "$(readlink -f "$profile")" "$running"; then
    echo "the system profile no longer points at $missing_system, so it does not become the boot default"
    record default-replaced "$missing_system"
  elif make_default "$missing_system"; then
    if [ "$last_result" = default-failed ] && [ "$running" = "$missing_system" ]; then
      record applied "$missing_system"
    else
      record default-set "$missing_system"
    fi
  fi
  read_history
}

touch "$history"
read_history
trap fail_while_default_is_missing EXIT

if [ "$last_result" = switching ] && [ "$(readlink -f "$profile")" = "$last_system" ]; then
  public=$last_public private=$last_private
  echo "an earlier run stopped after $last_system passed its checks, finishing it"
  if make_default "$last_system"; then record applied "$last_system"; else record default-failed "$last_system"; fi
  read_history
else
  if [ "$last_result" = switching ]; then
    public=$last_public private=$last_private
    default=$(readlink -f "$profile")
    echo "an earlier run stopped while switching to $last_system"
    roll_back "$default" "$default"
    record rolled-back "$last_system"
    read_history
  fi
  if [ -n "$missing_system" ]; then retry_missing_default; fi
fi

if [ -n "$AUTO_APPLY_DEPLOY_KEY" ]; then load_deploy_key; fi

public=$(head_of "$AUTO_APPLY_FLAKE") || { echo "could not read $AUTO_APPLY_BRANCH of $AUTO_APPLY_FLAKE" >&2; exit 1; }
private=$(head_of "$AUTO_APPLY_PRIVATE") || { echo "could not read $AUTO_APPLY_BRANCH of $AUTO_APPLY_PRIVATE" >&2; exit 1; }

if [ "$public $private" = "$last_public $last_private" ]; then
  case $last_result in
    applied | rolled-back | default-replaced) exit 0 ;;
    default-failed)
      if [ -n "$missing_system" ]; then exit 1; fi
      ;;
    rolled-back-outage)
      if ! older_than_retry || [ "$(outages_of_pair)" -gt "$AUTO_APPLY_OUTAGE_RETRIES" ]; then exit 0; fi
      ;;
    building | build-failed)
      if ! older_than_retry; then exit 0; fi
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
  if [ -n "$missing_system" ]; then record default-failed "$system"; exit 1; fi
  record applied "$system"
  exit 0
fi

if ! reachable; then
  echo "the repositories cannot be reached, so a switch could not be checked now" >&2
  record postponed "$system"
  exit 1
fi

failing=$(failing_units)
record switching "$system"
verdict=0
if activate "$system"; then healthy "$failing" || verdict=$?; else verdict=1; fi
if [ "$verdict" = 0 ] && make_default "$system"; then
  record applied "$system"
  exit 0
fi
roll_back "$running" "$default"
if [ "$verdict" = "$unreachable" ] && ! reachable; then
  echo "the repositories cannot be reached from $running either, so the network is at fault" >&2
  record rolled-back-outage "$system"
else
  record rolled-back "$system"
fi
exit 1
