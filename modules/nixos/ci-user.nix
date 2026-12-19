{ config, lib, pkgs, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.dotfiles.nixos.ciUser;
in
{
  options.dotfiles.nixos.ciUser = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Create a separate user for continuous integration and agent work, isolated from the owner: its own group, no shared groups, its home readable only to itself, rootless Docker running as this user.";
    };
    name = mkOption {
      type = types.str;
      default = "ci";
      description = "Name of the CI user and its group.";
    };
    homeMode = mkOption {
      type = types.str;
      default = "700";
      description = "The CI user's home directory mode. 700 so the owner cannot read it either.";
    };
    linger = mkOption {
      type = types.bool;
      default = true;
      description = "Keep the CI user's systemd running without a login session, so its rootless daemons stay up.";
    };
    rootlessDocker = mkOption {
      type = types.bool;
      default = true;
      description = "Install Docker in rootless mode under the CI user. The owner gets no docker group.";
    };
    dockerPackage = mkOption {
      type = types.package;
      default = pkgs.docker;
      defaultText = lib.literalExpression "pkgs.docker";
      description = "Which Docker package rootless Docker uses.";
    };
    authorizedKeys = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "SSH public keys allowed to log in as the CI user. Empty leaves the account reachable only through system means.";
    };
  };

  config = lib.mkIf cfg.enable {
    users.groups.${cfg.name} = { };
    users.users.${cfg.name} = {
      isNormalUser = true;
      group = cfg.name;
      home = "/home/${cfg.name}";
      homeMode = cfg.homeMode;
      inherit (cfg) linger;
      autoSubUidGidRange = true;
      extraGroups = [ ];
      openssh.authorizedKeys.keys = cfg.authorizedKeys;
    };

    virtualisation.docker.rootless = lib.mkIf cfg.rootlessDocker {
      enable = true;
      setSocketVariable = true;
      package = cfg.dockerPackage;
    };
  };
}
