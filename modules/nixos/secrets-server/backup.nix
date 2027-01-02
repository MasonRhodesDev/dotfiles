{ config, lib, pkgs, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.dotfiles.nixos.secretsServer;
  folder = "/var/lib/secrets-server-backup";
  sends = cfg.backup.target != null;
  knownHosts = pkgs.writeText "secrets-server-backup-known-hosts" "${lib.last (lib.splitString "@" (toString cfg.backup.target))} ${toString cfg.backup.hostKey}\n";
in
{
  options.dotfiles.nixos.secretsServer.backup = {
    recipients = mkOption {
      type = types.nonEmptyListOf (types.strMatching "age1[a-z0-9]+");
      description = "Public age keys that can open a backup. Their private halves belong on paper or on a USB stick, never on this machine or on the one that stores the backups.";
    };
    target = mkOption {
      type = types.nullOr (types.strMatching "[a-z0-9_-]+@[A-Za-z0-9.-]+");
      default = null;
      example = "vault@nas.example.com";
      description = "The SSH login that stores the backups. It gets the command `receive <name>` and the file on standard input, and should be able to do nothing but add a new file. Null keeps the backups on this machine only.";
    };
    hostKey = mkOption {
      type = types.nullOr types.str;
      default = null;
      description = "The SSH host key of the target, as type and key.";
    };
    calendar = mkOption {
      type = types.str;
      default = "03:30";
      description = "The systemd calendar of the backup.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [{
      assertion = sends -> cfg.backup.hostKey != null;
      message = "dotfiles.nixos.secretsServer.backup.target needs backup.hostKey, or the backup would go to whoever answers.";
    }];

    systemd.services.secrets-server-backup = {
      description = "Lock a copy of the secrets and send it away";
      after = [ "postgresql.target" "network-online.target" ];
      wants = [ "network-online.target" ];
      startAt = cfg.backup.calendar;
      path = [ config.services.postgresql.package config.systemd.package pkgs.age pkgs.gnutar pkgs.openssh pkgs.util-linux ];
      serviceConfig = {
        Type = "oneshot";
        StateDirectory = "secrets-server-backup";
        StateDirectoryMode = "0700";
        PrivateTmp = true;
        UMask = "0077";
      };
      script = ''
        set -o pipefail
        work=$(mktemp -d)
        trap 'rm -rf "$work"' EXIT
        name=secrets-$(date -u +%Y%m%dT%H%M%SZ).tar.age
        runuser -u postgres -- pg_dump -Fc infisical > "$work/infisical.dump"
        journalctl --no-pager -o short-iso --since -26h -t secrets_access -t sshd -t sshd-session -t secrets-server-action > "$work/access.log"
        tar -c -C "$work" infisical.dump access.log \
          | age ${lib.concatMapStringsSep " " (key: "-r ${key}") cfg.backup.recipients} -o "$work/$name"
        mv "$work/$name" ${folder}/
        ${lib.optionalString sends ''
          [ -s ${folder}/send.key ] || ssh-keygen -q -t ed25519 -N "" -C secrets-server-backup -f ${folder}/send.key
          ssh -F none -i ${folder}/send.key -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=20 -o StrictHostKeyChecking=yes \
            -o UserKnownHostsFile=${knownHosts} ${cfg.backup.target} "receive $name" < "${folder}/$name"
        ''}
        echo "$name" > ${folder}/last-good
        ls -1 ${folder}/secrets-*.tar.age | head -n -7 | while read -r old; do rm -- "$old"; done
      '';
    };
    systemd.timers.secrets-server-backup.timerConfig.Persistent = true;
  };
}
