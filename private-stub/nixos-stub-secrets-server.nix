{ lib, ... }:
{
  fileSystems."/".device = lib.mkForce "/dev/mapper/secrets";
  dotfiles.nixos = {
    stateVersion = "25.11";
    timeZone = "UTC";
    tailscale.enable = true;
    secretsServer = {
      enable = true;
      domain = "secrets.example.com";
      admins = [ "192.0.2.10" "2001:db8::10" ];
      writers = [ "192.0.2.20" ];
      readers = [ "192.0.2.30" ];
      shell = {
        keys = [ "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABHNzaDo= stub" ];
        addresses = [ "192.0.2.20" ];
      };
      consoleKeys = [ "root:stub-handle,stub-key,es256,+presence+pin" ];
      update.flake = "git+https://example.com/you/dotfiles";
      backup = {
        recipients = [ "age1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" ];
        target = "vault@nas.example.com";
        hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKey000000000000000000000000000000000000000";
      };
      disk.device = "/dev/disk/by-partlabel/secrets";
    };
  };
}
