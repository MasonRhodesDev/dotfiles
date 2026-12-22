{ dot, lib }:
let
  identity = import ../private-stub/identity.nix;
  entry = import ../private-stub/machines/stub-nixos.nix;
  cacheKey = "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=";
  trusted = names:
    let
      machine = dot.machineFrom identity "stub-nixos" "stub-nixos" (entry // {
        nixos.modules = entry.nixos.modules ++ [{ dotfiles.nixos.trustedBuildHosts = names; }];
      });
    in
    lib.sort lib.lessThan (lib.unique machine.nixosConfiguration.config.nix.settings.trusted-public-keys);
  expect = what: names: keys:
    lib.optional (trusted names != lib.sort lib.lessThan keys) "${what} trusts ${toString (trusted names)}, not ${toString keys}";
in
expect "a NixOS machine that names no build host" [ ] [ cacheKey ]
++ expect "a NixOS machine that names one build host" [ "stub-gaming-desktop" ] [ cacheKey identity.buildHosts.stub-gaming-desktop ]
++ lib.optional (builtins.tryEval (builtins.deepSeq (trusted [ "nowhere" ]) true)).success
  "a NixOS machine can name a build host that identity.buildHosts does not define"
