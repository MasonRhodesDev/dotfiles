{
  dotfiles.nixos = {
    stateVersion = "25.11";
    timeZone = "UTC";
    ownerAuthorizedKeys = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKey000000000000000000000000000000000000000 stub" ];
    tailscale.enable = true;
    ciUser = {
      enable = true;
      name = "ci";
    };
  };
}
