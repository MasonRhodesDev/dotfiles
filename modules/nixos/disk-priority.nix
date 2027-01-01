{ config, lib, pkgs, ... }:
let
  cfg = config.dotfiles.nixos.diskPriority;
  ci = config.dotfiles.nixos.ciUser;
  ciUid = config.users.users.${ci.name}.uid;

  builds = "builds.slice";
  low = 10;
  high = 10000;

  sessionsFirst = pkgs.writeTextDir "lib/systemd/system/session-.scope.d/10-disk-priority.conf" ''
    [Scope]
    IOWeight=${toString high}
  '';

  setScheduler = pkgs.writeShellScript "disk-priority-scheduler" ''
    set -eu
    for queue in /sys/block/*/queue; do
      case $queue in /sys/block/loop*) continue ;; esac
      read -r rotational < "$queue/rotational"
      if [ "$rotational" = 1 ]; then echo "$1" > "$queue/scheduler"; fi
    done
  '';
in
{
  options.dotfiles.nixos.diskPriority.enable = lib.mkEnableOption "disk weights on spinning disks, with Nix builds, automatic switches and the CI user ranked below login sessions and the owner's services and scopes";

  config = lib.mkIf cfg.enable {
    assertions = [{
      assertion = ci.enable -> ciUid != null;
      message = "dotfiles.nixos.diskPriority ranks the CI user by its slice, which is named after its uid. Set users.users.${ci.name}.uid, to the value `id -u ${ci.name}` prints if the user exists.";
    }];

    hardware.block.defaultSchedulerRotational = "bfq";
    boot.kernelModules = [ "bfq" ];
    system.activationScripts.diskPriority = ''
      if [ -e /run/booted-system ]; then ${pkgs.kmod}/bin/modprobe bfq; fi
    '';

    systemd.packages = [ sessionsFirst ];

    systemd.slices = {
      builds = {
        description = "Builds, behind everything else on the disk";
        sliceConfig.IOWeight = low;
      };
    } // lib.optionalAttrs (ci.enable && ciUid != null) {
      "user-${toString ciUid}" = {
        overrideStrategy = "asDropin";
        sliceConfig.IOWeight = low;
      };
    };

    systemd.services = {
      nix-daemon.serviceConfig.Slice = builds;
      "user@".serviceConfig.IOWeight = 100;
      disk-priority = {
        description = "Schedule spinning disks by weight";
        wantedBy = [ "multi-user.target" ];
        after = [ "systemd-modules-load.service" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${setScheduler} bfq";
          ExecStop = "${setScheduler} mq-deadline";
        };
      };
    } // lib.optionalAttrs config.dotfiles.nixos.autoApply.enable {
      auto-apply.serviceConfig.Slice = builds;
    };
  };
}
