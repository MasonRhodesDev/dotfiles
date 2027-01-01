{ config, lib, machine, ... }:
let
  inherit (lib) mkOption types;
  nixos = config.dotfiles.nixos;
  cfg = nixos.secretsServer;
  addresses = description: mkOption {
    type = types.listOf (types.strMatching "[0-9a-fA-F.:]+");
    default = [ ];
    inherit description;
  };
  allKeys = lib.concatMap (user: user.openssh.authorizedKeys.keys) (lib.attrValues config.users.users);
  withKeyFiles = lib.attrNames (lib.filterAttrs (_: user: user.openssh.authorizedKeys.keyFiles != [ ]) config.users.users);
  named = key: lib.any (own: lib.hasSuffix own key) cfg.shell.keys;
  byPassword = cfg.shell.secondFactor == "password";
  isHardwareKey = key: lib.any (type: lib.hasInfix "${type} " key) [ "sk-ssh-ed25519@openssh.com" "sk-ecdsa-sha2-nistp256@openssh.com" ];
in
{
  imports = [ ./app.nix ./web.nix ./shell.nix ./backup.nix ./disk.nix ];

  options.dotfiles.nixos.secretsServer = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Make this machine a server for secrets and nothing else. It runs Infisical, and only the addresses named here reach it.";
    };
    domain = mkOption {
      type = types.str;
      example = "secrets.example.com";
      description = "The name clients use in the web address. The machine makes its own certificate for it.";
    };
    interface = mkOption {
      type = types.str;
      default = "tailscale0";
      description = "The only network interface that takes connections.";
    };
    admins = addresses "Addresses that reach the whole web page, the shell and every remote root action. Name only devices on which no agent runs.";
    writers = addresses "Addresses that may log in as a machine, and read and change secrets through the API.";
    readers = addresses "Addresses that may log in as a machine and read secrets through the API.";
    outbound = {
      deny = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "192.0.2.0/24" ];
        description = "IPv4 networks that this machine opens no connection to, such as the one it is plugged into.";
      };
      allow = mkOption {
        type = types.listOf (types.submodule {
          options = {
            address = mkOption { type = types.str; description = "An address inside a denied network."; };
            protocol = mkOption { type = types.enum [ "tcp" "udp" ]; default = "tcp"; description = "The protocol."; };
            port = mkOption { type = types.port; description = "The port."; };
          };
        });
        default = [ ];
        description = "What stays reachable inside the denied networks, such as the name server and the backup target.";
      };
    };
    image = mkOption {
      type = types.package;
      description = "The container image of Infisical. Pinned in this module by digest.";
    };
  };

  config = lib.mkIf cfg.enable {
    dotfiles.nixos = {
      allowUnfree = lib.mkDefault false;
      enableNixLd = lib.mkDefault false;
      networkManager = lib.mkDefault false;
      owner.linger = lib.mkDefault false;
      owner.autoSubUidGidRange = lib.mkDefault false;
    };

    services.tailscale.extraSetFlags = lib.mkIf nixos.tailscale.enable [ "--ssh=false" ];

    networking.nftables.enable = true;
    nix.settings.allowed-users = [ "root" ];
    security.sudo.enable = false;
    security.polkit.enable = lib.mkForce false;
    security.pam.services.su.requireWheel = true;
    systemd.coredump.settings.Coredump.Storage = "none";
    services.journald.settings.Journal = {
      Storage = "persistent";
      MaxRetentionSec = "1year";
    };

    assertions = [
      {
        assertion = cfg.admins != [ ];
        message = "dotfiles.nixos.secretsServer.admins is empty, so nobody could open the admin page.";
      }
      {
        assertion = lib.allUnique (cfg.admins ++ cfg.writers ++ cfg.readers);
        message = "dotfiles.nixos.secretsServer names an address in more than one of admins, writers and readers.";
      }
      {
        assertion = lib.all (key: named key && (byPassword || isHardwareKey key)) allKeys && withKeyFiles == [ ];
        message = "A machine with dotfiles.nixos.secretsServer takes only the SSH keys in shell.keys, and on hardware only unless shell.secondFactor is password.";
      }
      {
        assertion = !nixos.autoApply.enable && nixos.trustedBuildHosts == [ ];
        message = "A machine with dotfiles.nixos.secretsServer must not follow a branch or trust another machine's builds, because whoever can push or sign there would get root.";
      }
      {
        assertion = !nixos.ciUser.enable && !nixos.owner.rootlessDocker && nixos.owner.extraGroups == [ ];
        message = "A machine with dotfiles.nixos.secretsServer runs no CI, no rootless Docker and no owner with extra groups.";
      }
      {
        assertion = !nixos.tailscale.ownerIsOperator;
        message = "A machine with dotfiles.nixos.secretsServer must not let ${machine.user.name} change its tailnet connection.";
      }
    ];
  };
}
