{ lib }:
{
  authorizedKeys = user: map
    (key: "restrict,port-forwarding,from=\"${lib.concatStringsSep "," user.from}\" ${key}")
    user.authorizedKeys;

  sshdConfig = falseCommand: users: lib.concatStrings (lib.mapAttrsToList
    (name: user: ''
      Match User ${name}
        AuthenticationMethods publickey
        AllowTcpForwarding local
        AllowStreamLocalForwarding no
        AllowAgentForwarding no
        PermitOpen ${toString user.permitOpen}
        PermitListen none
        PermitTTY no
        PermitTunnel no
        X11Forwarding no
        ForceCommand ${falseCommand}
      Match all
    '')
    users);
}
