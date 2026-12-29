let
  program = pkgs: pkgs.writeShellApplication {
    name = "rom-copy";
    runtimeInputs = [ pkgs.coreutils pkgs.openssh pkgs.rsync pkgs.util-linux ];
    bashOptions = [ ];
    text = builtins.readFile ./rom-copy;
  };
in
{
  name = "ROM copy";
  description = "Copies a folder of game ROMs to a server several times a day, and compares both by checksum once a week. The server decides what happens to deleted files. Inert without private.romCopy.";
  platforms = [ "linux" ];

  linux.home = { config, lib, pkgs, machine, ... }:
    let
      settings = machine.private.romCopy or null;
      unit = { mode, description, calendar }: {
        services.${unitName mode} = {
          Unit.Description = description;
          Service = {
            Type = "oneshot";
            ExecStart = "${lib.getExe (program pkgs)} ${mode}";
            Environment = lib.mapAttrsToList (name: value: "ROM_COPY_${name}=${value}") {
              SOURCE = settings.source;
              SERVER = settings.server;
              KEY = settings.key or "${config.home.homeDirectory}/.ssh/rom-copy";
            };
            Nice = 19;
            IOSchedulingClass = "idle";
            TimeoutStartSec = "6h";
          };
        };
        timers.${unitName mode} = {
          Unit.Description = description;
          Timer = { OnCalendar = calendar; Persistent = true; RandomizedDelaySec = "5min"; };
          Install.WantedBy = [ "timers.target" ];
        };
      };
      unitName = mode: if mode == "copy" then "rom-copy" else "rom-copy-${mode}";
    in
    lib.mkIf (settings != null) {
      home.packages = [ (program pkgs) ];
      systemd.user = lib.mkMerge [
        (unit { mode = "copy"; description = "Copy the game ROMs to the server"; calendar = settings.calendar or "*-*-* 00/4:00:00"; })
        (unit { mode = "verify"; description = "Compare the game ROMs with their copy on the server"; calendar = settings.verifyCalendar or "Sat *-*-* 14:00:00"; })
      ];
    };

  checks = { pkgs, ... }: {
    rom-copy = pkgs.runCommand "rom-copy" { nativeBuildInputs = [ pkgs.rsync pkgs.util-linux ]; } ''
      mkdir -p bin roms/ps2 server/current
      echo game > "roms/ps2/Game, The (USA) [!].iso"
      cat > bin/ssh <<'EOF'
      #!${pkgs.runtimeShell}
      all="$*"
      command=''${all##* server }
      echo "$command" >> "$CALLS"
      case $command in
        ready) [ ! -e held ] && exit "$READY" ;;
        report*) exit 0 ;;
        *) cd "$SERVER" && eval "$command" ;;
      esac
      EOF
      chmod +x bin/ssh
      export PATH=$PWD/bin:$PATH CALLS=$PWD/calls SERVER=$PWD/server READY=0
      export ROM_COPY_SOURCE=$PWD/roms ROM_COPY_SERVER=server ROM_COPY_KEY=$PWD/key
      run() { : > calls; status=0; ${pkgs.runtimeShell} ${./rom-copy} "$@" > said 2>&1 || status=$?; }
      expect() { [ "$status $(grep -v '^rsync' calls | tr '\n' ,)" = "$2" ] || { echo "FAIL $1: exit $status"; cat calls said; exit 1; }; }

      run
      expect "a copy reports that it worked" "0 ready,report copy ok,"
      cmp roms/ps2/* server/current/ps2/*
      run verify
      expect "equal files pass the check" "0 ready,report copy ok,report verify ok,"
      touch -r server/current/ps2/* stamp
      echo gone > server/current/ps2/*
      touch -r stamp server/current/ps2/*
      run verify
      expect "a damaged copy fails the check" "1 ready,report copy ok,report verify failed,"
      grep -q "Game, The" said || { echo "FAIL the damaged file is named"; exit 1; }
      touch held
      (flock 9; touch locked; sleep 2; rm held) 9< roms &
      until [ -e locked ]; do sleep 0.1; done
      run
      expect "a run waits until the other one is done" "0 ready,report copy ok,"
      READY=75 run
      expect "a busy server puts the copy off without an error" "0 ready,"
      READY=255 run
      expect "a server that does not answer is an error" "1 ready,"
      ROM_COPY_SOURCE=$PWD/missing run
      expect "a missing folder is reported" "1 ready,report copy failed,"
      mkdir empty
      ROM_COPY_SOURCE=$PWD/empty run
      expect "an empty folder never empties the copy" "1 ready,report copy failed,"
      [ -s server/current/ps2/* ]
      touch $out
    '';
  };
}
