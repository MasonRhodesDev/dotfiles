{ lib, pkgs, stub }:
let
  system = stub.stub-thin-mac.configuration.config;
  owner = stub.stub-thin-mac.user.name;
  etc = name: pkgs.writeText (baseNameOf name) system.environment.etc.${name}.text;
  account = "tunnel";
  without = stub.stub-work-mac-server.configuration.config;
  forwardOnly = import ../modules/forward-only-users.nix { inherit lib; };
  good = { uid = 550; authorizedKeys = [ ]; from = [ "192.0.2.10" "2001:db8::/32" ]; permitOpen = [ "127.0.0.1:8080" "localhost:65535" ]; };
  problems = users: removed: lib.length (forwardOnly.darwinProblems { inherit owner users removed; });
  refused = name: change: lib.assertMsg (problems { ${name} = good // change; } [ ] > 0) "accepted: ${name} ${builtins.toJSON change}";
  script = name: text: pkgs.writeText name "set -e\n${text}\necho reached-the-end\n";
  guard = script "guard" (forwardOnly.darwinGuard { users.tunnel = good; removed = [ "former" ]; });
  lock = script "lock" (forwardOnly.darwinLock { tunnel = good; });
  leave = script "leave" (forwardOnly.darwinLeave [ "former" ]);
  between = first: second: text: lib.hasInfix second (lib.last (lib.splitString first text));
  finish = script "finish" (forwardOnly.darwinFinish { tunnel = good; });
in
assert problems { tunnel = good; } [ "former" ] == 0;
assert lib.all (value: refused "tunnel" { permitOpen = value; }) [ [ ] [ "" ] [ "127.0.0.1" ] [ "any" ] [ "*:80" ] [ "127.0.0.1:*" ] [ "127.0.0.1:0" ] [ "127.0.0.1:65536" ] [ "127.0.0.1:80,127.0.0.1:81" ] [ "127.0.0.1:80\nPermitTTY yes" ] "127.0.0.1:80" ];
assert lib.all (value: refused "tunnel" { from = value; }) [ [ ] [ "" ] [ "a\" b" ] "192.0.2.10" ];
assert lib.all (name: refused name { }) [ "*" "a,b" "a b" "-a" "" owner ];
assert refused "tunnel" { uid = 501; } && refused "tunnel" { uid = null; };
assert problems { } [ owner ] > 0 && problems { } [ "a b" ] > 0;
assert between "sysadminctl -addUser" "could not be closed to passwords" system.system.activationScripts.users.text;
assert lib.hasInfix "exists with the uid" system.system.checks.text && !lib.hasInfix "exists with the uid" without.system.checks.text;
assert lib.hasInfix "id -u tunnel 2>/dev/null)\" = 550 ]" system.system.activationScripts.postActivation.text;
assert lib.hasPrefix "restrict,port-forwarding,from=\"192.0.2.10\" ssh-ed25519 " (lib.head system.users.users.tunnel.openssh.authorizedKeys.keys);
assert system.users.users.tunnel.isHidden && lib.hasInfix "dscl . -create /Users/${account} IsHidden 1" system.system.activationScripts.users.text;
assert system.users.knownUsers == [ "tunnel" ] && system.users.users.tunnel.shell == null && system.users.users.tunnel.home == null;
assert lib.hasInfix "dseditgroup -o edit -a tunnel -t user com.apple.access_ssh" system.system.activationScripts.postActivation.text;
assert !lib.hasInfix "dseditgroup" without.system.activationScripts.postActivation.text;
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

  mkdir fake accounts
  cat > fake/id <<'FAKE'
  #!${pkgs.runtimeShell}
  case "$1" in
    -u) cat "$ACCOUNTS/$2" 2>/dev/null ;;
    -un) grep -lx "$2" "$ACCOUNTS"/* 2>/dev/null | sed 's|.*/||' | grep . ;;
  esac
  FAKE
  cat > fake/dscl <<'FAKE'
  #!${pkgs.runtimeShell}
  echo "dscl $*" >> "$CALLS"
  case "$*" in
    *UserShell) echo "UserShell: $SHELL_OF_FORMER" ;;
    *-read*AuthenticationAuthority) cat "$CREDENTIAL" 2>/dev/null ;;
    *-read*Password) cat "$MARKER" ;;
    *-authonly*) [ -e "$CREDENTIAL" ] ;;
    *-delete*AuthenticationAuthority) [ -z "$DSCL_FAILS" ] && rm -f "$CREDENTIAL" ;;
    *-create*Password*) [ -z "$DSCL_FAILS" ] && echo "Password: *" > "$MARKER" ;;
  esac
  FAKE
  cat > fake/dseditgroup <<'FAKE'
  #!${pkgs.runtimeShell}
  echo "dseditgroup $*" >> "$CALLS"
  case "$*" in *"checkmember -m tunnel"*) exit 1 ;; *"-a tunnel"*) [ -z "$DSCL_FAILS" ] ;; esac
  FAKE
  sed -i 's/^  //' fake/*
  chmod +x fake/*
  export ACCOUNTS=$PWD/accounts CALLS=$PWD/calls SHELL_OF_FORMER=/usr/bin/false DSCL_FAILS= CREDENTIAL=$PWD/credential MARKER=$PWD/marker
  created() { echo "AuthenticationAuthority: ;ShadowHash;" > credential; echo "Password: ********" > marker; }
  runs() { : > calls; PATH=$PWD/fake:$PATH ${pkgs.runtimeShell} "$1" > said 2>&1 && grep -qx reached-the-end said; }

  runs ${guard} || fail "the switch stops although no account exists yet: $(cat said)"
  echo 550 > accounts/tunnel
  echo 551 > accounts/former
  runs ${guard} || fail "the switch stops although both accounts are the expected ones: $(cat said)"
  if SHELL_OF_FORMER=/bin/zsh runs ${guard}; then fail "an account with a login shell would be deleted"; fi
  echo 502 > accounts/tunnel
  if runs ${guard}; then fail "the switch goes on although the name belongs to another account"; fi
  created
  runs ${finish} && [ ! -s calls ] || fail "the account of somebody else joins a group: $(cat calls)"
  runs ${lock} && [ ! -s calls ] && [ -e credential ] || fail "the account of somebody else is locked: $(cat calls)"
  rm accounts/tunnel
  echo 550 > accounts/other
  if runs ${guard}; then fail "the switch goes on although the uid belongs to another account"; fi
  rm accounts/other
  echo 550 > accounts/tunnel
  runs ${lock} && [ ! -e credential ] && grep -qx "Password: [*]" marker || fail "a new account keeps its credential: $(cat said calls)"
  runs ${lock} && ! grep -qE -- "-(create|delete)" calls || fail "a locked account is changed again: $(cat calls)"
  created
  if DSCL_FAILS=yes runs ${lock}; then fail "the switch goes on with an account that takes passwords"; fi
  grep -qxF "dscl . -delete /Users/${account}" calls || fail "an account that cannot be locked stays"
  runs ${finish} && grep -q -- "-o edit -a tunnel" calls || fail "the account cannot use Remote Login: $(cat calls)"
  DSCL_FAILS=yes runs ${finish} && grep -q "could not be allowed" said || fail "a refused change stops the switch: $(cat said)"
  runs ${leave} && grep -q -- "-o edit -d former" calls || fail "a deleted account stays in the group: $(cat calls)"
  touch $out
''
