{ config, lib, pkgs, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.dotfiles.nixos.rootlessDocker;
in
{
  imports = [
    (lib.mkRenamedOptionModule [ "dotfiles" "nixos" "ciUser" "dockerPackage" ] [ "dotfiles" "nixos" "rootlessDocker" "package" ])
  ];

  options.dotfiles.nixos.rootlessDocker = {
    users = mkOption {
      type = types.listOf types.str;
      default = [ ];
      internal = true;
      description = "Users that each run their own rootless Docker daemon, with their own socket and data. Set by ciUser.rootlessDocker and owner.rootlessDocker. No docker group exists and root Docker stays off.";
    };
    package = mkOption {
      type = types.package;
      default = pkgs.docker;
      defaultText = lib.literalExpression "pkgs.docker";
      description = "Which Docker package rootless Docker uses.";
    };
  };

  config = lib.mkIf (cfg.users != [ ]) {
    virtualisation.docker.rootless = {
      enable = true;
      inherit (cfg) package;
    };

    systemd.user.services.docker.unitConfig.ConditionUser = lib.mkForce (map (user: "|${user}") cfg.users);

    environment.extraInit = ''
      if [ -z "$DOCKER_HOST" -a -n "$XDG_RUNTIME_DIR" ]; then
        case "$(${pkgs.coreutils}/bin/id -un)" in
          ${lib.concatMapStringsSep "|" lib.escapeShellArg cfg.users}) export DOCKER_HOST="unix://$XDG_RUNTIME_DIR/docker.sock" ;;
        esac
      fi
    '';
  };
}
