{ lib, pkgs, stub }:
let
  config = name: stub.${name}.configuration.config;
  onlyTheStep = name: {
    home = {
      packages = lib.mkForce [ ];
      file = lib.mkForce { };
      extraBuilderCommands = lib.mkForce "";
      activation = lib.mkForce { inherit ((config name).home.activation) tailscaleJoin; };
    };
  };
  activate = name: "${(stub.${name}.configuration.extendModules { modules = [ (onlyTheStep name) ]; }).activationPackage}/activate";
  rootProgram = name: "${(config name).dotfiles.rootApply}/bin/dotfiles-root-apply";
  linux = lib.filterAttrs (_: m: m.platform == "linux") stub;
  declaring = lib.attrNames (lib.filterAttrs (_: m: lib.any (lib.hasPrefix "tailscale/") (lib.attrNames m.configuration.config.dotfiles.credentials)) linux);

  tailscale = import ../solutions/networking/tailnet/tailscale.nix;
  mac = headless: part: config:
    let machine = stub.stub-thin-mac // { traits = stub.stub-thin-mac.traits // { inherit headless; }; }; in
    (lib.evalModules {
      modules = [
        { freeformType = lib.types.attrsOf lib.types.anything; }
        { config = part {
          inherit config machine pkgs;
          lib = lib // { hm.dag.entryAfter = _: data: { inherit data; }; };
          identity = import ../private-stub/identity.nix;
        }; }
      ];
    }).config;
  app = pkgs.writeText "tailscale-step-app" (mac false tailscale.darwin.home { }).home.activation.tailscaleJoin.data;
  daemon = pkgs.writeText "tailscale-step-daemon" (mac true tailscale.darwin.system { services.tailscale.package = "/tailscale-package"; }).system.activationScripts.postActivation.text;
