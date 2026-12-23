{ dot, lib }:
let
  identity = import ../private-stub/identity.nix;
  entry = import ../private-stub/machines/stub-nixos.nix;
  owner = entry.user.name;
  inWheel = { dotfiles.nixos.owner.extraGroups = [ "wheel" ]; };
  sudoRs = { security.sudo-rs.enable = true; };
  rule = r: { security.sudo.extraRules = [ ({ commands = [ "ALL" ]; } // r) ]; };
  text = extraConfig: { security.sudo = { inherit extraConfig; }; };
  systemWith = change: modules:
    (dot.machineFrom identity "stub-nixos" "stub-nixos" (entry // change // {
      nixos.modules = entry.nixos.modules ++ modules;
    })).nixosConfiguration.config;
  setsOperator = config:
    lib.hasInfix "/bin/tailscale set ${lib.escapeShellArg "--operator=${owner}"}\n" (config.systemd.services.tailscaled-set.script or "");
  setsNothing = config: !(config.systemd.services ? tailscaled-set) && config.services.tailscale.extraSetFlags == [ ];

  withOperator = lib.mapAttrs (_: systemWith { }) {
    "an owner in wheel" = [ inWheel ];
    "an owner in wheel with sudo-rs" = [ inWheel sudoRs ];
    "an owner whose primary group is wheel" = [{ users.users.${owner}.group = "wheel"; }];
    "an owner in wheel who needs no password, with a Defaults line that negates a flag" =
      [ inWheel { security.sudo.wheelNeedsPassword = false; } (text "Defaults !lecture") ];
    "an owner with a full sudo rule of their own" = [ (rule { users = [ owner ]; }) ];
    "an owner in another group with a full sudo rule" = [ { dotfiles.nixos.owner.extraGroups = [ "users" ]; } (rule { groups = [ "users" ]; runAs = "root"; }) ];
    "an owner with a full rule in the sudoers text" = [ (text "${owner} ALL=(ALL) NOPASSWD: ALL") ];
    "an owner with a full sudo-rs rule of their own" = [ sudoRs { security.sudo-rs.extraRules = [{ users = [ owner ]; commands = [ "ALL" ]; }]; } ];
  };
  withoutOperator = lib.mapAttrs (_: systemWith { }) {
    "an owner who is not in wheel" = [ ];
    "an owner in wheel on a machine without sudo" = [ inWheel { security.sudo.enable = false; } ];
    "an owner in wheel on a machine without tailscaled" = [ inWheel { dotfiles.nixos.tailscale.enable = lib.mkForce false; } ];
    "an owner in wheel whose rule was removed" = [ inWheel { security.sudo.extraRules = lib.mkForce [ ]; } ];
    "an owner in wheel whose commands a later rule denies" = [ inWheel (text "${owner} ALL=(ALL) !ALL") ];
    "an owner in wheel on a machine whose sudoers include another file" = [ inWheel (text "#includedir /run/fixture-sudoers.d") ];
    "an owner who may run one command" = [ (rule { users = [ owner ]; commands = [ "/run/current-system/sw/bin/reboot" ]; }) ];
    "an owner who may run everything, but not as root" = [ (rule { users = [ owner ]; runAs = "ci"; }) ];
    "an owner with a full rule, when only wheel may start sudo" = [ (rule { users = [ owner ]; }) { security.sudo.execWheelOnly = true; } ];
    "an owner on a machine where someone else has a full rule" = [ (rule { users = [ "ci" ]; }) ];
  } // {
    "an owner in wheel whose machine excludes the tailscale solution" = systemWith { exclude = [ "tailscale" ]; } [ inWheel ];
  };
  wrong = ok: what: cases: lib.concatLists (lib.mapAttrsToList (who: config: lib.optional (!ok config) "${who} ${what}") cases);
in
wrong setsOperator "is not set as the tailscale operator" withOperator
++ wrong setsNothing "gets tailscale set" withoutOperator
