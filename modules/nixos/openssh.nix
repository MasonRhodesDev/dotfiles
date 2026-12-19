{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.dotfiles.nixos.openssh;
in
{
  options.dotfiles.nixos.openssh = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Run sshd with password login off. Root may log in only with the owner's keys.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.openssh.enable = true;
    services.openssh.settings.PasswordAuthentication = false;
    services.openssh.settings.KbdInteractiveAuthentication = false;
    services.openssh.settings.PermitRootLogin = "prohibit-password";
  };
}
