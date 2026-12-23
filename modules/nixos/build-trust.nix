{ config, lib, identity, ... }:
let
  inherit (lib) mkOption types;
  keys = import ../build-host-keys.nix { inherit lib identity; };
  keyOf = name: keys.${name} or (throw "dotfiles.nixos.trustedBuildHosts names ${name}, which identity.buildHosts does not define");
in
{
  options.dotfiles.nixos.trustedBuildHosts = mkOption {
    type = types.listOf types.str;
    default = [ ];
    description = "Names in identity.buildHosts whose signed builds this machine accepts. Whoever holds the private key of a listed host can put any program in this machine's store, root's included.";
  };

  config.nix.settings.trusted-public-keys = map keyOf config.dotfiles.nixos.trustedBuildHosts;
}
