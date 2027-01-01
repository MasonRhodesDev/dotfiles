{
  system = "x86_64-linux";
  traits = { headless = false; form = "desktop"; profile = "personal"; secrets = "infisical"; uses = [ "dev" "gaming" ]; hardware = [ "swiftpoint-mouse" "zsa-keyboard" "razer" "xbox-controller" "3d-printer" ]; };
  user = { name = "alex"; home = "/home/alex"; };
  private.xwaylandPrimary = "EXAMPLE-MONITOR";
  private.softMixerNodes = [ "~alsa_output.usb-Example_Headset.*" ];
  private.ssh."example-nas" = { HostName = "nas.example.invalid"; User = "games"; IdentityFile = "~/.ssh/games"; IdentitiesOnly = true; };
  private.remoteScreen = { address = "192.0.2.10"; clients = [ "192.0.2.20" ]; monitor = { connector = "DP-1"; width = 2560; height = 1440; }; };
  private.romCopy = { source = "/srv/roms"; server = "roms@nas.example.invalid"; calendar = "*-*-* 06/4:00:00 Etc/UTC"; };
}
