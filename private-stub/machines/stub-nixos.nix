{
  system = "x86_64-linux";
  traits = { headless = true; form = "server"; profile = "personal"; secrets = "none"; uses = [ "dev" "agent-hosting" ]; };
  user = { name = "alex"; home = "/home/alex"; };
  nixos.modules = [ ../nixos-stub-hardware.nix ../nixos-stub-config.nix ];
}
