{ pkgs }:
pkgs.writeScript "infisical-start-limit" ''
  #!${pkgs.runtimeShell} -p
  set +x
  infisical=$1
  while [ "$SECONDS" -lt 30 ]; do
    kill -0 "$infisical" 2> /dev/null || exit 0
    while read -r process parent; do
      if [ "$parent" = "$infisical" ] && [ "$process" != "$$" ]; then exit 0; fi
    done < <(${pkgs.unixtools.ps}/bin/ps -A -o pid=,ppid=)
    ${pkgs.coreutils}/bin/sleep 0.2
  done
  echo "Infisical did not answer within 30 seconds, so the command was not started" >&2
  kill "$infisical"
''