in
pkgs.runCommand "check-tailscale-by-hand" { nativeBuildInputs = [ pkgs.jq ]; } ''
  set -u
  export ROOT=$TMPDIR/root LOG=$TMPDIR/log WANTED=example-personal.example.invalid KEY=fixture-auth-key-0123456789
  fakes=$TMPDIR/fakes
  scratch=$TMPDIR/home
  mkdir -p "$fakes" "$ROOT" "$TMPDIR/nix"
  ln -s ${pkgs.runtimeShell} "$TMPDIR/nix/nix-env"

  cat > "$fakes/tailscale" <<'EOF'
  #!${pkgs.runtimeShell}
  jq=${pkgs.jq}/bin/jq
  echo "tailscale $*" >> "$LOG/calls"
  [ -e "$ROOT/up" ] || { echo "failed to connect to local tailscaled" >&2; exit 1; }
  ask() { $jq -r "$@" "$ROOT/state"; }
  edit() { $jq "$@" "$ROOT/state" > "$ROOT/next" && ${pkgs.coreutils}/bin/mv "$ROOT/next" "$ROOT/state"; }
  operator='(. as $s | (first(.logins[] | select(.id == $s.selected)) // $s) | .operator)'
  root() { [ -n "''${AS_ROOT-}" ] || { echo "Access denied: $1 access denied" >&2; exit 1; }; }
  case "$*" in
    "status --json")
      ask '. as $s | (first(.logins[] | select(.id == $s.selected)) // null) as $l
        | { BackendState: (.starting // (if $l == null or $l.is == "expired" then "NeedsLogin" elif $l.is == "stopped" then "Stopped" else "Running" end)) }
        + (if $l == null then {} else { HaveNodeKey: true, CurrentTailnet: { Name: $l.tailnet } } end)' ;;
    "debug prefs") ask "{ OperatorUser: $operator }" ;;
    "switch --list --json")
      [ -n "''${AS_ROOT-}" ] || [ -n "$(ask "$operator")" ] || root profiles
      ask '. as $s | [.logins[] | { id, nickname, tailnet, selected: (.id == $s.selected) }]' ;;
    "switch "*)
      root profiles
      [ -n "$(ask --arg i "$2" '.logins[] | select(.id == $i or .nickname == $i) | .id')" ] || { echo "No profile named \"$2\""; exit 1; }
      edit --arg i "$2" '.selected = first(.logins[] | select(.id == $i or .nickname == $i) | .id)'
      case $(ask '. as $s | .logins[] | select(.id == $s.selected) | .is') in
        stopped) echo "Tailscale is stopped."; exit 1 ;;
        expired) echo "Logged out." ;;
      esac ;;
    login | "login "*)
      root checkprefs
      named= nickname=
      for a in "$@"; do case $a in --operator=*) named=''${a#*=} ;; --nickname=*) nickname=''${a#*=} ;; esac; done
      edit --arg o "$named" '.selected = "" | .operator = $o'
      [ -z "$nickname" ] || [ -z "$(ask --arg n "$nickname" '.logins[] | select(.nickname == $n) | .id')" ] || { echo "profile name \"$nickname\" already in use"; exit 1; }
      edit --arg t "$WANTED" --arg n "$nickname" '.logins = [.logins[] | select(.tailnet != $t)] + [{ id: "new1", nickname: $n, tailnet: $t, is: "running", operator: .operator }] | .selected = "new1"' ;;
    "set --operator="*)
      root checkprefs
      edit --arg o "''${2#*=}" '. as $s | if .selected == "" then .operator = $o else .logins |= map(if .id == $s.selected then .operator = $o else . end) end' ;;
    up)
      root checkprefs
      [ "$(ask '. as $s | .logins[] | select(.id == $s.selected) | .is')" = stopped ] || exit 1
      edit '. as $s | .logins |= map(if .id == $s.selected then .is = "running" else . end)' ;;
    *) exit 2 ;;
  esac
  EOF
  cat > "$fakes/secret-tool" <<'EOF'
  #!${pkgs.runtimeShell}
  echo "secret-tool $*" >> "$LOG/calls"
  printf '%s' "$KEY"
  EOF
  cat > "$fakes/security" <<'EOF'
  #!${pkgs.runtimeShell}
  echo "security $*" >> "$LOG/calls"
  printf '%s' "$KEY"
  EOF
  cat > "$fakes/infisical" <<'EOF'
  #!${pkgs.runtimeShell}
  echo "infisical $*" >> "$LOG/calls"
  echo fixture-token
  EOF
  cat > "$TMPDIR/app" <<'EOF'
  #!${pkgs.runtimeShell}
  [ -n "''${TAILSCALE_BE_CLI-}''${TERMINAL-}" ] || { echo "the app opens its window" >> "$LOG/calls"; exit 0; }
  AS_ROOT=1 exec "$ROOT/tailscale" "$@"
  EOF
  cat > "$TMPDIR/scutil" <<'EOF'
  #!${pkgs.runtimeShell}
  [ "$*" = "--nc status Tailscale" ] || exit 2
  ${pkgs.coreutils}/bin/cat "$ROOT/vpn"
  EOF
  mkdir -p "$TMPDIR/shell"
  cat > "$TMPDIR/shell/sudo" <<'EOF'
  #!${pkgs.runtimeShell}
  AS_ROOT=1 exec "$@"
  EOF
  cat > "$TMPDIR/shell/systemctl" <<'EOF'
  #!${pkgs.runtimeShell}
  [ "''${AS_ROOT-}" = 1 ] && [ "$*" = "start tailscaled" ] && : > "$ROOT/up"
  EOF
  cat > "$TMPDIR/shell/open" <<'EOF'
  #!${pkgs.runtimeShell}
  [ "$*" = "-a Tailscale" ] && [ -e "$ROOT/Applications/Tailscale.app" ] && : > "$ROOT/up" && echo Connected > "$ROOT/vpn"
  EOF
  cat > "$TMPDIR/shell/launchctl" <<'EOF'
  #!${pkgs.runtimeShell}
  [ "''${AS_ROOT-}" = 1 ] && [ "$*" = "kickstart system/com.tailscale.tailscaled" ] && : > "$ROOT/up"
  EOF
  chmod +x "$fakes"/* "$TMPDIR/shell"/* "$TMPDIR/app" "$TMPDIR/scutil"

  failures=0
  said=
  fail() { echo "FAIL $title: $1"; printf '%s\n' "$said" | sed 's/^/  said: /'; sed 's/^/  call: /' "$LOG/calls" 2>/dev/null || true; failures=$((failures + 1)); }

  built() {
    sed '/^export PATH=/q' "$1"
    sed -n '/^_iNote "Activating %s" "tailscaleJoin"$/,/^fi$/p' "$1" | tail -n +2 | sed "s|:/usr/|:$ROOT/usr/|g; s|:/run/|:$ROOT/run/|g"
  }
  built ${activate "stub-headless"} > "$TMPDIR/headless"
  built ${activate "stub-gaming-desktop"} > "$TMPDIR/desktop"
  built ${activate "stub-work-laptop"} > "$TMPDIR/laptop"
  built ${activate "stub-nixos"} > "$TMPDIR/nixos"
  below_root() { sed "s|/Applications/|$ROOT/Applications/|g; s|/run/current-system/|$ROOT/run/current-system/|g; s|/tailscale-package/|$ROOT/tailscale-package/|g; s|/usr/sbin/scutil|$ROOT/usr/sbin/scutil|g; s|:/usr/|:$ROOT/usr/|g" "$1"; }
  built_mac() {
    local script
    script=$(grep -o '/nix/store/[^ ]*-tailscale-join[a-z-]*' "$1" | head -n 1)
    below_root "$script" > "$TMPDIR/$2-script"
    chmod +x "$TMPDIR/$2-script"
    echo 'export PATH=${pkgs.coreutils}/bin; set -euo pipefail'
    below_root "$1" | sed "s|$script|$TMPDIR/$2-script|"
  }
  built_mac ${app} app > "$TMPDIR/app-step"
  built_mac ${daemon} daemon > "$TMPDIR/daemon-step"
  title="the built activation scripts"
  for step in headless desktop laptop nixos; do
    [ "$(grep -c '^export PATH="/nix/store/' "$TMPDIR/$step")" = 1 ] && grep -q "PATH=.*:$ROOT/usr/bin" "$TMPDIR/$step" || fail "$step sets PATH and then runs the tailscale step"
  done
  title="the auth key"
  [ -z "${toString declaring}" ] || fail "no Linux machine declares it: ${toString declaring}"

  machine() {
    distro=$1 step=$2 cli="sudo tailscale" down="tailscaled is not answering. Start it" start="sudo systemctl start tailscaled" lists_without_operator= activation_root=
    case $distro in nixos) bin=$ROOT/run/current-system/sw/bin ;; *) bin=$ROOT/usr/bin ;; esac
    rm -rf "$ROOT"
    mkdir -p "$bin"
    cp "$fakes"/* "$bin/"
    echo "ID=$distro" > "$ROOT/os-release"
    : > "$ROOT/up"
    case $step in
      app-step)
        lists_without_operator=1 cli=$ROOT/Applications/Tailscale.app/Contents/MacOS/Tailscale
        mkdir -p "$(dirname "$cli")"
        cp "$TMPDIR/app" "$cli"
        cp "$fakes/tailscale" "$ROOT/tailscale"
        cp "$TMPDIR/app" "$bin/tailscale"
        mkdir -p "$ROOT/usr/sbin"
        cp "$TMPDIR/scutil" "$ROOT/usr/sbin/scutil"
        printf '%s\n' Connected "Extended Status <dictionary> {" "  VPN : <dictionary> {" > "$ROOT/vpn"
        down="the Tailscale app is not answering. Open it and finish its setup if it asks" start="open -a Tailscale" ;;
      daemon-step)
        lists_without_operator=1 activation_root=1 cli="sudo $ROOT/run/current-system/sw/bin/tailscale" start="sudo launchctl kickstart system/com.tailscale.tailscaled"
        rm "$bin/tailscale"
        mkdir -p "$ROOT/run/current-system/sw/bin" "$ROOT/tailscale-package/bin"
        cp "$fakes/tailscale" "$ROOT/run/current-system/sw/bin/"
        cp "$fakes/tailscale" "$ROOT/tailscale-package/bin/" ;;
    esac
  }
  tailscaled() { jq -n --arg o "$1" --arg s "$2" --argjson l "$3" '{ operator: $o, selected: $s, logins: ($l | map(.operator = (if .id == $s then $o elif $o == "" then "owner" else "" end))) }' > "$ROOT/state"; }
  activation() {
    rm -rf "$LOG" "$scratch" "$TMPDIR/run"
    mkdir -p "$LOG" "$TMPDIR/run" "$scratch/.config/infisical" "$scratch/.local/state/dotfiles/credentials/tailscale/personal"
    chmod 700 "$TMPDIR/run"
    touch "$LOG/calls"
    printf '%s\n' INFISICAL_CLIENT_ID=fixture-id INFISICAL_CLIENT_SECRET=fixture-secret > "$scratch/.config/infisical/machine.env"
    (umask 077; echo "$KEY" > "$scratch/.local/state/dotfiles/credentials/tailscale/personal/authkey")
    before=$(cat "$ROOT/state")
    said=$(HOME=$scratch AS_ROOT=$activation_root XDG_RUNTIME_DIR=$TMPDIR/run DOTFILES_OS_RELEASE=$ROOT/os-release PATH=$TMPDIR/nix ${pkgs.bash}/bin/bash "$TMPDIR/$step" 2>&1) && status=0 || status=$?
    [ "$status" = 0 ] || fail "activation exits $status"
    [ "$(cat "$ROOT/state")" = "$before" ] || fail "activation changes nothing in tailscaled"
    ! grep -q -e '^tailscale login' -e '^tailscale up' -e '^tailscale set' -e '^tailscale switch [^-]' "$LOG/calls" || fail "activation runs no login, up, switch or set"
    ! grep -q -e '^secret-tool' -e '^security' -e '^infisical' "$LOG/calls" || fail "the auth key is never fetched"
    ! grep -q '^the app opens its window' "$LOG/calls" || fail "activation never opens the app's window"
  }
  prints() {
    activation
    [ "$said" = "$1" ] || fail "activation prints: $1"
  }
  quiet() {
    activation
    [ -z "$said" ] || fail "activation is quiet"
  }
  operator_now() { jq -r '. as $s | (first(.logins[] | select(.id == $s.selected)) // $s) | .operator' "$ROOT/state"; }
  paste() {
    ran=$(TERMINAL=1 PATH=$TMPDIR/shell:$bin:$PATH ${pkgs.bash}/bin/bash -c "$1" 2>&1) || true
  }
  follow() {
    local round commands stopped
    for round in 1 2 3 4; do
      activation
      [ -n "$said" ] || break
      commands=$(sed -n '/^If /q; s/^  //p' <<< "$said")
      [ -n "$commands" ] || { fail "activation prints a command"; return; }
      paste "$commands"
      stopped=$(sed -n '/^If the switch says/,$ s/^  //p' <<< "$said")
      case $ran in *"Tailscale is stopped"*) [ -n "$stopped" ] && paste "$stopped" || fail "the text says what to do when the login is stopped" ;; esac
    done
    [ -z "$said" ] || fail "following the printed commands ends in a quiet activation"
    [ "$round" -le "$1" ] || fail "following the printed commands takes at most $(($1 - 1)) of them, not $((round - 1))"
    [ "$(jq -r '. as $s | .logins[] | select(.id == $s.selected) | .tailnet + " " + .is' "$ROOT/state")" = "$WANTED running" ] || fail "following the printed commands ends on the wanted tailnet"
    [ "$(operator_now)" = "$operator" ] || [ -z "$operator" -a -n "$lists_without_operator" ] || fail "following the printed commands keeps the operator"
  }

  login() { printf '%s\n' "tailscale: $1, run:" "  $cli login''${operator:+ --operator=$operator}" "A new login starts with default tailscale settings."; }
  switch() { printf '%s\n' "tailscale: $1, run:" "  $cli switch $2" ''${operator:+"  $cli set --operator=$operator"} "If the switch says that Tailscale is stopped, also run:" "  $cli up"; }
  one() { jq -nc --arg i "$1" --arg n "$2" --arg t "$3" --arg is "$4" '{ id: $i, nickname: $n, tailnet: $t, is: $is }'; }
  other=other.example.invalid
  none="this machine is not logged in to a tailnet. To join the personal tailnet"
  expired="the tailscale login of this machine is no longer valid. To join the personal tailnet"
  moved="this machine is logged in to the tailnet $other, not the personal tailnet $WANTED. Left as it is. To take it off $other and move it to $WANTED"

  for on in "arch headless" "fedora desktop" "nixos nixos" "macos app-step" "macos daemon-step"; do
    for operator in owner ""; do
      machine $on
      where="$on, operator ''${operator:-nobody}"

      title="$where, no login"
      tailscaled "$operator" "" '[]'
      prints "$(login "$none")"
      follow 2

      title="$where, an expired login"
      tailscaled "$operator" a1 "[$(one a1 personal $WANTED expired)]"
      prints "$(login "$expired")"
      follow 2

      title="$where, an expired login to another tailnet"
      tailscaled "$operator" a1 "[$(one a1 personal $other expired)]"
      prints "$(login "$expired")"
      follow 2

      title="$where, two expired logins to the wanted tailnet"
      tailscaled "$operator" a1 "[$(one a1 one $WANTED expired), $(one a2 two $WANTED expired)]"
      prints "$(login "$expired")"
      follow 2

      for is in running stopped expired; do
        for selected in "" b2; do
          title="$where, a known login that is $is, with ''${selected:-nothing} selected"
          tailscaled "$operator" "$selected" "[$(one a1 personal $WANTED $is), $(one b2 elsewhere $other running)]"
          text=$none
          [ -z "$selected" ] || text=$moved
          if [ -n "$operator$lists_without_operator" ]; then prints "$(switch "$text" a1)"; else prints "$(login "$text")"; fi
          follow $([ -n "$operator$lists_without_operator" ] && [ "$is" = expired ] && echo 3 || echo 2)
        done
      done

      for nickname in elsewhere personal; do
        for is in running stopped; do
          title="$where, on another tailnet as $nickname, $is"
          tailscaled "$operator" b2 "[$(one b2 $nickname $other $is)]"
          prints "$(login "$moved")"
          follow 2
        done
      done

      for is in running stopped; do
        title="$where, on its own tailnet, $is"
        tailscaled "$operator" a1 "[$(one a1 any $WANTED $is), $(one b2 personal $other running)]"
        quiet
      done

      title="$where, tailscaled is still starting with a login"
      tailscaled "$operator" a1 "[$(one a1 any $WANTED running)]"
      jq '.starting = "NoState"' "$ROOT/state" > "$ROOT/next" && mv "$ROOT/next" "$ROOT/state"
      quiet

      title="$where, no state and no login"
      tailscaled "$operator" "" '[]'
      jq '.starting = "NoState"' "$ROOT/state" > "$ROOT/next" && mv "$ROOT/next" "$ROOT/state"
      prints "$(login "$none")"

      title="$where, tailscaled is down"
      tailscaled "$operator" "" '[]'
      rm "$ROOT/up"
      prints "$(printf '%s\n' "tailscale: $down, then switch again for the next step. Run:" "  $start")"
      follow 3
    done
  done

  operator=owner
  for on in "arch headless ${rootProgram "stub-headless"}" "fedora desktop ${rootProgram "stub-gaming-desktop"}"; do
    machine $on
    title="$on, no CLI"
    tailscaled "$operator" "" '[]'
    rm "$bin/tailscale"
    prints "$(printf '%s\n' "tailscale: the tailscale CLI is not installed. Apply the root steps, then switch again for the next step. Run:" "  sudo ''${on##* }")"
  done
  machine nixos nixos
  title="nixos, no CLI"
  tailscaled "$operator" "" '[]'
  rm "$bin/tailscale"
  prints "tailscale: the tailscale CLI is not installed. Set dotfiles.nixos.tailscale.enable = true in the NixOS modules of this machine and switch NixOS. Then switch again for the next step."

  machine macos app-step
  title="macos, no app"
  tailscaled "$operator" "" '[]'
  rm -r "$ROOT/Applications"
  prints "$(printf '%s\n' "tailscale: the Tailscale app is not installed. Install it, then switch again for the next step. Run:" "  brew install --cask tailscale-app")"

  for vpn in Disconnected Disconnecting Connecting "No service" ""; do
    machine macos app-step
    title="macos, the app answers but its VPN is ''${vpn:-unknown}"
    tailscaled "$operator" a1 "[$(one a1 any $WANTED running)]"
    printf '%s\n' "$vpn" "Extended Status <dictionary> {" Connected > "$ROOT/vpn"
    prints "$(printf '%s\n' "tailscale: $down, then switch again for the next step. Run:" "  $start")"
    [ ! -s "$LOG/calls" ] || fail "it never calls the client, which would start the VPN and then turn Tailscale off"
    follow 2
  done

  machine arch laptop
  title="no tailnet stated for the profile"
  tailscaled "$operator" b2 "[$(one a1 work work.example.invalid running), $(one b2 elsewhere $other running)]"
  quiet
  title="no tailnet stated for the profile, a known login with its name"
  tailscaled "$operator" "" "[$(one a1 work work.example.invalid running), $(one b2 elsewhere $other running)]"
  prints "$(switch "this machine is not logged in to a tailnet. To join the work tailnet" a1)"

  machine arch headless
  title="an operator name with shell syntax"
  tailscaled 'owner; touch pasted #' "" '[]'
  activation
  (cd "$ROOT"; paste "$(sed -n 's/^  //p' <<< "$said")")
  [ ! -e "$ROOT/pasted" ] || fail "the printed command runs nothing from the operator name"
  [ "$(operator_now)" = 'owner; touch pasted #' ] || fail "the printed command keeps the operator name intact"

  for on in "arch headless" "macos app-step"; do
    machine $on
    title="$on, a dry run"
    tailscaled "$operator" "" '[]'
    export DRY_RUN=1
    quiet
    unset DRY_RUN
    [ ! -s "$LOG/calls" ] || fail "it asks nothing"
  done

  [ "$failures" = 0 ]
  touch $out
''
