{ lib, pkgs, stub }:
let
  system = stub.stub-nixos.nixosConfiguration.config;
  owner = stub.stub-nixos.user.name;
  user = system.users.users.tunnel;
  key = lib.head user.openssh.authorizedKeys.keys;
in
assert lib.hasPrefix "restrict,port-forwarding,from=\"192.0.2.10\" ssh-ed25519 " key;
assert user.isSystemUser && user.extraGroups == [ ] && lib.hasSuffix "/nologin" (toString (user.shell.shellPath or user.shell));
pkgs.runCommand "check-nixos-forward-only-users" { nativeBuildInputs = [ pkgs.openssh ]; } ''
  fail() { echo "$*" >&2; exit 1; }
  ssh-keygen -q -t ed25519 -N "" -f host
  grep -vi '^HostKey ' ${system.environment.etc."ssh/sshd_config".source} > config
  rules() { ${pkgs.openssh}/bin/sshd -T -f config -h "$PWD/host" -C "user=$1,host=client,addr=192.0.2.10" > "rules-$1" || fail "sshd refuses the configuration"; }
  rules tunnel
  rules ${owner}
  for want in 'allowtcpforwarding local' 'allowstreamlocalforwarding no' 'allowagentforwarding no' 'permitopen 127.0.0.1:8080' \
    'permitlisten none' 'permittty no' 'permittunnel no' 'x11forwarding no' 'authenticationmethods publickey' 'forcecommand ${pkgs.coreutils}/bin/false'; do
    grep -qix "$want" rules-tunnel || fail "the tunnel user lacks: $want"
  done
  for want in 'allowtcpforwarding yes' 'permitopen any' 'permittty yes' 'forcecommand none'; do
    grep -qix "$want" rules-${owner} || fail "the owner lost: $want"
  done
  touch $out
''
