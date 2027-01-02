{ config, lib, pkgs, machine, ... }:
let
  inherit (lib) mkOption types;
  nixos = config.dotfiles.nixos;
  cfg = nixos.secretsServer;
  owner = machine.user.name;
  from = cfg.admins ++ cfg.shell.addresses;
  byPassword = cfg.shell.secondFactor == "password";
  seconds = minutes: toString (minutes * 60);

  oneSession = ''
    mkdir "$XDG_RUNTIME_DIR/connection-$XDG_SESSION_ID" 2> /dev/null || {
      echo "Each connection runs one session. Connect again." >&2
      exit 1
    }
    connection=$PPID
    trap '(sleep 0.3; kill "$connection") > /dev/null 2>&1 < /dev/null &' EXIT
  '';

  actions = pkgs.writeShellApplication {
    name = "secrets-server";
    runtimeInputs = [ config.nix.package config.systemd.package config.services.postgresql.package pkgs.age pkgs.audit pkgs.coreutils pkgs.curl pkgs.git pkgs.gnugrep pkgs.gnutar pkgs.jq pkgs.util-linux ];
    runtimeEnv = {
      FLAKE = cfg.update.flake;
      PRIVATE = cfg.update.private;
      HOST_NAME = nixos.hostName;
    };
    text = builtins.readFile ./secrets-server.sh;
  };

  remote = pkgs.writeShellApplication {
    name = "secrets-server-remote";
    runtimeInputs = [ pkgs.coreutils pkgs.util-linux actions ];
    runtimeEnv = {
      ADMINS = toString cfg.admins;
      KEYBOARD_ONLY = toString (!byPassword);
    };
    text = oneSession + builtins.readFile ./remote.sh;
  };

  session = pkgs.writeShellScript "secrets-server-session" ''
    PATH=${pkgs.coreutils}/bin:$PATH
    ${oneSession}
    ${pkgs.bashInteractive}/bin/bash --login
  '';
in
{
  options.dotfiles.nixos.secretsServer = {
    shell = {
      secondFactor = mkOption {
        type = types.enum [ "hardware" "password" ];
        default = "hardware";
        description = "What a connection needs besides the key. With hardware, the key lives on a hardware key and wants a touch and its PIN. With password, the key lives in the phone and the login password is asked each time. Only admins may connect then, because an agent on another device could read the password as it is typed.";
      };
      keys = mkOption {
        type = types.listOf (types.strMatching "(sk-ssh-ed25519@openssh\\.com|sk-ecdsa-sha2-nistp256@openssh\\.com|ssh-ed25519|ecdsa-sha2-nistp256) [A-Za-z0-9+/=]+( .*)?");
        default = [ ];
        description = "The SSH keys that open the shell and run the root actions.";
      };
      passwordHashFile = mkOption {
        type = types.str;
        default = "/etc/secrets-server/login-password";
        description = "With the password as second factor, a file on the machine with the hash that mkpasswd prints. It is the password of the owner and of root.";
      };
      addresses = mkOption {
        type = types.listOf (types.strMatching "[0-9a-fA-F.:]+");
        default = [ ];
        description = "Addresses besides the admins that may open the shell and run the root actions that change no software. Name a device here when agents run on it.";
      };
      idleMinutes = mkOption {
        type = types.ints.positive;
        default = 5;
        description = "End a shell after this time without input or output.";
      };
      maxMinutes = mkOption {
        type = types.ints.positive;
        default = 30;
        description = "End every login session after this time, used or not.";
      };
    };
    consoleKeys = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Lines of pamu2fcfg, one for each user. At the keyboard of the machine, login needs the password and one of these hardware keys.";
    };
    update = {
      flake = mkOption {
        type = types.strMatching "git\\+https://[^?#]+";
        example = "git+https://example.com/you/dotfiles";
        description = "The public repository that an update is built from, with no query. An update names one commit of it.";
      };
      private = mkOption {
        type = types.str;
        default = "path:/etc/secrets-server/private";
        description = "What overrides the flake's private input in an update. By default a folder on this machine, so that no push to another repository changes who may connect.";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [{
      assertion = byPassword -> cfg.shell.addresses == [ ];
      message = "dotfiles.nixos.secretsServer.shell.addresses needs hardware keys, because an agent on those devices could read the login password.";
    }];

    environment.systemPackages = [ actions ];
    environment.etc."u2f-mappings".text = lib.concatMapStrings (line: "${line}\n") cfg.consoleKeys;

    security.pam.u2f = {
      control = "required";
      settings = {
        authfile = "/etc/u2f-mappings";
        cue = true;
        pinverification = 1;
        userpresence = 1;
      };
    };
    security.pam.services.login.u2f.enable = !byPassword;

    users.users = lib.genAttrs [ owner "root" ] (_: {
      openssh.authorizedKeys.keys = map (key: "restrict,pty ${key}") cfg.shell.keys;
      hashedPasswordFile = lib.mkIf byPassword cfg.shell.passwordHashFile;
    });

    services.openssh = {
      openFirewall = false;
      authorizedKeysInHomedir = false;
      hostKeys = lib.mkDefault [{ type = "ed25519"; path = "/etc/ssh/ssh_host_ed25519_key"; }];
      settings = {
        PermitRootLogin = lib.mkForce (if byPassword then "yes" else "prohibit-password");
        PasswordAuthentication = lib.mkForce byPassword;
        AuthenticationMethods = if byPassword then "publickey,password" else "publickey";
        PubkeyAcceptedAlgorithms = "sk-ssh-ed25519@openssh.com,sk-ecdsa-sha2-nistp256@openssh.com"
          + lib.optionalString byPassword ",ssh-ed25519,ecdsa-sha2-nistp256";
        PubkeyAuthOptions = if byPassword then "none" else "verify-required";
        MaxAuthTries = 3;
        AllowUsers = lib.concatMap (address: [ "${owner}@${address}" "root@${address}" ]) from;
        MaxSessions = 1;
        DisableForwarding = true;
        PermitUserRC = false;
        PermitUserEnvironment = false;
        UnusedConnectionTimeout = 1;
        LoginGraceTime = 60;
        LogLevel = "VERBOSE";
      };
      extraConfig = ''
        Match User root
          ForceCommand ${lib.getExe remote}
        Match User ${owner}
          ForceCommand ${session}
          ChannelTimeout session=${seconds cfg.shell.idleMinutes}
        Match all
      '';
    };

    services.logind.settings.Login.KillUserProcesses = true;
    systemd.units."session-.scope" = {
      overrideStrategy = "asDropin";
      text = ''
        [Scope]
        RuntimeMaxSec=${seconds cfg.shell.maxMinutes}
      '';
    };

    services.cron.enable = lib.mkForce false;
    services.atd.enable = lib.mkForce false;

    systemd.services.audit-rules-nixos = {
      restartIfChanged = false;
      stopIfChanged = false;
    };
    security.auditd.enable = true;
    security.audit = {
      enable = "lock";
      rules = [ "-a always,exit -F arch=b64 -S execve,execveat -F auid!=unset -k session" ];
    };
  };
}
