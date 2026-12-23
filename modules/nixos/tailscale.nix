{ config, lib, machine, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.dotfiles.nixos.tailscale;
  owner = machine.user.name;
  groups = [ config.users.users.${owner}.group ]
    ++ lib.mapAttrsToList (_: g: g.name) (lib.filterAttrs (_: g: lib.elem owner g.members) config.users.groups);

  sudo = lib.findFirst (s: s.enable) null [ config.security.sudo config.security.sudo-rs ];
  sudoers = lib.splitString "\n" sudo.configFile;
  grantedTo = line:
    let rule = builtins.match "([^[:space:]]+)[[:space:]]+ALL=\\((ALL|root)(:[^)]*)?\\)[[:space:]]+([A-Z_:]+:[[:space:]]*)?ALL[[:space:]]*" line;
    in if rule == null then null else lib.head rule;
  grantsAll = line: lib.elem (grantedTo line) ([ owner ] ++ map (g: "%${g}") groups);
  mayTakeAway = line: !lib.hasPrefix "Defaults" line && (lib.hasInfix "!" line || builtins.match "[@#]include.*" line != null);
  ownerHasFullSudo = sudo != null
    && (!sudo.execWheelOnly || lib.elem "wheel" groups)
    && lib.any grantsAll sudoers
    && !lib.any mayTakeAway sudoers;
in
{
  options.dotfiles.nixos.tailscale = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Run tailscaled, which holds the tailnet link for this machine. It also sets the owner as the tailscale operator when a sudoers rule lets them run every command as root, as the default rule for wheel does. An owner who has such a rule but no password to use it with still becomes operator, and can then change the tailscale settings and the tailnet connection without one. An owner without such a rule gets no operator. Neither does an owner on a machine whose sudoers negate a command or include another file.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.tailscale.enable = true;
    services.tailscale.extraSetFlags = lib.mkIf (ownerHasFullSudo && lib.elem "tailscale" machine.enabled) [ "--operator=${owner}" ];
  };
}
