{
  system = "aarch64-darwin";
  traits = { headless = false; form = "laptop"; profile = "personal"; secrets = "bitwarden-vault"; uses = [ "remote-dev" ]; };
  user = { name = "alex"; home = "/Users/alex"; };
  private.devBox = { hostName = "dev.example.invalid"; tailnetAddress = "dev-tailnet.example.invalid"; user = "alex"; };
  private.claudeMd = ''
    ## This machine
    - Build output goes to the scratch volume, never the home volume.
  '';
  private.forwardOnlyUsers.tunnel = {
    uid = 550;
    authorizedKeys = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEXAMPLEexampleEXAMPLEexampleEXAMPLEexample0 stub-key" ];
    from = [ "192.0.2.10" ];
    permitOpen = [ "127.0.0.1:8080" ];
  };
  private.buildHost = "build-host.example.invalid";
}
