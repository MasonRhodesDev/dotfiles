{ lib, pkgs, machine }:
let
  infisical = import ../_infisical.nix { inherit pkgs machine; };
  given = machine.private.infisicalProjects or { };

  problems = project:
    map (key: "sets no ${key}") (lib.filter (key: (project.${key} or "") == "") [ "projectId" "environment" ])
    ++ map (key: "sets ${key}, which is not an option") (lib.subtractLists [ "projectId" "environment" "path" ] (lib.attrNames project));
  broken = lib.filterAttrs (_: found: found != [ ]) (lib.mapAttrs (_: problems) given);
  projects = removeAttrs given (lib.attrNames broken);

  known = lib.concatStringsSep ", " (lib.attrNames projects);
  scope = alias: project: ''
    ${lib.escapeShellArg alias})
      scope=(${lib.escapeShellArgs [ "--projectId=${project.projectId}" "--env=${project.environment}" ]})
      path=${lib.escapeShellArg (project.path or "")} ;;
  '';

  withoutCredentials = [ "${pkgs.coreutils}/bin/env" ] ++ lib.concatMap (name: [ "-u" name ]) [
    "INFISICAL_TOKEN"
    "INFISICAL_UNIVERSAL_AUTH_CLIENT_ID"
    "INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET"
    "INFISICAL_CLIENT_ID"
    "INFISICAL_CLIENT_SECRET"
  ];
in
{
  inherit projects;

  warnings = lib.mapAttrsToList
    (alias: found: "${machine.name}: private.infisicalProjects.${alias} ${lib.concatStringsSep " and " found}, so infisical-project does not know ${alias}")
    broken;

  command = pkgs.writeScript "infisical-project" ''
    #!${pkgs.runtimeShell} -p
    set -u
    fail() { echo "infisical-project: $*" >&2; exit 2; }

    [ $# -ge 2 ] || fail ${lib.escapeShellArg "usage: infisical-project ALIAS INFISICAL_ARG... (aliases: ${known})"}
    case $1 in
    ${lib.concatStrings (lib.mapAttrsToList scope projects)}
    *) fail "no project named $1 (aliases: "${lib.escapeShellArg known}")" ;;
    esac
    shift

    options=() runs= child= inline= help=
    while [ $# -gt 0 ]; do
      case $1 in
        --) child=1; shift; break ;;
        run) runs=1 ;;
        -c* | --command | --command=*) inline=1 ;;
        -h | --help) help=1 ;;
        --path | --path=*) path= ;;
      esac
      options+=("$1")
      shift
    done
    if [ -n "$runs" ]; then
      if [ -n "$inline" ] || [ -z "$child$help" ]; then
        fail "give run its command after --, as in: run -- COMMAND ARG..., or run -- sh -c 'COMMAND'"
      fi
      set -- ${lib.escapeShellArgs withoutCredentials} "$@"
    fi
    if [ -n "$child" ]; then set -- -- "$@"; else set --; fi

    INFISICAL_TOKEN=$(${infisical.login}) || exit
    export INFISICAL_TOKEN
    exec infisical "''${scope[@]}" ''${path:+"--path=$path"} "''${options[@]}" "$@"
  '';
}
