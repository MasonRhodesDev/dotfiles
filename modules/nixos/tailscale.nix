{ config, lib, ... }:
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
  };

  config = lib.mkIf cfg.enable {
    services.tailscale.enable = true;
  };
}
