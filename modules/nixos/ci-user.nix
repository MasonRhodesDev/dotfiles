{ config, lib, ... }:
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
      description = "Run a rootless Docker daemon of the CI user's own, with its own socket and data. No docker group is created.";
    };
    authorizedKeys = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "SSH public keys allowed to log in as the CI user. Empty leaves the account reachable only through system means.";
    };
  };

  config = lib.mkIf cfg.enable (lib.mkMerge [{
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
  }
    (lib.mkIf cfg.rootlessDocker {
      dotfiles.nixos.rootlessDocker.users = [ cfg.name ];
    })]);
}
