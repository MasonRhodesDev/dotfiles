let
  linux = {
    cli = "tailscale";
    command = "sudo tailscale";
    status = "tailscale status --json 2>/dev/null";
    missing = ''
      if on_nixos; then say "the tailscale CLI is not installed. Set dotfiles.nixos.tailscale.enable = true in the NixOS modules of this machine and switch NixOS. Then switch again for the next step."; fi
      say "the tailscale CLI is not installed. Apply the root steps, then switch again for the next step. Run:" "  sudo $root_program"'';
    down = "tailscaled is not answering. Start it";
    start = "sudo systemctl start tailscaled";
  };

  macApp = {
    cli = "/Applications/Tailscale.app/Contents/MacOS/Tailscale";
    command = macApp.cli;
    status = ''read -r vpn < <(/usr/sbin/scutil --nc status Tailscale 2>/dev/null); [ "$vpn" = Connected ] && ${macApp.cli} status --json 2>/dev/null'';
    missing = ''say "the Tailscale app is not installed. Install it, then switch again for the next step. Run:" "  brew install --cask tailscale-app"'';
    down = "the Tailscale app is not answering. Open it and finish its setup if it asks";
    start = "open -a Tailscale";
  };

  macDaemon = package: {
    cli = "${package}/bin/tailscale";
    command = "sudo /run/current-system/sw/bin/tailscale";
    status = "${package}/bin/tailscale status --json 2>/dev/null";
    missing = ":";
    down = "tailscaled is not answering. Start it";
    start = "sudo launchctl kickstart system/com.tailscale.tailscaled";
  };

  joinByHand = pkgs: platform: pkgs.writeShellScript "tailscale-join-by-hand" ''
    profile=$1 tailnet=$2 root_program=$3
    jq=${pkgs.jq}/bin/jq

    say() {
      printf '%s\n' "tailscale: $1" "''${@:2}"
      exit 0
    }

    field() { $jq -r "$1 // empty" <<< "$2" 2>/dev/null; }

    on_nixos() (
      ID= ID_LIKE=
      release=''${DOTFILES_OS_RELEASE:-/etc/os-release}
      if [ -r "$release" ]; then . "$release"; fi
      case " $ID $ID_LIKE " in *" nixos "*) return 0 ;; *) return 1 ;; esac
    )

    other_login() {
      ${platform.cli} switch --list --json 2>/dev/null | $jq -r --arg p "$profile" --arg t "$tailnet" '
        def wanted: if $t != "" and (.tailnet // "") != "" then .tailnet == $t else .nickname == $p end;
        if any(.[]; .selected and wanted) then empty else first(.[] | select(wanted) | .id) end' 2>/dev/null
    }

    join() {
      local known operator
      known=$(other_login)
      operator=$(field .OperatorUser "$(${platform.cli} debug prefs 2>/dev/null)")
      if [ -n "$operator" ]; then operator=" --operator=$(printf %q "$operator")"; fi
      if [ -n "$known" ]; then
        say "$1, run:" "  ${platform.command} switch $known" ''${operator:+"  ${platform.command} set$operator"} "If the switch says that Tailscale is stopped, also run:" "  ${platform.command} up"
      fi
      say "$1, run:" "  ${platform.command} login$operator" "A new login starts with default tailscale settings."
    }

    if ! command -v ${platform.cli} >/dev/null 2>&1; then
      ${platform.missing}
    fi

    status=$(${platform.status})
    state=$(field .BackendState "$status")
    has_login=$(field .HaveNodeKey "$status")
    current=$(field .CurrentTailnet.Name "$status")
    if [ "$state" = NoState ] && [ -z "$has_login" ]; then state=NeedsLogin; fi
    case $state in
      "") say "${platform.down}, then switch again for the next step. Run:" "  ${platform.start}" ;;
      NeedsLogin)
        if [ -n "$has_login" ]; then join "the tailscale login of this machine is no longer valid. To join the $profile tailnet"; fi
        join "this machine is not logged in to a tailnet. To join the $profile tailnet" ;;
      *)
        if [ -n "$tailnet" ] && [ -n "$current" ] && [ "$current" != "$tailnet" ]; then
          join "this machine is logged in to the tailnet $current, not the $profile tailnet $tailnet. Left as it is. To take it off $current and move it to $tailnet"
        fi ;;
    esac
  '';

  root = { machine, ... }: {
    packages = {
      arch = [ "tailscale" ];
      fedora = [ "tailscale" ];
    };
    units = [ "tailscaled.service" ];
    script = ''
      if ! tailscale set --operator=${machine.user.name}; then
        echo "  could not make ${machine.user.name} the tailscale operator, who changes tailscale settings without sudo. To set it, run: sudo tailscale set --operator=${machine.user.name}"
        exit 1
      fi
    '';
  };
