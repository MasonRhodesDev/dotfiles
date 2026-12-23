{ lib }:
let
  tailscale = import ../../solutions/networking/tailnet/tailscale.nix;
  headful = machine: machine // { traits = machine.traits // { headless = false; }; };
in
configuration:
(configuration.extendModules {
  modules = [
    (lib.setDefaultModuleLocation "solutions/networking/tailnet/tailscale.nix#home" ({ config, lib, pkgs, machine, identity, ... }@args:
      let
        mac = (lib.evalModules {
          modules = [
            { freeformType = lib.types.attrsOf lib.types.anything; }
            { config = tailscale.darwin.home (args // { machine = headful machine; }); }
          ];
        }).config;
      in
      {
        dotfiles = { inherit (mac.dotfiles) credentials; };
        home.activation.tailscaleJoin = lib.mkForce mac.home.activation.tailscaleJoin;
      }))
  ];
}).config
