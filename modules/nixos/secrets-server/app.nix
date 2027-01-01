{ config, lib, pkgs, ... }:
let
  cfg = config.dotfiles.nixos.secretsServer;
  state = "/var/lib/secrets-server";
  uid = 1001;
  port = 8080;
  redisSocket = "/run/redis-infisical/redis.sock";
in
{
  config = lib.mkIf cfg.enable {
    dotfiles.nixos.secretsServer.image = lib.mkDefault (pkgs.dockerTools.pullImage (lib.importJSON ./image.json));

    users.users.infisical = { isSystemUser = true; group = "infisical"; inherit uid; };
    users.groups.infisical.gid = uid;

    services.postgresql = {
      enable = true;
      package = pkgs.postgresql_17;
      settings.listen_addresses = lib.mkForce "";
      ensureDatabases = [ "infisical" ];
      ensureUsers = [{ name = "infisical"; ensureDBOwnership = true; }];
    };

    services.redis.servers.infisical = {
      enable = true;
      user = "infisical";
      port = 0;
      unixSocket = redisSocket;
      unixSocketPerm = 600;
    };

    systemd.services.secrets-server-keys = {
      description = "Make the keys of Infisical once";
      before = [ "podman-infisical.service" ];
      requiredBy = [ "podman-infisical.service" ];
      path = [ pkgs.openssl ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        StateDirectory = "secrets-server";
        StateDirectoryMode = "0700";
        UMask = "0077";
      };
      script = ''
        cd ${state}
        [ -s infisical.env ] && exit 0
        {
          echo "ENCRYPTION_KEY=$(openssl rand -hex 16)"
          echo "AUTH_SECRET=$(openssl rand -base64 32)"
          echo "INSTANCE_SETUP_TOKEN=$(openssl rand -hex 16)"
        } > infisical.env.new
        mv infisical.env.new infisical.env
      '';
    };

    virtualisation.oci-containers = {
      backend = "podman";
      containers.infisical = {
        image = "${cfg.image.imageName}:${cfg.image.imageTag}";
        imageFile = cfg.image;
        pull = "never";
        user = "${toString uid}:${toString uid}";
        environmentFiles = [ "${state}/infisical.env" ];
        environment = {
          HOST = "127.0.0.1";
          PORT = toString port;
          SITE_URL = "https://${cfg.domain}";
          DB_CONNECTION_URI = "postgresql://infisical@localhost/infisical?host=/run/postgresql";
          REDIS_URL = redisSocket;
          TELEMETRY_ENABLED = "false";
          TRUSTED_PROXY_CIDRS = "127.0.0.1/32";
          ALLOW_INTERNAL_IP_CONNECTIONS = "false";
        };
        volumes = [
          "/run/postgresql:/run/postgresql:ro"
          "/run/redis-infisical:/run/redis-infisical:ro"
        ];
        extraOptions = [
          "--network=host"
          "--cap-drop=all"
          "--security-opt=no-new-privileges"
          "--read-only"
          "--tmpfs=/tmp"
          "--pids-limit=512"
        ];
      };
    };

    systemd.services.podman-infisical = {
      after = [ "postgresql.target" "redis-infisical.service" ];
      requires = [ "postgresql.target" "redis-infisical.service" ];
    };

    networking.nftables.tables.secrets-server = {
      family = "inet";
      content = ''
        chain output {
          type filter hook output priority filter; policy accept;
          ct state established,related accept
          meta skuid ${toString uid} drop
          ${lib.concatMapStrings (to: "ip daddr ${to.address} ${to.protocol} dport ${toString to.port} accept\n") cfg.outbound.allow}
          ${lib.optionalString (cfg.outbound.deny != [ ]) "ip daddr { ${lib.concatStringsSep ", " cfg.outbound.deny} } reject"}
          oifname "lo" tcp dport ${toString port} meta skuid != { 0, ${toString config.users.users.${config.services.nginx.user}.uid} } reject with tcp reset
        }
      '';
    };
  };
}
