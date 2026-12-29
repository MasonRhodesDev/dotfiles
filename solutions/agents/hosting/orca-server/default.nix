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
          environment.ORCA_USER_DATA_PATH = "${home}/.config/orca";
          systemd = {
            Unit = { StartLimitIntervalSec = 300; StartLimitBurst = 5; };
            Service = {
              RuntimeDirectory = "orca-server";
              RuntimeDirectoryPreserve = true;
              ExecStartPre = "/usr/bin/env rm -f %t/orca-server/stopped %h/.config/orca/serve-supervisor-brake.json";
              ExecStop = "/bin/sh -c 'test -z \"$MAINPID\" || touch %t/orca-server/stopped'";
              KillMode = "process";
              TimeoutStopSec = 90;
              TasksMax = "infinity";
            };
          };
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
              "ORCA_ALARM_URL=${settings.alarmUrl}"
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
  };
}
