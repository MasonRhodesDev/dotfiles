{ config, lib, machine, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.dotfiles.nixos.tailscale;
in
{
  options.dotfiles.nixos.tailscale = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Run tailscaled, which holds the tailnet link for this machine.";
    };
    ownerIsOperator = mkOption {
      type = types.bool;
      default = false;
      description = "Set the owner as the tailscale operator each time tailscaled starts. An operator can change this machine's tailscale settings and its tailnet connection without root, and that includes `tailscale set --ssh`. The owner gets this whatever their groups and sudo rules are. Off sets nothing and clears nothing.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.tailscale.enable = true;
    services.tailscale.extraSetFlags = lib.mkIf cfg.ownerIsOperator [ "--operator=${machine.user.name}" ];
  };
}
