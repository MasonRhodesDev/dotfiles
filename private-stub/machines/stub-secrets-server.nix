{
  system = "x86_64-linux";
  traits = { headless = true; form = "server"; profile = "personal"; secrets = "none"; uses = [ ]; };
  user = { name = "alex"; home = "/home/alex"; };
  nixos.modules = [ ../nixos-stub-hardware.nix ../nixos-stub-secrets-server.nix ];
}
