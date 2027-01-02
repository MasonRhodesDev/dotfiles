{ lib }:
let
  destination = "[A-Za-z0-9.-]+:[0-9]{1,5}";
  accountName = "[A-Za-z0-9_][A-Za-z0-9_-]*";
  source = "[^[:space:]\",]+";
  matches = pattern: value: lib.isString value && builtins.match pattern value != null;
  filled = list: lib.isList list && list != [ ];
  opens = value: matches destination value
    && lib.toIntBase10 (lib.last (lib.splitString ":" value)) <= 65535
    && lib.toIntBase10 (lib.last (lib.splitString ":" value)) > 0;
in
{
  inherit destination;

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

  darwinProblems = { owner, users, removed }:
    let
      badName = option: name:
        lib.optional (!matches accountName name) "${option}: \"${name}\" may hold only letters, digits, _ and -, and not start with -."
        ++ lib.optional (name == owner) "${option}: \"${name}\" is the owner of this machine.";
    in
    lib.concatMap (badName "private.removedForwardOnlyUsers") removed
    ++ lib.concatLists (lib.mapAttrsToList
      (name: user:
        badName "private.forwardOnlyUsers" name
        ++ lib.optional (!(lib.isInt (user.uid or null) && user.uid > 501)) "private.forwardOnlyUsers.${name}.uid must be a number above 501."
        ++ lib.optional (!(filled (user.from or null) && lib.all (matches source) user.from)) "private.forwardOnlyUsers.${name}.from must list addresses or networks."
        ++ lib.optional (!(filled (user.permitOpen or null) && lib.all opens user.permitOpen)) "private.forwardOnlyUsers.${name}.permitOpen must list host:port pairs with one port each.")
      users);

  darwinGuard = { users, removed }:
    lib.concatStrings (lib.mapAttrsToList
      (name: user: ''
        held=$(id -u ${name} 2>/dev/null) || true
        if [ -n "$held" ] && [ "$held" != ${toString user.uid} ]; then
          echo "error: the account ${name} exists with the uid $held and not ${toString user.uid}, so nothing is changed" >&2
          exit 1
        fi
        holder=$(id -un ${toString user.uid} 2>/dev/null) || true
        if [ -n "$holder" ] && [ "$holder" != ${name} ]; then
          echo "error: the uid ${toString user.uid} for ${name} belongs to $holder, so nothing is changed" >&2
          exit 1
        fi
      '')
      users)
    + lib.concatMapStrings
      (name: ''
        if id -u ${name} >/dev/null 2>&1 && [ "$(dscl . -read /Users/${name} UserShell 2>/dev/null)" != "UserShell: /usr/bin/false" ]; then
          echo "error: the account ${name} has a login shell, so it is not a forward-only account and nothing is changed" >&2
          exit 1
        fi
      '')
      removed;

  darwinLock = users: lib.concatStrings (lib.mapAttrsToList
    (name: user: ''
      open_to_passwords() {
        dscl . -read /Users/${name} AuthenticationAuthority 2>/dev/null | grep -q '^AuthenticationAuthority:' ||
          [ "$(dscl . -read /Users/${name} Password 2>/dev/null)" != "Password: *" ] ||
          dscl . -authonly ${name} "" >/dev/null 2>&1
      }
      if [ "$(id -u ${name} 2>/dev/null)" = ${toString user.uid} ] && open_to_passwords; then
        dscl . -delete /Users/${name} ShadowHashData >/dev/null 2>&1 || true
        dscl . -delete /Users/${name} AuthenticationAuthority >/dev/null 2>&1 || true
        dscl . -create /Users/${name} Password '*' || true
        if open_to_passwords; then
          dscl . -delete /Users/${name} || true
          echo "error: ${name} could not be closed to passwords, so the account is deleted again" >&2
          exit 1
        fi
      fi
    '')
    users);

  darwinLeave = lib.concatMapStrings (name: ''
    if dseditgroup -o checkmember -m ${name} com.apple.access_ssh >/dev/null 2>&1; then
      dseditgroup -o edit -d ${name} -t user com.apple.access_ssh || echo "warning: ${name} is still listed in com.apple.access_ssh" >&2
    fi
  '');

  darwinFinish = users: lib.concatStrings (lib.mapAttrsToList
    (name: user: ''
      if [ "$(id -u ${name} 2>/dev/null)" = ${toString user.uid} ] && dseditgroup -o read com.apple.access_ssh >/dev/null 2>&1 && ! dseditgroup -o checkmember -m ${name} com.apple.access_ssh >/dev/null 2>&1; then
        dseditgroup -o edit -a ${name} -t user com.apple.access_ssh || echo "warning: ${name} could not be allowed to use Remote Login" >&2
      fi
    '')
    users);
}
