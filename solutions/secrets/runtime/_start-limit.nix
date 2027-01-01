{ pkgs }:
pkgs.writeScript "infisical-start-limit" ''
  #!${pkgs.runtimeShell} -p
  set +x
  infisical=$1 child= since=0
  while :; do
    running= found=
    while read -r process parent state; do
      if [ "$process" = "$infisical" ] && [ "''${state:0:1}" != Z ]; then running=1; fi
      if [ "$parent" = "$infisical" ] && [ "$process" != "$$" ]; then found=$process; fi
    done < <(${pkgs.unixtools.ps}/bin/ps -A -o pid=,ppid=,stat=)
    [ -n "$running" ] || exit 0
    if [ "$found" != "$child" ]; then child=$found since=$SECONDS; fi
    if [ -n "$child" ] && [ $((SECONDS - since)) -ge 3 ]; then exit 0; fi
    if [ -z "$child" ] && [ "$SECONDS" -ge 30 ]; then break; fi
    ${pkgs.coreutils}/bin/sleep 0.2
  done
  echo "Infisical did not answer within 30 seconds, so the command was not started" >&2
  kill "$infisical"
''
