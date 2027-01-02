{
  name = "Forward-only users";
  description = "Users another machine logs in as over SSH to reach a few local ports of a Mac, and nothing else. Inert without private.forwardOnlyUsers.";
  platforms = [ "darwin" ];

  darwin.system = { lib, machine, ... }:
    let
      users = machine.private.forwardOnlyUsers or { };
      removed = lib.subtractLists (lib.attrNames users) (machine.private.removedForwardOnlyUsers or [ ]);
      forwardOnly = import ../../../modules/forward-only-users.nix { inherit lib; };
    in
    {
      assertions = map (message: { assertion = false; inherit message; })
        (forwardOnly.darwinProblems { owner = machine.user.name; inherit users removed; });
      users.knownUsers = lib.mkIf (users != { } || removed != [ ]) (lib.attrNames users ++ removed);
      users.users = lib.mkIf (users != { }) (lib.mapAttrs
        (_: user: {
          inherit (user) uid;
          isHidden = true;
          openssh.authorizedKeys.keys = forwardOnly.authorizedKeys user;
        })
        users);
      services.openssh.extraConfig = lib.mkIf (users != { }) (lib.mkAfter (forwardOnly.sshdConfig "/usr/bin/false" users));
      system.checks.text = lib.mkIf (users != { } || removed != [ ]) (lib.mkBefore (forwardOnly.darwinGuard { inherit users removed; }));
      system.activationScripts.users.text = lib.mkMerge [
        (lib.mkIf (removed != [ ]) (lib.mkBefore (forwardOnly.darwinLeave removed)))
        (lib.mkIf (users != { }) (lib.mkAfter (forwardOnly.darwinLock users)))
      ];
      system.activationScripts.postActivation.text = lib.mkIf (users != { }) (lib.mkOrder 2000 (forwardOnly.darwinFinish users));
    };
}
