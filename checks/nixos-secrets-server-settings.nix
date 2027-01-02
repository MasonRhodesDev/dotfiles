{ dot, lib }:
let
  identity = import ../private-stub/identity.nix;
  entry = import ../private-stub/machines/stub-secrets-server.nix;
  configWith = module:
    (dot.machineFrom identity "stub-secrets-server" "stub-secrets-server" (entry // {
      nixos.modules = entry.nixos.modules ++ [ module ];
    })).nixosConfiguration.config;
  failed = module: map (a: a.message) (lib.filter (a: !a.assertion) (configWith module).assertions);
  refuses = what: part: module:
    lib.optional (!lib.any (lib.hasInfix part) (failed module)) "${what} is not refused";
  plainKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKey000000000000000000000000000000000000000 stub";
  phoneKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPhone0000000000000000000000000000000000000";
  onPhone = {
    dotfiles.nixos.secretsServer.shell = { secondFactor = "password"; keys = lib.mkForce [ phoneKey ]; addresses = lib.mkForce [ ]; };
  };
  system = configWith { };
in
map (message: "the example machine fails: ${message}") (failed { })
++ map (message: "a key on the phone with a password fails: ${message}") (failed onPhone)
++ refuses "a password typed on a device with agents" "needs hardware keys" {
  dotfiles.nixos.secretsServer.shell.secondFactor = "password";
}
++ refuses "a plain key as the only factor" "hardware only" { dotfiles.nixos.secretsServer.shell.keys = [ phoneKey ]; }
++ lib.optional (system.services.tailscale.extraSetFlags != [ "--ssh=false" ]) "Tailscale SSH is not switched off"
++ lib.optional system.security.sudo.enable "sudo is on"
++ lib.optional (!system.boot.loader.limine.secureBoot.enable) "Secure Boot is off with an encrypted disk"
++ refuses "a plain SSH key for the owner" "hardware only" { dotfiles.nixos.ownerAuthorizedKeys = [ plainKey ]; }
++ refuses "a plain SSH key for another user" "hardware only" { users.users.extra = { isNormalUser = true; openssh.authorizedKeys.keys = [ plainKey ]; }; }
++ refuses "a file of SSH keys" "hardware only" { users.users.root.openssh.authorizedKeys.keyFiles = [ (builtins.toFile "keys" plainKey) ]; }
++ refuses "following a branch" "must not follow a branch" {
  dotfiles.nixos.autoApply = { enable = true; flake = "git+https://example.com/a"; private = "git+https://example.com/b"; };
}
++ refuses "an owner in wheel" "extra groups" { dotfiles.nixos.owner.extraGroups = [ "wheel" ]; }
++ refuses "a tailnet operator" "tailnet connection" { dotfiles.nixos.tailscale.ownerIsOperator = true; }
++ refuses "an address with two roles" "more than one" { dotfiles.nixos.secretsServer.readers = [ "192.0.2.20" ]; }
++ refuses "no admin" "admins is empty" { dotfiles.nixos.secretsServer.admins = lib.mkForce [ ]; }
++ refuses "a backup to an unknown host" "hostKey" { dotfiles.nixos.secretsServer.backup.hostKey = lib.mkForce null; }
