let
  ownsProfile = ".local/state/orca-server/owns-profile";
  commandFor = pkgs: pkgs.writeScript "orca-server"
    (builtins.replaceStrings [ "@jq@" ] [ "${pkgs.jq}" ] (builtins.readFile ./orca-server));
in
{
  name = "Orca server";
  description = "Runs Orca as a systemd user service that starts at boot through linger, so closing the Orca app stops no bot. The service stays down until orca-server takeover gives it the Orca profile, and orca-server back returns the profile to the app. With an alarm URL, an Alertmanager gets one alert when Orca does not answer three checks in a row. Inert without private.orcaServer.";
  platforms = [ "linux" ];

  linux.root = { lib, machine, ... }: lib.mkIf (machine.private ? orcaServer) {
    script = "loginctl enable-linger ${lib.escapeShellArg machine.user.name}";
  };

  linux.home = { config, lib, pkgs, machine, ... }:
    let
      settings = machine.private.orcaServer or null;
      home = config.home.homeDirectory;
      cli = "${home}/.local/bin/orca-ide";
    in
    lib.mkIf (settings != null) (lib.mkMerge [
      {
        home.file.".local/bin/orca-server".source = commandFor pkgs;

        dotfiles.services.orca-server = {
          description = "Orca server";
          command = [ cli "serve" "--supervise" "--no-pairing" "--port" (toString (settings.port or 6768)) "--bind" (settings.bind or "127.0.0.1") ];
          requiresFile = [ ownsProfile ".local/bin/orca-ide" ];
          environment = { ORCA_USER_DATA_PATH = "${home}/.config/orca"; ORCA_SERVE_RUNTIME = "electron"; };
          systemd = {
            Unit = { StartLimitIntervalSec = 300; StartLimitBurst = 5; X-SwitchMethod = "keep-old"; };
            Service = {
              RuntimeDirectory = "orca-server";
              RuntimeDirectoryPreserve = true;
              ExecStartPre = [
                "/usr/bin/env rm -f %t/orca-server/stopped %h/.config/orca/serve-supervisor-brake.json"
                "-%h/.local/bin/orca-server note-keyring"
              ];
              ExecStop = "/bin/sh -c 'test -z \"$MAINPID\" || touch %t/orca-server/stopped'";
              ExecStopPost = "-%h/.local/bin/orca-server quit-leftover";
              KillMode = "process";
              TimeoutStopSec = 90;
              TasksMax = "infinity";
            };
          };
        };

        systemd.user.services.orca-server-login = {
          Unit = {
            Description = "Restart the Orca server when login opens the keyring";
            After = [ "graphical-session.target" ];
            ConditionPathExists = [ "%h/${ownsProfile}" "%t/orca-server/keyring-locked" ];
          };
          Service = {
            Type = "oneshot";
            ExecStart = "%h/.local/bin/orca-server restart-after-unlock";
            Environment = [ "PATH=/usr/local/bin:/usr/bin:/bin" ];
          };
          Install.WantedBy = [ "graphical-session.target" ];
        };
      }
      (lib.mkIf (settings ? alarmUrl) {
        systemd.user.services.orca-server-alarm = {
          Unit = { Description = "Alert when the Orca server does not answer"; ConditionPathExists = "%h/${ownsProfile}"; };
          Service = {
            Type = "oneshot";
            ExecStart = lib.escapeShellArgs [ "${pkgs.python3}/bin/python3" "${./orca-server-alarm}" cli "status" "--json" ];
            Environment = [
              "PATH=/usr/local/bin:/usr/bin:/bin"
              "ORCA_USER_DATA_PATH=${home}/.config/orca"
              "ORCA_ALARM_UNIT=orca-server"
              "ORCA_ALARM_URL=${lib.replaceStrings [ "%" ] [ "%%" ] settings.alarmUrl}"
            ];
          };
        };
        systemd.user.timers.orca-server-alarm = {
          Unit.Description = "Ask the Orca server for an answer";
          Timer = { OnActiveSec = "5min"; OnUnitActiveSec = "5min"; };
          Install.WantedBy = [ "timers.target" ];
        };
      })
    ]);

  checks = { pkgs, ... }: {
    orca-server-alarm = pkgs.runCommand "orca-server-alarm" { nativeBuildInputs = [ pkgs.python3 pkgs.jq ]; } ''
      python3 ${./alarm-receiver.py} received &
      until [ -s received.port ]; do sleep 0.1; done
      export XDG_RUNTIME_DIR=$PWD ORCA_ALARM_UNIT=orca-server ORCA_ALARM_URL=http://127.0.0.1:$(cat received.port)
      touch received
      up='{"result":{"runtime":{"state":"ready"}}}'
      check() { python3 ${./orca-server-alarm} echo "$1"; }
      posts() { wc -l < received; }
      expect() { [ "$2" = "$3" ] || { echo "FAIL $1: got $2, want $3"; exit 1; }; }

      check "$up"; check down; check down; check "$up"; check down; check down
      expect "two failures in a row stay silent" "$(posts)" 0
      check down
      expect "the third failure in a row alerts" "$(posts)" 1
      expect "the alert names the command that starts it again" \
        "$(jq '.[0].annotations.summary | contains("systemctl --user restart orca-server")' received)" true
      check "$up"; check "$up"
      expect "an answer clears the alert once" "$(posts)" 2
      touch orca-server/stopped
      for _ in 1 2 3 4; do check down; done
      expect "a server that was stopped on purpose never alerts" "$(posts)" 2
      rm orca-server/stopped
      echo '{"slept": -1000, "failures": 2, "since": "2026-01-01T00:00:00+00:00"}' > orca-server/alarm.json
      check down
      expect "the count starts again after sleep" "$(posts)" 2
      touch $out
    '';

    orca-server-command = pkgs.runCommand "orca-server-command" { } ''
      export HOME=$PWD/home PATH=$PWD/bin:$PATH
      state=$HOME/.local/state/orca-server
      copy=$HOME/.cache/orca/appimage/build
      mkdir -p bin units "$state" "$HOME/.config/orca" "$HOME/.local/bin" "$copy/copy/resources/bin" "$HOME/.cache/orca/appimage/launcher"
      touch "$copy/copy/resources/bin/orca-ide"
      echo /opt/Orca.AppImage > "$copy/source-appimage"
      ln -s "$copy/copy/resources/bin/orca-ide" "$HOME/.cache/orca/appimage/launcher/installed"
      cat > "$HOME/.local/bin/orca-ide" <<'EOF'
      #!${pkgs.runtimeShell}
      pid=$(cat "$ORCA_USER_DATA_PATH/pid" 2>/dev/null)
      [ "$pid" != unknown ] || exit 1
      if [ -n "$pid" ] && [ -e "/proc/$pid" ]; then app='{"running":true,"pid":'$pid'}'; else app='{"running":false,"pid":null}'; fi
      echo '{"result":{"app":'$app',"runtime":{"state":"ready"}}}'
      EOF
      cat > bin/systemctl <<EOF
      #!${pkgs.runtimeShell}
      echo "systemctl \$*" >> $PWD/calls
      case "\$2 \$3" in
        "stop orca-server.service") rm -f "$PWD/units/\$3"; xargs -r kill < "$PWD/main" 2>/dev/null; rm -f "$PWD/main" ;;
        stop*) rm -f "$PWD/units/\$3" ;;
        "show orca-server.service") cat "$PWD/main" ;;
        "start orca-server.service") "$PWD/bin/supervise" > /dev/null 2>&1 & echo \$! > "$PWD/main"; sleep 1 ;;
      esac
      EOF
      cat > bin/supervise <<EOF
      #!${pkgs.runtimeShell}
      sleep 300 &
      echo \$! > "$HOME/.config/orca/pid"
      wait
      EOF
      cat > bin/busctl <<EOF
      #!${pkgs.runtimeShell}
      cat "$PWD/keyring"
      EOF
      cat > bin/systemd-run <<EOF
      #!${pkgs.runtimeShell}
      unit=$PWD/units/orca-server-window.service
      [ ! -e "\$unit" ] || { echo "Unit was already loaded" >&2; exit 1; }
      touch "\$unit"
      EOF
      chmod +x bin/* "$HOME/.local/bin/orca-ide"
      run() { status=0; ${pkgs.bash}/bin/bash ${commandFor pkgs} "$@" 2> said || status=$?; }
      fail() { echo "FAIL $1 (exit $status)"; cat said; exit 1; }
      opened() { [ -e units/orca-server-window.service ]; }

      mkdir -p "$HOME/.config/orca-window"
      sleep 300 & window=$!
      echo "$window" > "$HOME/.config/orca-window/pid"
      touch units/orca-server-window.service "$state/owns-profile"
      disown "$window"
      run back
      [ "$status" = 0 ] && opened && [ ! -e "$state/owns-profile" ] || fail "back opens the app while the window is still open"
      [ ! -e "/proc/$window" ] || fail "back closes the window of the stopped server"

      echo unknown > "$HOME/.config/orca/pid"
      run takeover
      [ "$status" = 1 ] && [ ! -e "$state/owns-profile" ] && [ ! -e "$state/profile-before-takeover" ] || fail "takeover changes nothing when it cannot tell whether the app runs"

      rm "$HOME/.config/orca/pid" units/*
      run takeover
      [ "$status" = 0 ] && opened && [ -e "$state/owns-profile" ] || fail "takeover accepts a server that runs as a child of the service"
      server=$(cat "$HOME/.config/orca/pid")
      kill "$(cat main)"
      [ -e "/proc/$server" ] || fail "the server outlives its supervisor in this test"
      run quit-leftover
      [ "$status" = 0 ] && [ ! -e "/proc/$server" ] || fail "quit-leftover stops a server without a supervisor"

      export XDG_RUNTIME_DIR=$PWD
      mkdir -p orca-server
      echo "b true" > keyring
      run note-keyring
      [ -e orca-server/keyring-locked ] || fail "a start with a locked keyring is noted"
      echo "b false" > keyring
      run restart-after-unlock
      grep -q "try-restart orca-server.service" calls || fail "an unlocked keyring restarts the server"
      run note-keyring
      [ ! -e orca-server/keyring-locked ] || fail "a start with an open keyring clears the note"
      rm -r "$state/owns-profile" "$state/profile-before-takeover" "$HOME/.config/orca/pid" units/*

      printf '#!${pkgs.runtimeShell}\nexit 1\n' > bin/cp
      chmod +x bin/cp
      run takeover
      [ "$status" = 1 ] && opened && [ ! -e "$state/owns-profile" ] && [ ! -e "$state/profile-before-takeover.partial" ] || fail "a failed copy opens the app again"
      touch $out
    '';
  };
}
