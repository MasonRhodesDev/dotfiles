{
  name = "Infisical secrets provider";
  description = "Reads a named secret from Infisical with the machine identity in ~/.config/infisical/machine.env, and takes only the client id and secret from that file. The name github/packages-token is the secret PACKAGES_TOKEN in the folder /github, outside the folder whose keys the session env writer exports into every shell. Project and environment come from private.infisical in the machine's entry, or, for a credential that private.infisicalCredentials names, from that alias in private.infisicalProjects.";
  platforms = [ "linux" "darwin" ];
  when.secrets = "infisical";
  requires = [ "infisical-sync" ];

  home = { lib, pkgs, machine, ... }:
    let
      infisical = import ./_infisical.nix { inherit pkgs machine; };
      project = if infisical.project == null then { } else infisical.project;
      inherit (import ./infisical-projects/_projects.nix { inherit lib pkgs machine; }) projects;
      elsewhere = machine.private.infisicalCredentials or { };
      placed = lib.filterAttrs (_: alias: projects ? ${alias}) elsewhere;
      select = project: ''
        project=${lib.escapeShellArg (project.projectId or "")} environment=${lib.escapeShellArg (project.environment or "")}'';
      locate = ''
        ${infisical.locate}
        case $name in
        ${lib.concatStrings (lib.mapAttrsToList (name: alias: "${lib.escapeShellArg name}) ${select projects.${alias}} ;;\n") placed)}
        *) ${select project} ;;
        esac
      '';
    in
    {
      dotfiles.warnings = lib.mapAttrsToList
        (name: alias: "${machine.name}: private.infisicalCredentials.\"${name}\" is ${alias}, which private.infisicalProjects does not define, so ${name} is read from the machine's own project")
        (lib.filterAttrs (_: alias: !(projects ? ${alias})) elsewhere);

      dotfiles.credentialProvider.unconfigured =
        if infisical.project == null then "no Infisical project for this machine (private.infisical.projectId and .environment in its entry)" else null;

      dotfiles.credentialProvider.has = pkgs.writeShellScript "infisical-presence" ''
        set +x
        for name in "$@"; do
          ${locate}
          [ -n "$project" ] && [ -n "$environment" ] \
            || { echo "no Infisical project for this machine (private.infisical.projectId and .environment in its entry)" >&2; exit 4; }
        done
        ${infisical.readCredentials} > /dev/null || exit 4
        token=$(${infisical.login}) || exit 3

        declare -A held=() asked=()
        for name in "$@"; do
          ${locate}
          place=$project/$environment$folder
          if [ -z "''${asked[$place]+x}" ]; then
            asked[$place]=1
            keys=$(
              set -o pipefail
              INFISICAL_TOKEN=$token ${infisical.readFolder} "$project" "$environment" "$folder" \
                | ${pkgs.jq}/bin/jq -r '[.[] | select(((.value // .secretValue) // "") != "") | (.key // .secretKey)] | .[]' 2> /dev/null
            ) || { echo "could not read $folder from Infisical (offline, or the identity cannot see it)" >&2; exit 3; }
            while IFS= read -r found; do [ -z "$found" ] || held["$place/$found"]=1; done <<< "$keys"
          fi
          if [ -n "''${held[$place/$key]+x}" ]; then printf '%s\n' "$name"; fi
        done
      '';

      dotfiles.credentialProvider.get = pkgs.writeShellScript "infisical-secret" ''
        set +x
        name=$1
        ${locate}
        fail() { echo "$*" >&2; exit 3; }

        [ -n "$project" ] && [ -n "$environment" ] \
          || fail "no Infisical project for this machine (private.infisical.projectId and .environment in its entry)"
        token=$(${infisical.login}) || exit 3

        INFISICAL_TOKEN=$token ${infisical.readFolder} "$project" "$environment" "$folder" \
          | ${pkgs.jq}/bin/jq -je --arg k "$key" 'first(.[] | select((.key // .secretKey) == $k) | (.value // .secretValue) | select(. != ""))' 2> /dev/null
        read -r fetched found <<< "''${PIPESTATUS[*]}"
        [ "$fetched" = 0 ] || fail "could not read $folder from Infisical (offline, or the identity cannot see it)"
        [ "$found" = 0 ] || fail "Infisical has no $key in $folder"
      '';
    };
}
