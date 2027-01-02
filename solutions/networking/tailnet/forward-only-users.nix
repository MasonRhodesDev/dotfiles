{
  name = "Forward-only users";
  description = "Users another machine logs in as over SSH to reach a few local ports of a Mac, and nothing else. Inert without private.forwardOnlyUsers.";
  platforms = [ "darwin" ];

  darwin.system = { lib, machine, ... }:
    let
      users = machine.private.forwardOnlyUsers or { };
      removed = machine.private.removedForwardOnlyUsers or [ ];
      forwardOnly = import ../../../modules/forward-only-users.nix { inherit lib; };
    in
    {
      assertions = lib.mapAttrsToList
        (name: user: {
          assertion = user.uid > 501 && user.from != [ ] && user.permitOpen != [ ];
          message = "private.forwardOnlyUsers.${name} needs a uid above 501, a from and a permitOpen.";
        })
        users;
      users.knownUsers = lib.attrNames users ++ removed;
      users.users = lib.mapAttrs
        (_: user: {
          inherit (user) uid;
          isHidden = true;
          openssh.authorizedKeys.keys = forwardOnly.authorizedKeys user;
        })
        users;
      services.openssh.extraConfig = lib.mkIf (users != { }) (lib.mkAfter (forwardOnly.sshdConfig "/usr/bin/false" users));
      system.activationScripts.postActivation.text = lib.concatMapStrings
        (name: ''
          dscl . -create /Users/${name} Password '*'
          if dseditgroup -o read com.apple.access_ssh >/dev/null 2>&1; then
            dseditgroup -o edit -a ${name} -t user com.apple.access_ssh
          fi
        '')
        (lib.attrNames users);
    };
}
