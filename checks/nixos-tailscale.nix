{ dot, lib }:
let
  identity = import ../private-stub/identity.nix;
  entry = import ../private-stub/machines/stub-nixos.nix;
  flag = "--operator=${entry.user.name}";
  inWheel = { dotfiles.nixos.owner.extraGroups = [ "wheel" ]; };
  sudoRs = { security.sudo-rs.enable = true; };
  ownerIsOperator = { dotfiles.nixos.tailscale.ownerIsOperator = true; };
  moduleOff = { dotfiles.nixos.tailscale.enable = lib.mkForce false; };
  systemWith = modules:
    (dot.machineFrom identity "stub-nixos" "stub-nixos" (entry // {
      nixos.modules = entry.nixos.modules ++ modules;
    })).nixosConfiguration.config;
  result = modules:
    let
      config = systemWith modules;
      inherit (config.systemd) services;
    in
    {
      tailscaled = services ? tailscaled;
      flags = config.services.tailscale.extraSetFlags;
      runs = lib.optional (services ? tailscaled-set)
        (lib.last (lib.splitString "/bin/tailscale " (lib.trim services.tailscaled-set.script)));
    };
  nothingSet = { tailscaled = true; flags = [ ]; runs = [ ]; };
  operatorSet = { tailscaled = true; flags = [ flag ]; runs = [ "set ${lib.escapeShellArg flag}" ]; };
  expect = what: modules: want:
    let got = result modules; in
    lib.optional (got != want) "${what}: got ${builtins.toJSON got}, want ${builtins.toJSON want}";
in
expect "by default the owner is not the operator" [ ] nothingSet
++ expect "an owner in wheel with sudo is not the operator by default" [ inWheel ] nothingSet
++ expect "an owner in wheel with sudo-rs is not the operator by default" [ inWheel sudoRs ] nothingSet
++ expect "ownerIsOperator sets the owner as operator and nothing else" [ ownerIsOperator ] operatorSet
++ expect "with the module off, ownerIsOperator starts and sets nothing" [ ownerIsOperator moduleOff ] { tailscaled = false; flags = [ ]; runs = [ ]; }
