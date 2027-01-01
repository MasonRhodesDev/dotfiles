let
  program = pkgs: pkgs.writeShellApplication {
    name = "machine-copy";
    runtimeInputs = [ pkgs.coreutils pkgs.git pkgs.openssh pkgs.python3 pkgs.rsync ];
    text = ''exec python3 -I ${./machine-copy} "$@"'';
  };

  defaults = {
    rate = "8M";
    minFreeGb = 60;
    warnFreeGb = 80;
    maxAgeHours = 30;
    databases = [ ];
    parts = [ ];
    each = [ ];
    repos = [ ];
    exclude = [
      ".credentials.json" "auth.json" "*.key" "*.pem" "*.token" "*secret-store*" "*keypair*"
      "id_ed25519*" "id_rsa*" ".env" ".env.local" "machine.env"
    ];
    rebuilt = [
      "node_modules/" "target/" "build/" ".gradle/" ".dart_tool/" ".venv/" "__pycache__/" ".next/" ".turbo/"
    ];
  };

  settingsFor = name: settings: defaults // { inherit name; } // removeAttrs settings [ "calendar" ]
    // (if settings ? health then { health = { maxAgeHours = 48; known = { }; } // settings.health; } else { });
in
{
  name = "Machine copy";
  description = "Copies the parts of another machine that exist nowhere else to this one each night, over SSH and slowly. Unchanged files are stored once and no copy is deleted. An Alertmanager hears about a copy that failed or is too old, about files that cannot be read, about little free space and about a disk that gets worse. Inert without private.machineCopy.";
  platforms = [ "linux" ];

  linux.home = { lib, pkgs, machine, ... }:
    let
      copies = machine.private.machineCopy or { };
      units = name: settings:
        let
          file = pkgs.writeText "machine-copy-${name}.json" (builtins.toJSON (settingsFor name settings));
          run = command: "${lib.getExe (program pkgs)} ${command} ${file}";
        in
        {
          services."machine-copy-${name}" = {
            Unit = {
              Description = "Copy what exists only on ${name}";
              StartLimitIntervalSec = "12h";
              StartLimitBurst = 3;
              X-SwitchMethod = "keep-old";
            };
            Service = {
              Type = "oneshot";
              ExecStart = run "copy";
              Restart = "on-failure";
              RestartSec = "30min";
              TimeoutStartSec = "6h";
              Nice = 10;
              IOWeight = 50;
              MemoryMax = "2G";
              MemorySwapMax = 0;
            };
          };
          services."machine-copy-${name}-watch" = {
            Unit.Description = "Alert when the copy of ${name} or its disk needs a look";
            Service = { Type = "oneshot"; ExecStart = run "watch"; };
          };
          timers."machine-copy-${name}" = {
            Unit.Description = "Copy what exists only on ${name}";
            Timer = { OnCalendar = settings.calendar or "*-*-* 03:30"; Persistent = true; };
            Install.WantedBy = [ "timers.target" ];
          };
          timers."machine-copy-${name}-watch" = {
            Unit.Description = "Look at the copy of ${name}";
            Timer = { OnActiveSec = "15min"; OnUnitActiveSec = "15min"; };
            Install.WantedBy = [ "timers.target" ];
          };
        };
    in
    lib.mkIf (copies != { }) {
      systemd.user = lib.mkMerge (lib.mapAttrsToList units copies);
    };

  checks = { pkgs, ... }: {
    machine-copy = pkgs.runCommand "machine-copy" { nativeBuildInputs = [ pkgs.git pkgs.python3 pkgs.rsync pkgs.util-linux ]; } ''
      python3 ${./test.py} ${./machine-copy} ${../../agents/hosting/orca-server/alarm-receiver.py} ${builtins.toFile "defaults.json" (builtins.toJSON defaults)}
      touch $out
    '';
  };
}
