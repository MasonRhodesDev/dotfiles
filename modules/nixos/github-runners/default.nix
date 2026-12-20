{ config, lib, pkgs, ... }:
let
  inherit (lib) mkOption types;
  ci = config.dotfiles.nixos.ciUser;
  cfg = ci.githubRunners;

  slice = "runners.slice";
  incompleteStatus = 78;
  imageTag = "dotfiles-github-runner:${builtins.substring 0 16 (builtins.hashFile "sha256" cfg.dockerfile)}";
  buildContext = pkgs.writeTextDir "Dockerfile" (builtins.readFile cfg.dockerfile);

  hostScript = pkgs.writeShellApplication {
    name = "github-runner";
    runtimeInputs = [ config.dotfiles.nixos.rootlessDocker.package config.systemd.package pkgs.coreutils ];
    text = builtins.readFile ./host.sh;
  };

  unitName = key: "github-runner-${key}";
  tokenFile = key: "${cfg.registrationDir}/${key}";

  runnerType = types.submodule ({ name, ... }: {
    options = {
      url = mkOption {
        type = types.str;
        example = "https://github.com/example-org";
        description = "The organization or repository URL the runner registers with. A personal account has no account-wide runners, so use one entry per repository there.";
      };
      name = mkOption {
        type = types.str;
        default = name;
        description = "The runner's name on GitHub.";
      };
      labels = mkOption {
        type = types.listOf types.str;
        default = [ ];
        example = [ "ci-fallback" ];
        description = "Labels on top of GitHub's defaults (self-hosted, Linux, X64).";
      };
    };
  });
in
{
  options.dotfiles.nixos.ciUser.githubRunners = {
    runners = mkOption {
      type = types.attrsOf runnerType;
      default = { };
      description = "GitHub Actions runners, one per registration target. Each runs as the CI user in the CI user's rootless Docker, in a container created from the image for one job and removed after it, and is registered once with a one-time token (see the README).";
    };
    dockerfile = mkOption {
      type = types.path;
      default = ./gha-runner.Dockerfile;
      description = "The runner image's Dockerfile, built locally in the CI user's Docker. The image needs the runner in /home/runner, a runner user, and setpriv.";
    };
    registrationDir = mkOption {
      type = types.str;
      default = "/run/github-runner-registration";
      description = "A tmpfs directory only the CI user can read. Root writes a registration token to <registrationDir>/<runner> and restarts the runner, which consumes and deletes it.";
    };
    memoryMiB = mkOption {
      type = types.ints.positive;
      default = 6144;
      description = "Memory, in MiB, that one runner container, the image build, and all of them together may use. No swap.";
    };
    cpus = mkOption {
      type = types.ints.positive;
      default = 4;
      description = "CPUs that one runner container and all of them together may use. A container gets at most the CPUs the machine has.";
    };
    pids = mkOption {
      type = types.ints.positive;
      default = 4096;
      description = "Processes one runner container may run.";
    };
  };

  config = lib.mkIf (cfg.runners != { }) {
    assertions = [{
      assertion = ci.enable && ci.rootlessDocker && ci.linger;
      message = "dotfiles.nixos.ciUser.githubRunners needs dotfiles.nixos.ciUser.enable, ciUser.rootlessDocker and ciUser.linger, because the runners run only in the CI user's rootless Docker, which linger starts at boot.";
    }];

    systemd.tmpfiles.rules = [ "d ${cfg.registrationDir} 0700 ${ci.name} ${ci.name} -" ];

    systemd.user.slices.runners = {
      description = "GitHub Actions runners";
      unitConfig.ConditionUser = ci.name;
      sliceConfig = {
        MemoryMax = "${toString cfg.memoryMiB}M";
        MemorySwapMax = "0";
        CPUQuota = "${toString (cfg.cpus * 100)}%";
      };
    };

    systemd.user.services = lib.mapAttrs' (key: runner: lib.nameValuePair (unitName key) {
      description = "GitHub Actions runner ${runner.name}";
      wantedBy = [ "default.target" ];
      requires = [ "docker.service" ];
      after = [ "docker.service" ];
      unitConfig.ConditionUser = ci.name;
      environment = {
        DOCKER_HOST = "unix://%t/docker.sock";
        RUNNER_NAME = runner.name;
        RUNNER_URL = runner.url;
        RUNNER_LABELS = lib.concatStringsSep "," runner.labels;
        RUNNER_CONTAINER = unitName key;
        RUNNER_UNIT = "${unitName key}.service";
        RUNNER_TOKEN_FILE = tokenFile key;
        RUNNER_IMAGE = imageTag;
        RUNNER_BUILD_CONTEXT = "${buildContext}";
        RUNNER_CONTAINER_SCRIPT = "${./container.sh}";
        RUNNER_SLICE = slice;
        RUNNER_MEMORY_MIB = toString cfg.memoryMiB;
        RUNNER_CPUS = toString cfg.cpus;
        RUNNER_PIDS = toString cfg.pids;
        RUNNER_INCOMPLETE_STATUS = toString incompleteStatus;
      };
      serviceConfig = {
        ExecStart = lib.getExe hostScript;
        StateDirectory = "github-runners/${key}";
        StateDirectoryMode = "0700";
        Restart = "on-failure";
        RestartPreventExitStatus = incompleteStatus;
        RestartSec = 30;
        RestartSteps = 10;
        RestartMaxDelaySec = "30min";
        TimeoutStopSec = 120;
      };
    }) cfg.runners;
  };
}
