{ config, lib, machine, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.dotfiles.nixos.tailscale;
  owner = machine.user.name;
  ownerHasSudo = config.security.sudo.enable && lib.elem owner config.users.groups.wheel.members;
in
{
  options.dotfiles.nixos.tailscale = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Run tailscaled, which holds the tailnet link for this machine. An owner who is in wheel and can use sudo becomes the tailscale operator, so activation can join the tailnet as them.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.tailscale.enable = true;
    services.tailscale.extraSetFlags = lib.mkIf (ownerHasSudo && lib.elem "tailscale" machine.enabled) [ "--operator=${owner}" ];
  };
}
