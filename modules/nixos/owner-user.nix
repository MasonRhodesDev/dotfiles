{ config, lib, machine, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.dotfiles.nixos.owner;
in
{
  options.dotfiles.nixos.owner = {
    extraGroups = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Groups the owner is in on top of their own. Empty by default: the owner is never put in wheel here. On a machine the owner must not administer themselves, leave it empty and reach root only through SSH as root.";
    };
    linger = mkOption {
      type = types.bool;
      default = true;
      description = "Keep the owner's user systemd running without a login session.";
    };
    homeMode = mkOption {
      type = types.str;
      default = "700";
      description = "The owner's home directory mode. 700 by default so another normal user on the box cannot read it.";
    };
    autoSubUidGidRange = mkOption {
      type = types.bool;
      default = true;
      description = "Allocate a subuid and subgid range to the owner, so rootless containers can run as them.";
    };
    rootlessDocker = mkOption {
      type = types.bool;
      default = false;
      description = "Run a rootless Docker daemon of the owner's own, with its own socket and data, separate from the CI user's. No docker group is created and root Docker stays off. Needs autoSubUidGidRange.";
    };
  };

  config = {
    dotfiles.nixos.rootlessDocker.users = lib.mkIf cfg.rootlessDocker [ machine.user.name ];

    assertions = [{
      assertion = cfg.rootlessDocker -> cfg.autoSubUidGidRange;
      message = "dotfiles.nixos.owner.rootlessDocker needs dotfiles.nixos.owner.autoSubUidGidRange, because rootless Docker maps container users into the owner's subuid range.";
    }];

    users.users.${machine.user.name} = {
      isNormalUser = true;
      home = machine.user.home;
      homeMode = cfg.homeMode;
      inherit (cfg) linger autoSubUidGidRange;
      extraGroups = cfg.extraGroups;
      openssh.authorizedKeys.keys = config.dotfiles.nixos.ownerAuthorizedKeys;
    };
  };
}
