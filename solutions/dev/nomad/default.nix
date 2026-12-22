{
  name = "Nomad CLI";
  description = "nomad with the address in private.nomad. A set NOMAD_TOKEN is left alone. Otherwise each run reads the token from one of the machine's Infisical projects and passes it to the CLI in its environment, so the token is never in an argument, a file or the store. Inert without private.nomad.";
  platforms = [ "linux" "darwin" ];
  when.secrets = "infisical";
  requires = [ "infisical-projects" ];

  home = { lib, pkgs, machine, ... }:
    let
      infisical = import ../../secrets/runtime/infisical-projects/_projects.nix { inherit lib pkgs machine; };
      nomad = machine.private.nomad or null;
      missing = lib.filter (key: lib.attrByPath (lib.splitString "." key) "" nomad == "") [ "address" "token.project" "token.key" ];
      problem =
        if nomad == null then null
        else if missing != [ ] then "private.nomad sets no ${lib.concatStringsSep " and no " missing}"
        else if !(infisical.projects ? ${nomad.token.project}) then "private.nomad.token.project is ${nomad.token.project}, which private.infisicalProjects does not define"
        else null;

      package = nomad.package or "nomad_2_0";
      unfree = import pkgs.path {
        inherit (pkgs.stdenv.hostPlatform) system;
        config.allowUnfreePackages = [ "nomad" ];
      };
    in
    {
      dotfiles.warnings = lib.optional (problem != null) "${machine.name}: ${problem}, so nomad is not installed";

      home.file.".local/bin/nomad" = lib.mkIf (nomad != null && problem == null) {
        source = import ./_wrapper.nix {
          inherit lib pkgs nomad;
          infisicalProject = infisical.command;
          cli = unfree.${package} or (throw "${machine.name}: private.nomad.package names ${package}, which nixpkgs does not have");
        };
        executable = true;
      };
    };
}
