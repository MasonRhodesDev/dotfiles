{ config, lib, pkgs, machine, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.dotfiles.nixos.autoApply;
  infisical = import ../../../solutions/secrets/runtime/_infisical.nix { inherit pkgs machine; };
  usesKey = cfg.deployKey != null;

  applyScript = pkgs.writeShellApplication {
    name = "auto-apply";
    runtimeInputs = [ config.nix.package config.systemd.package pkgs.coreutils pkgs.git pkgs.gnugrep pkgs.jq pkgs.openssh ]
      ++ lib.optional usesKey pkgs.infisical;
    text = builtins.readFile ./apply.sh;
  };

  healthCheck = pkgs.writeShellScript "auto-apply-health-check" ''
    set -eu
    export PATH=${lib.makeBinPath [ config.systemd.package pkgs.coreutils ]}
    for unit in ${lib.escapeShellArgs cfg.requiredUnits}; do
      for _ in {1..60}; do
        if systemctl is-active --quiet "$unit"; then continue 2; fi
        sleep 1
      done
      echo "$unit is not active" >&2
      exit 1
    done
    ${cfg.healthCheck}
  '';
in
{
  options.dotfiles.nixos.autoApply = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Poll the public and the private repository, and build and switch to each new pair of revisions, with no confirmation. Whoever can push to either branch gets root on this machine.";
    };
    flake = mkOption {
      type = types.strMatching "git\\+.+";
      example = "git+https://github.com/you/dotfiles";
      description = "The public repository, as a git+ flake reference with no query.";
    };
    private = mkOption {
      type = types.strMatching "git\\+.+";
      example = "git+ssh://git@github.com/you/dotfiles-private";
      description = "The repository that overrides the flake's private input, as a git+ flake reference with no query.";
    };
    branch = mkOption {
      type = types.str;
      default = "main";
      description = "The branch both repositories are followed on.";
    };
    interval = mkOption {
      type = types.str;
      default = "5min";
      description = "How long after one run ends the next one starts.";
    };
    retrySec = mkOption {
      type = types.ints.positive;
      default = 3600;
      description = "How long to wait before building a pair again after its build failed. The same wait applies to a pair that was rolled back for a network outage. A pair that was rolled back for another reason is never tried again.";
    };
    outageRetries = mkOption {
      type = types.ints.unsigned;
      default = 3;
      description = "How many times to try a pair again that was rolled back while the repositories were out of reach from the previous system too.";
    };
    settleSec = mkOption {
      type = types.ints.unsigned;
      default = 30;
      description = "How long to wait after a switch before looking for units that fail.";
    };
    memoryMiB = mkOption {
      type = types.ints.positive;
      default = 6144;
      description = "Memory, in MiB, that evaluation, building and switching may use together. No swap. Builds run in the service and not in the Nix daemon, so this covers them.";
    };
    maxJobs = mkOption {
      type = types.ints.positive;
      default = 1;
      description = "Builds to run at once.";
    };
    cores = mkOption {
      type = types.ints.positive;
      default = 2;
      description = "Cores each build may use.";
    };
    requiredUnits = mkOption {
      type = types.listOf types.str;
      default = lib.optional config.services.openssh.enable (if config.services.openssh.startWhenNeeded then "sshd.socket" else "sshd.service")
        ++ lib.optional config.services.tailscale.enable "tailscaled.service";
      defaultText = lib.literalMD "sshd and tailscaled, where they are enabled";
      description = "System units that must be active after a switch.";
    };
    healthCheck = mkOption {
      type = types.lines;
      default = "";
      description = "Shell commands to run as root after a switch. A failure rolls it back. The new configuration's commands run, not the old one's.";
    };
    deployKey = mkOption {
      type = types.nullOr (types.strMatching "/.+");
      default = null;
      example = "/auto-apply/DEPLOY_KEY";
      description = "The folder and name, in the Infisical project private.infisical names, of the SSH private key that reads the repositories. It is held in a tmpfs directory for the length of a run. The service does nothing while the secret does not exist. Null to connect with no key.";
    };
    infisicalIdentity = mkOption {
      type = types.str;
      default = "${machine.user.home}/.config/infisical/machine.env";
      defaultText = lib.literalMD "`.config/infisical/machine.env` in the owner's home";
      description = "The file that holds the Infisical machine identity that reads deployKey. Only the client id and secret are taken from it.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [{
      assertion = usesKey -> infisical.project != null;
      message = "dotfiles.nixos.autoApply.deployKey needs private.infisical.projectId and private.infisical.environment in the machine's entry.";
    }];

    boot.loader.systemd-boot.configurationLimit = lib.mkDefault 20;

    programs.ssh.knownHosts."github.com".publicKey = lib.mkDefault "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";

    environment.etc."auto-apply/health-check".source = healthCheck;

    systemd.services.auto-apply = {
      description = "Apply the newest merged configuration";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      restartIfChanged = false;
      unitConfig.X-StopOnRemoval = false;
      environment = {
        HOME = "%t/auto-apply";
        XDG_CACHE_HOME = "%C/auto-apply";
        AUTO_APPLY_FLAKE = cfg.flake;
        AUTO_APPLY_PRIVATE = cfg.private;
        AUTO_APPLY_BRANCH = cfg.branch;
        AUTO_APPLY_MACHINE = machine.name;
        AUTO_APPLY_RETRY = toString cfg.retrySec;
        AUTO_APPLY_OUTAGE_RETRIES = toString cfg.outageRetries;
        AUTO_APPLY_SETTLE = toString cfg.settleSec;
        AUTO_APPLY_MAX_JOBS = toString cfg.maxJobs;
        AUTO_APPLY_CORES = toString cfg.cores;
        AUTO_APPLY_DEPLOY_KEY = if usesKey then cfg.deployKey else "";
      } // lib.optionalAttrs usesKey {
        AUTO_APPLY_IDENTITY = cfg.infisicalIdentity;
        AUTO_APPLY_LOGIN = "${infisical.login}";
        AUTO_APPLY_PROJECT = infisical.project.projectId;
        AUTO_APPLY_ENVIRONMENT = infisical.project.environment;
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe applyScript;
        RuntimeDirectory = "auto-apply";
        RuntimeDirectoryMode = "0700";
        StateDirectory = "auto-apply";
        CacheDirectory = "auto-apply";
        MemoryMax = "${toString cfg.memoryMiB}M";
        MemorySwapMax = "0";
        OOMPolicy = "continue";
        IOWeight = 50;
        CPUWeight = 50;
      };
    };

    systemd.timers.auto-apply = {
      description = "Look for a newly merged configuration";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnActiveSec = "1min";
        OnUnitInactiveSec = cfg.interval;
      };
    };
  };
}
