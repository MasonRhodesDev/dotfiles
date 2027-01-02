state=/var/lib/secrets-server
backups=/var/lib/secrets-server-backup
profile=/nix/var/nix/profiles/system
units=(postgresql redis-infisical podman-infisical nginx auditd sshd nftables)

die() {
  echo "$*" >&2
  exit 1
}

at_keyboard() {
  [ -z "${SSH_CONNECTION:-}" ] || [ -n "${SECRETS_SERVER_TRUSTED:-}" ] || die "This works only at the keyboard of the machine."
}

answers() {
  for _ in {1..120}; do
    if curl -sf -o /dev/null --max-time 5 http://127.0.0.1:8080/api/status; then return 0; fi
    sleep 2
  done
  return 1
}

works() {
  local unit
  answers || return 1
  for unit in "${units[@]}"; do
    if ! systemctl is-active --quiet "$unit" || [ "$(systemctl show -P ReloadResult "$unit")" != success ]; then
      echo "$unit failed."
      return 1
    fi
  done
}

switch_to() {
  local code=0 some_unit_failed=4
  "$1/bin/switch-to-configuration" switch || code=$?
  [ "$code" = 0 ] || [ "$code" = "$some_unit_failed" ]
}

activate() {
  local rules=etc/systemd/system/audit-rules-nixos.service before
  before=$(readlink -f "/run/current-system/$rules")
  nix-env --profile "$profile" --set "$1" || return
  switch_to "$1" || return
  [ "$before" = "$(readlink -f "$1/$rules")" ] || echo "The audit system is locked until a restart. Run reboot to apply its changes."
}

status() {
  local unit
  for unit in "${units[@]}"; do
    echo "$unit: $(systemctl is-active "$unit" || true)"
  done
  echo "last good backup: $(cat "$backups/last-good" 2> /dev/null || echo none)"
  echo "running system: $(readlink /run/current-system)"
  df -h --output=pcent,avail / | tail -n 1 | { read -r used free; echo "disk: $used used, $free free"; }
}

logs() {
  case ${1:-} in
    reads) journalctl --no-pager -o short-iso -n 200 -t secrets_access ;;
    logins) journalctl --no-pager -o short-iso -n 200 -t sshd -t sshd-session -t login -t secrets-server-action ;;
    commands) ausearch -k session -i --start today 2> /dev/null | grep -F 'type=EXECVE' | tail -n 200 ;;
    *) die "logs needs reads, logins or commands" ;;
  esac
}

update() {
  local commit=${1:-} previous next
  [[ $commit =~ ^[0-9a-f]{40}$ ]] || die "update needs the full commit, 40 characters"
  systemctl start secrets-server-backup.service || die "The backup failed, so nothing was changed."
  previous=$(readlink -f "$profile")
  next=$(nix build --no-link --print-out-paths --no-write-lock-file \
    --override-input private "$PRIVATE" \
    "$FLAKE?rev=$commit#nixosConfigurations.$HOST_NAME.config.system.build.toplevel") || die "The build failed, so nothing was changed."
  if activate "$next" && works; then
    echo "Running $commit."
    return 0
  fi
  activate "$previous" || true
  die "The new version does not work, so the old one is back. If Infisical does not answer now either, restore the backup that was just made."
}

in_background() {
  local failed=0
  systemd-run --quiet --collect --wait --unit secrets-server-change -p Type=oneshot \
    --setenv=SECRETS_SERVER_CHANGE=1 "$0" "$@" || failed=1
  journalctl --no-pager -o cat -u secrets-server-change -n 40
  return "$failed"
}

restore() {
  local file=${1:-} key=${2:-} work
  [ -r "$file" ] && [ -r "$key" ] || die "restore needs a backup file and the age key file"
  work=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '$work'" EXIT
  age --decrypt -i "$key" "$file" | tar -x -C "$work"
  [ -s "$work/infisical.dump" ] || die "The backup holds no database."
  systemctl stop podman-infisical.service
  runuser -u postgres -- dropdb --if-exists infisical
  runuser -u postgres -- createdb -O infisical infisical
  runuser -u postgres -- pg_restore --exit-on-error -d infisical < "$work/infisical.dump"
  systemctl start podman-infisical.service
  answers || die "Infisical does not answer after the restore. Check that its key is the one from paper."
  echo "Restored."
}

import_key() {
  local key
  read -rsp "Infisical's key from paper: " key
  echo
  [[ $key =~ ^[0-9a-f]{32}$ ]] || die "That is not a key of 32 characters from 0-9 and a-f."
  (
    umask 077
    { echo "ENCRYPTION_KEY=$key"; grep -v '^ENCRYPTION_KEY=' "$state/infisical.env"; } > "$state/infisical.env.new"
  )
  mv "$state/infisical.env.new" "$state/infisical.env"
  echo "Kept. Now run restore."
}

lock_disk() {
  local device=${1:-} zero
  [ -b "$device" ] || die "lock-disk needs the encrypted partition"
  [ "$(od -An -tu1 -j4 -N1 /sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c | tr -d ' ')" = 1 ] \
    || die "Secure Boot is off, so the lock would open for any system. Nothing was changed."
  zero=$(printf '0%.0s' {1..64})
  systemd-cryptenroll --wipe-slot=tpm2 --tpm2-device=auto --tpm2-pcrs="7+15:sha256=$zero" "$device"
}

disk_hash() {
  tr '\036' '\n' < /run/log/systemd/tpm2-measure.log \
    | jq -r 'select(.content.eventType == "volume-key") | .digests[] | select(.hashAlg == "sha256") | .digest' | tail -n 1
}

[ "$(id -u)" = 0 ] || die "Root only. Over SSH: ssh root@<this machine> status"

action=${1:-}
shift || true
case $action in
  status) status ;;
  logs) logs "$@" ;;
  restart) systemctl restart podman-infisical.service && answers && echo "Infisical answers." ;;
  backup) systemctl start secrets-server-backup.service && echo "Backup made: $(cat "$backups/last-good")" ;;
  reboot) systemctl reboot ;;
  update)
    if [ -n "${SECRETS_SERVER_CHANGE:-}" ]; then update "$@"; else in_background update "$@"; fi
    ;;
  rollback)
    if [ -n "${SECRETS_SERVER_CHANGE:-}" ]; then
      nix-env --profile "$profile" --rollback
      if ! switch_to "$profile" || ! works; then die "The rollback did not work. Look at status."; fi
    else
      in_background rollback
    fi
    ;;
  restore) at_keyboard; restore "$@" ;;
  import-key) at_keyboard; import_key ;;
  show-key) at_keyboard; sed -n 's/^ENCRYPTION_KEY=//p' "$state/infisical.env" ;;
  show-setup-token) at_keyboard; sed -n 's/^INSTANCE_SETUP_TOKEN=//p' "$state/infisical.env" ;;
  lock-disk) at_keyboard; lock_disk "$@" ;;
  disk-hash) at_keyboard; disk_hash ;;
  *) die "Actions: status, logs, restart, backup, reboot, update, rollback. At the keyboard also: restore, import-key, show-key, show-setup-token, lock-disk, disk-hash" ;;
esac