in
{
  name = "Tailscale";
  description = "tailscaled, and the way onto the tailnet of the machine's profile. You join by hand: activation never joins, fetches no auth key, and prints the command when tailscaled needs a login. A machine already logged in to a tailnet other than the one the identity names for its profile gets a warning with the command that moves it, never a move. Arch and Fedora: distro package and unit, the user as operator. NixOS: tailscaled comes from the NixOS module. darwin: the Tailscale app with a GUI, which activation asks only while macOS reports its VPN as connected, and the open-source tailscaled as a launchd daemon on a headless Mac.";
  platforms = [ "linux" "darwin" ];

  home = { lib, machine, ... }: {
    dotfiles.fragments."bash/completions" = lib.mkIf (lib.elem "bash" machine.enabled) "gen tailscale tailscale completion bash\n";
  };

  linux.home = { config, lib, pkgs, machine, identity, ... }:
    let inherit (machine.traits) profile; in
    {
      home.activation.tailscaleJoin = lib.hm.dag.entryAfter [ "installPackages" "linkGeneration" ] ''
        if [[ ! -v DRY_RUN ]]; then
          PATH=$PATH:${config.home.profileDirectory}/bin:/usr/local/bin:/usr/bin:/run/current-system/sw/bin \
            ${joinByHand pkgs linux} ${profile} ${lib.escapeShellArg (identity.tailnets.${profile} or "")} ${config.dotfiles.rootApply}/bin/dotfiles-root-apply
        fi
      '';
    };

  darwin.home = { lib, pkgs, machine, identity, ... }:
    let inherit (machine.traits) profile; in
    lib.mkIf (!machine.traits.headless) {
      home.packages = [
        (pkgs.writeShellScriptBin "tailscale" ''exec ${macApp.cli} "$@"'')
      ];
      home.activation.tailscaleJoin = lib.hm.dag.entryAfter [ "installPackages" "linkGeneration" ] ''
        if [[ ! -v DRY_RUN ]]; then
          TAILSCALE_BE_CLI=1 ${joinByHand pkgs macApp} ${profile} ${lib.escapeShellArg (identity.tailnets.${profile} or "")}
        fi
      '';
    };

  linux.root = root;

  checks = { pkgs, evalHome, ... }:
    let
      program = (evalHome { modules = [{ dotfiles.root.tailscale = root { machine.user.name = "fixture"; }; }]; }).config.dotfiles.rootApplyScratch;
    in
    {
      tailscale-operator = pkgs.runCommand "tailscale-operator" { } ''
        export DOTFILES_ROOT_PREFIX=$TMPDIR/root FAKE=$TMPDIR/fake
        mkdir -p "$DOTFILES_ROOT_PREFIX/etc" "$FAKE/bin"
        echo ID=arch > "$DOTFILES_ROOT_PREFIX/etc/os-release"
        printf '#!/bin/sh\nexit 0\n' > "$FAKE/bin/pacman"
        printf '#!/bin/sh\nexit 0\n' > "$FAKE/bin/systemctl"
        printf '#!/bin/sh\necho "tailscale $*" >> "$FAKE/calls"\n[ ! -e "$FAKE/refuses" ]\n' > "$FAKE/bin/tailscale"
        chmod +x "$FAKE/bin"/*
        export PATH=$FAKE/bin:$PATH
        recorded() { readlink "$DOTFILES_ROOT_PREFIX/var/lib/dotfiles/applied" 2>/dev/null || true; }
        failures=0
        fail() { echo "FAIL $1: $said"; failures=$((failures + 1)); }

        touch "$FAKE/refuses"
        if said=$(${program}/bin/dotfiles-root-apply 2>&1); then fail "a refused operator makes the root program exit 1"; fi
        [ -z "$(recorded)" ] || fail "a refused operator leaves the root program unrecorded, so the next switch runs it again"
        case $said in *"sudo tailscale set --operator=fixture"*) ;; *) fail "a refused operator says what to run" ;; esac
        rm "$FAKE/refuses"
        said=$(${program}/bin/dotfiles-root-apply 2>&1) || fail "the next run, when the operator is set, exits 0"
        [ "$(grep -c -- '--operator=fixture' "$FAKE/calls")" = 2 ] || fail "the next run sets the operator again"
        [ -n "$(recorded)" ] || fail "the run that set the operator records itself"

        [ "$failures" = 0 ]
        touch $out
      '';
    };

  darwin.system = { config, lib, pkgs, machine, identity, ... }:
    let inherit (machine.traits) profile; in
    if machine.traits.headless then {
      services.tailscale.enable = true;
      system.activationScripts.postActivation.text = lib.mkAfter ''
        ${joinByHand pkgs (macDaemon config.services.tailscale.package)} ${profile} ${lib.escapeShellArg (identity.tailnets.${profile} or "")}
      '';
    }
    else { homebrew.casks = [ "tailscale-app" ]; };
}
