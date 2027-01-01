{ config, lib, pkgs, ... }:
let
  cfg = config.dotfiles.nixos.secretsServer;
  tls = "/var/lib/secrets-server-tls";
  machines = cfg.writers ++ cfg.readers;
  isV6 = lib.hasInfix ":";
  accept = port: from: lib.concatMapStrings
    (family: lib.optionalString (family.addresses != [ ]) ''
      iifname "${cfg.interface}" ${family.name} saddr { ${lib.concatStringsSep ", " family.addresses} } tcp dport ${toString port} accept
    '') [
    { name = "ip"; addresses = lib.filter (a: !isV6 a) from; }
    { name = "ip6"; addresses = lib.filter isV6 from; }
  ];
  role = name: lib.concatMapStrings (address: "${address} ${name};\n");
  secret = "[A-Za-z0-9_-]+";
  query = "(\\?[A-Za-z0-9_.~%=&+/:,-]*)?";
in
{
  config = lib.mkIf cfg.enable {
    networking.firewall = {
      enable = true;
      allowPing = false;
      extraInputRules = accept 443 (cfg.admins ++ machines) + accept 22 (cfg.admins ++ cfg.shell.addresses);
    };

    systemd.services.secrets-server-certificate = {
      description = "Make the certificate of the secrets server once";
      before = [ "nginx.service" ];
      requiredBy = [ "nginx.service" ];
      path = [ pkgs.openssl ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        StateDirectory = "secrets-server-tls";
        StateDirectoryMode = "0750";
        Group = config.services.nginx.group;
        UMask = "0027";
      };
      script = ''
        cd ${tls}
        [ -s server.crt ] && exit 0
        new=$(mktemp -d)
        trap 'rm -rf "$new"' EXIT
        openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc -days 3650 \
          -subj ${lib.escapeShellArg "/CN=${cfg.domain} authority"} \
          -addext basicConstraints=critical,CA:TRUE,pathlen:0 -addext keyUsage=critical,keyCertSign \
          -addext ${lib.escapeShellArg "nameConstraints=critical,permitted;DNS:${cfg.domain}"} \
          -keyout "$new/authority.key" -out "$new/authority.crt"
        openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc -days 3650 \
          -CA "$new/authority.crt" -CAkey "$new/authority.key" \
          -subj ${lib.escapeShellArg "/CN=${cfg.domain}"} \
          -addext basicConstraints=critical,CA:FALSE -addext extendedKeyUsage=serverAuth \
          -addext ${lib.escapeShellArg "subjectAltName=DNS:${cfg.domain}"} \
          -keyout server.key -out "$new/server.crt"
        chmod 640 server.key
        cp "$new/authority.crt" authority.crt
        cp "$new/server.crt" server.crt
      '';
    };

    services.nginx = {
      enable = true;
      recommendedTlsSettings = true;
      serverTokens = false;
      commonHttpConfig = ''
        geo $secrets_role {
          default none;
          ${role "admin" cfg.admins}
          ${role "writer" cfg.writers}
          ${role "reader" cfg.readers}
        }
        map "$secrets_role $request_method $request_uri" $secrets_allowed {
          default 0;
          "~^admin " 1;
          "~^(writer|reader) POST /api/v1/auth/universal-auth/login/?$" 1;
          "~^(writer|reader) GET /api/v3/secrets/raw(/${secret})?${query}$" 1;
          "~^(writer|reader) GET /api/v4/secrets(/${secret})?${query}$" 1;
          "~^writer (POST|PATCH|DELETE) /api/v3/secrets/raw/${secret}$" 1;
          "~^writer (POST|PATCH|DELETE) /api/v4/secrets/${secret}$" 1;
        }
        map $secrets_role $secrets_path {
          default $request_uri;
          admin $uri;
        }
        map $secrets_role $secrets_login_from {
          default $binary_remote_addr;
          admin "";
        }
        limit_req_zone $secrets_login_from zone=secrets_login:1m rate=5r/s;
        log_format secrets '$secrets_role $remote_addr $request_method $secrets_path $status';
      '';
      virtualHosts.${cfg.domain} = {
        default = true;
        onlySSL = true;
        sslCertificate = "${tls}/server.crt";
        sslCertificateKey = "${tls}/server.key";
        extraConfig = ''
          access_log syslog:server=unix:/dev/log,tag=secrets_access,nohostname secrets;
          client_max_body_size 2m;
          limit_req zone=secrets_login burst=100 nodelay;
          if ($secrets_allowed = 0) { return 403; }
        '';
        locations."/" = {
          proxyPass = "http://127.0.0.1:8080";
          extraConfig = ''
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Forwarded-Proto https;
          '';
        };
      };
    };
  };
}
