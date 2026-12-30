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
      case "$1 $2" in
        "environment list") cat "$ORCA_USER_DATA_PATH/servers"; exit ;;
        "environment add") echo "$ORCA_USER_DATA_PATH $*" >> "$HOME/added"; exit ;;
      esac
      pid=$(cat "$ORCA_USER_DATA_PATH/pid" 2>/dev/null)
      [ "$pid" != unknown ] || exit 1
      if [ -n "$pid" ] && [ -e "/proc/$pid" ]; then app='{"running":true,"pid":'$pid'}'; else app='{"running":false,"pid":null}'; fi
      echo '{"result":{"app":'$app',"runtime":{"state":"ready"}}}'
      EOF
      cat > bin/systemctl <<EOF
      #!${pkgs.runtimeShell}
      echo "systemctl \$*" >> $PWD/calls
      case "\$2 \$3" in
        "stop orca-server.service") read -r main < "$PWD/main" && kill "\$main" && while [ -e "/proc/\$main" ]; do sleep 0.1; done; rm -f "$PWD/main" ;;
        "show orca-server.service") cat "$PWD/main" ;;
        "start orca-server.service") "$PWD/bin/supervise" > /dev/null 2>&1 & echo \$! > "$PWD/main"; sleep 1 ;;
      esac
      EOF
      cat > bin/supervise <<EOF
      #!${pkgs.runtimeShell}
      ${pkgs.runtimeShell} -c 'trap "exit" TERM; [ ! -e "$PWD/hang" ] || trap "" TERM; while :; do sleep 0.2; done' server --user-data-dir=$HOME/.config/orca --serve &
      echo \$! > "$HOME/.config/orca/pid"
      ln -sfn "host-\$!" "$HOME/.config/orca/SingletonLock"
      trap 'kill %1; wait; exit' TERM
      wait
      EOF
      cat > bin/busctl <<EOF
      #!${pkgs.runtimeShell}
      cat "$PWD/keyring"
      EOF
      cat > bin/systemd-run <<EOF
      #!${pkgs.runtimeShell}
      unit=run-\$\$
      while [ \$# -gt 0 ]; do [ "\$1" != --unit ] || unit=\$2; shift; done
      [ ! -e "$PWD/units/\$unit" ] || { echo "Unit \$unit was already loaded" >&2; exit 1; }
      touch "$PWD/units/\$unit" $PWD/opened
      EOF
      chmod +x bin/* "$HOME/.local/bin/orca-ide"
      run() { rm -f opened; status=0; ${pkgs.bash}/bin/bash ${commandFor pkgs} "$@" 2> said || status=$?; }
      fail() { echo "FAIL $1 (exit $status)"; cat said; exit 1; }
      opened() { [ -e opened ]; }

      mkdir -p "$HOME/.config/orca-window"
      sleep 300 & window=$!
      echo "$window" > "$HOME/.config/orca-window/pid"
      touch "$state/owns-profile"
      disown "$window"
      run back
      [ "$status" = 0 ] && opened && [ ! -e "$state/owns-profile" ] || fail "back opens the app while the window is still open"
      [ ! -e "/proc/$window" ] || fail "back closes the window of the stopped server"

      echo unknown > "$HOME/.config/orca/pid"
      run takeover
      [ "$status" = 1 ] && [ ! -e "$state/owns-profile" ] && [ ! -e "$state/profile-before-takeover" ] || fail "takeover changes nothing when it cannot tell whether the app runs"

      server() { echo '{"name":"'$1'","endpoints":[{"endpoint":"ws://'$2'"}]}'; }
      echo '{"result":{"environments":['"$(server 'Known one' 127.0.0.1:4001/)","$(server 'New one' 127.0.0.1:4002/)"']}}' > "$HOME/.config/orca/servers"
      echo '{"result":{"environments":['"$(server 'Other name' 127.0.0.1:4001)"']}}' > "$HOME/.config/orca-window/servers"

      rm "$HOME/.config/orca/pid"
      run takeover
      [ "$status" = 0 ] && opened && [ -e "$state/owns-profile" ] || fail "takeover accepts a server that runs as a child of the service"
      grep -q 'orca pair --address ws://127.0.0.1:4002 --json.*orca-server join "New one"' said || fail "takeover names the server that the window does not know"
      ! grep -q "Known one" said || fail "takeover is silent about a server that the window knows under another name"

      rm "$HOME/.config/orca-window/servers"
      run join
      [ "$status" != 0 ] && ! grep -q "Known one" said || fail "join claims nothing about servers when the window's list cannot be read"
      run join "New one" <<< '{"result":{"url":"orca://pair?code=link"}}'
      [ "$status" = 0 ] && grep -qxF "$HOME/.config/orca-window environment add --name New one --pairing-code orca://pair?code=link" "$HOME/added" || fail "join gives the window the link from its input"
      ! grep -q "code=link" said || fail "join does not print the link"
      run join "New one" <<< "Permission denied"
      [ "$status" = 1 ] && [ "$(grep -vc -- "--name $(uname -n) " "$HOME/added")" = 1 ] || fail "join adds nothing without a link"
      rm -r "$state/profile-before-takeover"
      run back
      [ "$status" = 0 ] && opened || fail "back opens the app although units of earlier windows are still loaded"
      touch hang
      run takeover
      [ "$status" = 0 ] && opened || fail "a second takeover opens a window although units of earlier windows are still loaded"

      server=$(cat "$HOME/.config/orca/pid")
      kill -KILL "$(cat main)"
      [ -e "/proc/$server" ] || fail "the server outlives its supervisor in this test"
      run quit-leftover
      [ "$status" = 0 ] && [ ! -e "/proc/$server" ] || fail "quit-leftover ends a hung server without a supervisor"
      sleep 300 & app=$!
      ln -sfn "host-$app" "$HOME/.config/orca/SingletonLock"
      run quit-leftover
      [ "$status" = 0 ] && [ -e "/proc/$app" ] || fail "quit-leftover leaves an app that is not the server alone"

      export XDG_RUNTIME_DIR=$PWD
      mkdir -p orca-server
      run restart-after-unlock
      ! grep -q try-restart calls || fail "a login without a note restarts nothing"
      echo > keyring
      run note-keyring
      [ -e orca-server/keyring-locked ] || fail "a start without an answer from the keyring is noted"
      echo "b true" > keyring
      run note-keyring
      [ -e orca-server/keyring-locked ] || fail "a start with a locked keyring is noted"
      echo "b false" > keyring
      run restart-after-unlock
      grep -q "try-restart orca-server.service" calls || fail "an open keyring restarts the server"
      run note-keyring
      [ ! -e orca-server/keyring-locked ] || fail "a start with an open keyring clears the note"
      rm -r "$state/owns-profile" "$state/profile-before-takeover" "$HOME/.config/orca/pid"

      printf '#!${pkgs.runtimeShell}\nexit 1\n' > bin/cp
      chmod +x bin/cp
      run takeover
      [ "$status" = 1 ] && opened && [ ! -e "$state/owns-profile" ] && [ ! -e "$state/profile-before-takeover.partial" ] || fail "a failed copy opens the app again"
      touch $out
    '';
  };
}
