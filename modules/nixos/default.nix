{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.dotfiles.nixos;
in
{
  imports = [
    ./build-trust.nix
    ./openssh.nix
    ./tailscale.nix
    ./rootless-docker.nix
    ./ci-user.nix
    ./forward-only-users.nix
    ./github-runners
    ./owner-user.nix
    ./auto-apply
    ./secrets-server
    ./android-emulator
    ./disk-health
  ];

  options.dotfiles.nixos = {
    stateVersion = mkOption {
      type = types.str;
      description = "NixOS release the machine was first installed with. Pins option defaults that changed in later releases.";
    };
    timeZone = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "The IANA time zone the machine runs in. Null to leave the default.";
    };
    ownerAuthorizedKeys = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "SSH public keys the owner connects with. Set on the main user and root. Root is reachable with these keys only, so losing them cuts administrative access. Their private halves must never be on this machine, agent forwarding included, or the owner can log in as root.";
    };
    allowUnfree = mkOption {
      type = types.bool;
      default = true;
      description = "Let unfree packages build. On by default because the dev toolchain uses them.";
    };
    enableNixLd = mkOption {
      type = types.bool;
      default = true;
      description = "Enable programs.nix-ld, which lets unpatched binaries find a loader. On by default because a dev machine runs foreign tools.";
    };
    networkManager = mkOption {
      type = types.bool;
      default = true;
      description = "Manage the network with NetworkManager. Off for machines that configure the network elsewhere.";
    };
    systemdBoot = mkOption {
      type = types.bool;
      default = true;
      description = "Use systemd-boot as the bootloader. Off for machines that boot another way.";
    };
    hostName = mkOption {
      type = types.str;
      description = "The machine's hostname.";
    };
  };

  config = {
    networking.hostName = cfg.hostName;
    system.stateVersion = cfg.stateVersion;

    nix.settings.experimental-features = [ "nix-command" "flakes" ];

    nixpkgs.config.allowUnfree = cfg.allowUnfree;

    boot.loader.systemd-boot.enable = lib.mkIf cfg.systemdBoot true;
    boot.loader.efi.canTouchEfiVariables = lib.mkIf cfg.systemdBoot true;

    time.timeZone = lib.mkIf (cfg.timeZone != null) cfg.timeZone;

    networking.networkmanager.enable = lib.mkIf cfg.networkManager true;

    programs.nix-ld.enable = lib.mkIf cfg.enableNixLd true;

    users.users.root.openssh.authorizedKeys.keys = cfg.ownerAuthorizedKeys;
  };
}
