{ dot, lib }:
let
  identity = import ../private-stub/identity.nix;
  entry = import ../private-stub/machines/stub-nixos.nix;
  inWheel = { dotfiles.nixos.owner.extraGroups = [ "wheel" ]; };
  systemWith = change: modules:
    (dot.machineFrom identity "stub-nixos" "stub-nixos" (entry // change // {
      nixos.modules = entry.nixos.modules ++ modules;
    })).nixosConfiguration.config;
  setsOperator = config:
    lib.hasInfix "/bin/tailscale set ${lib.escapeShellArg "--operator=${entry.user.name}"}\n" (config.systemd.services.tailscaled-set.script or "");
  withoutOperator = {
    "an owner who is not in wheel" = systemWith { } [ ];
    "an owner in wheel on a machine without sudo" = systemWith { } [ inWheel { security.sudo.enable = false; } ];
    "an owner in wheel whose machine excludes the tailscale solution" = systemWith { exclude = [ "tailscale" ]; } [ inWheel ];
    "an owner in wheel on a machine without tailscaled" = systemWith { } [ inWheel { dotfiles.nixos.tailscale.enable = lib.mkForce false; } ];
  };
in
lib.optional (!setsOperator (systemWith { } [ inWheel ]))
  "an owner in wheel who can use sudo is not the tailscale operator, so activation cannot join the tailnet"
++ lib.concatLists (lib.mapAttrsToList
  (who: config: lib.optional (config.systemd.services ? tailscaled-set || config.services.tailscale.extraSetFlags != [ ]) "${who} gets tailscale set")
  withoutOperator)
