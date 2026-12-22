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

    for arg in "$@"; do
      case $arg in
        --) break ;;
        --path | --path=*) path= ;;
      esac
    done

    INFISICAL_TOKEN=$(${infisical.login}) || exit
    export INFISICAL_TOKEN
    exec infisical "''${scope[@]}" ''${path:+"--path=$path"} "$@"
  '';
}
