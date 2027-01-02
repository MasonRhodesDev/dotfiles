{ lib, pkgs, stub }:
let
  system = stub.stub-thin-mac.configuration.config;
  owner = stub.stub-thin-mac.user.name;
  etc = name: pkgs.writeText (baseNameOf name) system.environment.etc.${name}.text;
  account = "tunnel";
  without = stub.stub-work-mac-server.configuration.config;
in
assert lib.hasPrefix "restrict,port-forwarding,from=\"192.0.2.10\" ssh-ed25519 " (lib.head system.users.users.tunnel.openssh.authorizedKeys.keys);
assert system.users.users.tunnel.isHidden && lib.hasInfix "dscl . -create /Users/${account} IsHidden 1" system.system.activationScripts.users.text;
assert system.users.knownUsers == [ "tunnel" ] && system.users.users.tunnel.shell == null && system.users.users.tunnel.home == null;
assert lib.hasInfix "dseditgroup -o edit -a tunnel -t user com.apple.access_ssh" system.system.activationScripts.postActivation.text;
assert without.users.knownUsers == [ ] && !lib.hasInfix "Match User" without.services.openssh.extraConfig;
pkgs.runCommand "check-darwin-forward-only-users" { nativeBuildInputs = [ pkgs.openssh ]; } ''
  fail() { echo "$*" >&2; exit 1; }
  ssh-keygen -q -t ed25519 -N "" -f host
  mkdir conf.d
  cp ${etc "ssh/sshd_config.d/100-nix-darwin.conf"} conf.d/100-nix-darwin.conf
  cp ${etc "ssh/sshd_config.d/101-authorized-keys.conf"} conf.d/101-authorized-keys.conf
  echo "Include $PWD/conf.d/*" > config
  rules() { ${pkgs.openssh}/bin/sshd -T -f config -h "$PWD/host" -C "user=$1,host=client,addr=192.0.2.10" > "rules-$1" || fail "sshd refuses the configuration"; }
  rules tunnel
  rules ${owner}
  for want in 'allowtcpforwarding local' 'allowstreamlocalforwarding no' 'allowagentforwarding no' 'permitopen 127.0.0.1:8080' \
    'permitlisten none' 'permittty no' 'permittunnel no' 'x11forwarding no' 'authenticationmethods publickey' 'forcecommand /usr/bin/false'; do
    grep -qix "$want" rules-tunnel || fail "the tunnel user lacks: $want"
  done
  for want in 'allowtcpforwarding yes' 'permitopen any' 'permittty yes' 'forcecommand none'; do
    grep -qix "$want" rules-${owner} || fail "the owner lost: $want"
  done
  for user in tunnel ${owner}; do
    grep -qi '^authorizedkeyscommand /bin/cat /etc/ssh/nix_authorized_keys.d/%u$' "rules-$user" || fail "$user does not read the keys of nix-darwin"
  done
  touch $out
''
