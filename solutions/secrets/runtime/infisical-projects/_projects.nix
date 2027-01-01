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
    set -u +x
    fail() { echo "infisical-project: $*" >&2; exit 2; }

    [ $# -ge 2 ] || fail ${lib.escapeShellArg "usage: infisical-project ALIAS INFISICAL_ARG... (aliases: ${known})"}
    case $1 in
    ${lib.concatStrings (lib.mapAttrsToList scope projects)}
    *) fail "no project named $1 (aliases: "${lib.escapeShellArg known}")" ;;
    esac
    shift

    refuse() { fail "run takes only --options, with each value after =, then -- COMMAND ARG... (COMMAND cannot start with - or contain =)"; }
    names=()
    find_plain_get_names() {
      local words=() plain=
      while [ $# -gt 0 ]; do
        case $1 in
          --plain | --plain=[1tT] | --plain=true | --plain=True | --plain=TRUE) plain=1 ;;
          --plain=*) plain= ;;
          --path | --projectId | --token | --domain | --env | --output | --tags | --org | --profile | --log-destination | --log-format | --log-level | -[olt])
            [ $# -lt 2 ] || shift ;;
          -*) ;;
          *) words+=("$1") ;;
        esac
        shift
      done
      case ''${words[0]-} in secrets-manager | sm) words=("''${words[@]:1}") ;; esac
      [ -z "$plain" ] || [ "''${words[*]:0:2}" != "secrets get" ] || names=("''${words[@]:2}")
    }
    subcommand=()
    case $1 in
      run) subcommand=(run) ;;
      secrets-manager | sm) [ "''${2-}" != run ] || subcommand=("$1" run) ;;
    esac

    if [ ''${#subcommand[@]} = 0 ]; then
      for arg in "$@"; do
        case $arg in
          run) fail "run comes right after the alias, or after secrets-manager" ;;
          agent-proxy) fail "agent-proxy starts commands that would inherit the machine's Infisical token" ;;
        esac
      done
      for arg in "$@"; do
        case $arg in
          --) break ;;
          --path | --path=*) path= ;;
        esac
      done
      find_plain_get_names "$@"
    else
      shift ''${#subcommand[@]}
      options=()
      if [ "$*" = -h ] || [ "$*" = --help ]; then
        set -- "''${subcommand[@]}" "$1"
      else
        while [ $# -gt 0 ] && [ "$1" != -- ]; do
          case $1 in
            --command | --command=*) refuse ;;
            --path)
              [ $# -ge 2 ] || refuse
              path= options+=("--path=$2")
              shift ;;
            --path=*) path= options+=("$1") ;;
            --*) options+=("$1") ;;
            *) refuse ;;
          esac
          shift
        done
        case ''${2-} in "" | -* | *=*) refuse ;; esac
        shift
        set -- "''${subcommand[@]}" "''${options[@]}" -- ${lib.escapeShellArgs withoutCredentials} "$@"
      fi
    fi

    INFISICAL_TOKEN=$(${infisical.login}) || exit
    if [ ''${#subcommand[@]} -gt 0 ]; then ${import ../_start-limit.nix { inherit pkgs; }} $$ > /dev/null & fi
    export INFISICAL_TOKEN
    if [ ''${#names[@]} -gt 0 ]; then
      answer=$(${pkgs.coreutils}/bin/timeout 30 infisical "''${scope[@]}" ''${path:+"--path=$path"} "$@"; status=$?; echo .; exit "$status")
      status=$?
      answer=''${answer%.}
      printf %s "$answer"
      if [ "$status" = 124 ]; then
        echo "infisical-project: Infisical did not answer within 30 seconds" >&2
      elif [ -z "''${answer//$'\n'/}" ]; then
        echo "infisical-project: ''${names[*]} is missing or empty" >&2
        [ "$status" != 0 ] || status=1
      fi
      exit "$status"
    fi
    exec infisical "''${scope[@]}" ''${path:+"--path=$path"} "$@"
  '';
}
