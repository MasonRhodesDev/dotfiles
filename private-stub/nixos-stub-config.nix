{
  dotfiles.nixos = {
    stateVersion = "25.11";
    diskHealth.devices = [ "/dev/sda" ];
    timeZone = "UTC";
    ownerAuthorizedKeys = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKey000000000000000000000000000000000000000 stub" ];
    tailscale.enable = true;
    owner = {
      rootlessDocker = true;
      androidEmulator.enable = true;
    };
    forwardOnlyUsers.tunnel = {
      authorizedKeys = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKey000000000000000000000000000000000000000 stub" ];
      from = [ "192.0.2.10" ];
      permitOpen = [ "127.0.0.1:8080" ];
    };
    ciUser = {
      enable = true;
      name = "ci";
      githubRunners.runners.example-org = {
        url = "https://github.com/example-org";
        labels = [ "ci-fallback" "ci-large" ];
      };
    };
  };
}
