{
  dotfiles.nixos = {
    stateVersion = "25.11";
    timeZone = "UTC";
    ownerAuthorizedKeys = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKey000000000000000000000000000000000000000 stub" ];
    tailscale.enable = true;
    owner = {
      rootlessDocker = true;
      androidEmulator.enable = true;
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
