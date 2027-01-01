{ config, lib, pkgs, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.dotfiles.nixos.diskHealth;
  report = pkgs.writeShellApplication {
    name = "disk-health";
    runtimeInputs = [ pkgs.coreutils pkgs.jq pkgs.smartmontools ];
    text = builtins.readFile ./disk-health;
  };
in
{
  options.dotfiles.nixos.diskHealth = {
    devices = mkOption {
      type = types.listOf (types.strMatching "/dev/.+");
      default = [ ];
      example = [ "/dev/sda" ];
      description = "ATA disks whose own error counts are written to /var/lib/disk-health/<name>.json, which every user can read. The file holds no serial number. The disk is only asked for its counts, and no self-test starts.";
    };
    calendar = mkOption {
      type = types.str;
      default = "*-*-* 03:00";
      description = "When the counts are read, as a systemd calendar.";
    };
  };

  config = lib.mkIf (cfg.devices != [ ]) {
    systemd.services.disk-health = {
      description = "Write the error counts of the disks";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${lib.getExe report} ${lib.escapeShellArgs cfg.devices}";
        StateDirectory = "disk-health";
        StateDirectoryMode = "0755";
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateNetwork = true;
        NoNewPrivileges = true;
      };
    };
    systemd.timers.disk-health = {
      description = "Read the error counts of the disks";
      wantedBy = [ "timers.target" ];
      timerConfig = { OnCalendar = cfg.calendar; OnActiveSec = "1min"; Persistent = true; };
    };
  };
}
