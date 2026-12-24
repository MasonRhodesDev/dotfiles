{ lib, pkgs, nomad, infisicalProject, cli }:
let
  inherit (nomad) address token;
  read = [ "${infisicalProject}" token.project "secrets" "get" token.key ]
    ++ lib.optional ((token.path or "") != "") "--path=${token.path}"
    ++ [ "--plain" "--silent" ];
in
pkgs.writeScript "nomad" ''
  #!${pkgs.runtimeShell} -p
  set -u +x

  if [ -z "''${NOMAD_ADDR-}" ]; then NOMAD_ADDR=${lib.escapeShellArg address}; fi
  export NOMAD_ADDR

  if [ -z "''${NOMAD_TOKEN+set}" ]; then
    NOMAD_TOKEN=$(${pkgs.coreutils}/bin/timeout 60 ${lib.escapeShellArgs read} < /dev/null) && [ -n "$NOMAD_TOKEN" ] || {
      echo ${lib.escapeShellArg "nomad: could not read ${token.key} from the Infisical project ${token.project}. Set NOMAD_TOKEN to run without it."} >&2
      exit 3
    }
    export NOMAD_TOKEN
  fi

  exec ${lib.getExe cli} "$@"
''
