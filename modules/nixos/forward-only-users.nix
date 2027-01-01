{ config, lib, pkgs, ... }:
let
  inherit (lib) mkOption types;
  users = config.dotfiles.nixos.forwardOnlyUsers;
in
{
  options.dotfiles.nixos.forwardOnlyUsers = mkOption {
    default = { };
    description = "System users another machine logs in as over SSH to reach a few local ports, and nothing else: no shell, no command, no files, no other port, no Unix socket and no listener on this machine.";
    type = types.attrsOf (types.submodule {
      options = {
        authorizedKeys = mkOption {
          type = types.listOf types.str;
          default = [ ];
          description = "SSH public keys, without options in front. With none, nobody can log in.";
        };
        from = mkOption {
          type = types.nonEmptyListOf types.str;
          description = "Addresses or networks the keys work from.";
        };
        permitOpen = mkOption {
          type = types.nonEmptyListOf (types.strMatching "[^ :*]+:[0-9]+");
          example = [ "127.0.0.1:8080" ];
          description = "The host:port pairs that connections may go to.";
        };
      };
    });
  };

  config = lib.mkIf (users != { }) {
    users.groups = lib.mapAttrs (_: _: { }) users;
    users.users = lib.mapAttrs
      (name: user: {
        isSystemUser = true;
        group = name;
        openssh.authorizedKeys.keys = map (key: "restrict,port-forwarding,from=\"${lib.concatStringsSep "," user.from}\" ${key}") user.authorizedKeys;
      })
      users;
    services.openssh.extraConfig = lib.mkAfter (lib.concatStrings (lib.mapAttrsToList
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
          ForceCommand ${pkgs.coreutils}/bin/false
        Match all
      '')
      users));
  };
}
