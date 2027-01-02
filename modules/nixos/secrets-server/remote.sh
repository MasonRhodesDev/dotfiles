read -r client _ <<< "${SSH_CONNECTION:?}"
read -ra request <<< "${SSH_ORIGINAL_COMMAND:-}"
action=${request[0]:-}
logger -t secrets-server-action -- "asked from $client: ${SSH_ORIGINAL_COMMAND:-nothing}"

from_admin=$([[ " $ADMINS " == *" $client "* ]] && echo yes || echo no)

usage() {
  echo "Actions over SSH: status, logs reads|logins|commands, restart, backup, reboot, update <commit>, rollback" >&2
  exit 1
}

case $action in
  status | restart | backup | reboot | rollback) [ ${#request[@]} -eq 1 ] || usage ;;
  logs | update) [ ${#request[@]} -le 2 ] || usage ;;
esac

case $action in
  status | logs | restart | backup | reboot) ;;
  update | rollback)
    if [ "$from_admin" = no ]; then
      echo "$action changes what runs here, so it works only from an admin device or at the keyboard." >&2
      exit 1
    fi
    ;;
  restore | import-key | show-key | show-setup-token | lock-disk | disk-hash)
    if [ "$from_admin" = no ] || [ -n "$KEYBOARD_ONLY" ]; then
      echo "$action works only at the keyboard of the machine." >&2
      exit 1
    fi
    export SECRETS_SERVER_TRUSTED=1
    ;;
  *)
    usage
    ;;
esac

secrets-server "${request[@]}"
