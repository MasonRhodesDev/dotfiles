{
  name = "Infisical projects";
  description = "infisical-project ALIAS ARG... logs in with the machine identity in ~/.config/infisical/machine.env and runs the infisical CLI against one of the projects that private.infisicalProjects names in the machine's private entry. Nothing from these projects reaches the session env. Inert without that key.";
  platforms = [ "linux" "darwin" ];
  when.secrets = "infisical";
  requires = [ "infisical-sync" ];

  home = { lib, pkgs, machine, ... }:
    let
      infisical = import ./_projects.nix { inherit lib pkgs machine; };
    in
    {
      dotfiles.warnings = infisical.warnings;

      home.file.".local/bin/infisical-project" = lib.mkIf (infisical.projects != { }) {
        source = infisical.command;
        executable = true;
      };
    };
}
