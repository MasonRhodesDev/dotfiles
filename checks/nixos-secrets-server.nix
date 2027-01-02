{ inputs, pkgs, part }:
let
  inherit (pkgs) lib;
  phone = "192.0.2.10";
  desktop = "192.0.2.20";
  reader = "192.0.2.30";
  stranger = "192.0.2.40";
  addresses = [ phone desktop reader stranger "192.0.2.50" ];
  domain = "secrets.example.com";
  owner = "alex";

  snakeOil = import (pkgs.path + "/nixos/tests/ssh-keys.nix") pkgs;
  ageKey = pkgs.writeText "fake-age-key" "AGE-SECRET-${""}KEY-1ADZH2NGWHL83DAJ9FJJ8HMX4XZE7ZXEGYSWTD0T9E8J9HCTVD3FSTMRSHY\n";
  ageRecipient = "age1pt4cx0fmlfv2wum0s4mvyqtf9gcsqnh7vw2qdj96juwjrps579rsswcy2a";

  fakeHardwareKey = pkgs.openssh.overrideAttrs (old: {
    pname = "openssh-sk-dummy";
    outputs = [ "out" ];
    buildPhase = ''
      mkdir -p regress/misc/sk-dummy
      make openbsd-compat/libopenbsd-compat.a
      make regress/misc/sk-dummy/sk-dummy.so
    '';
    installPhase = "install -D regress/misc/sk-dummy/sk-dummy.so $out/lib/sk-dummy.so";
    installTargets = [ ];
    postInstall = "";
    postFixup = "";
    doCheck = false;
    doInstallCheck = false;
  });

  receive = pkgs.writeShellScript "receive" ''
    read -r verb name <<< "$SSH_ORIGINAL_COMMAND"
    [[ $verb = receive && $name =~ ^secrets-[0-9TZ]+\.tar\.age$ ]] || exit 1
    set -C
    cat > "/var/lib/vault/$name"
  '';

  network = ips: {
    networking.useDHCP = false;
    networking.interfaces.eth1.ipv4.addresses = lib.mkForce (map (address: { inherit address; prefixLength = 24; }) ips);
    networking.interfaces.eth1.ipv6.addresses = lib.mkForce [ ];
    networking.hosts."192.0.2.1" = [ domain "server" ];
  };
  common = ''
    import json

    PHONE, DESKTOP, READER, STRANGER = "${phone}", "${desktop}", "${reader}", "${stranger}"
    WEB = "https://${domain}"
    FAKE = "fake-value-1"

    def curl(source, path, *, method="GET", body=None, token=None, raw=False, headers=()):
        command = f"curl -sS --path-as-is --max-time 20 --cacert /root/authority.crt --interface {source} -X {method} -w '\\n%{{http_code}}' '{WEB}{path}'"
        for header in headers:
            command += f" -H '{header}'"
        if token:
            command += f" -H 'Authorization: Bearer {token}'"
        if body is not None:
            command += f" -H 'Content-Type: application/json' -d '{json.dumps(body)}'"
        text, code = client.succeed(command).rsplit("\n", 1)
        return int(code), text if raw else (json.loads(text) if text.startswith("{") else text)

    def ok(result):
        assert result[0] == 200, result
        return result[1]

    def ssh(source, user, command="", *, key="good", options="", stdin="/dev/null"):
        return (
            f"SSH_ASKPASS=/root/pin SSH_ASKPASS_REQUIRE=force timeout 200 ssh -F none -i /root/{key} -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new "
            f"-o SecurityKeyProvider=${fakeHardwareKey}/lib/sk-dummy.so -o ConnectTimeout=5 -b {source} {options} {user}@192.0.2.1 {command} < {stdin} 2>&1"
        )

    def answers():
        server.wait_until_succeeds("curl -sf http://127.0.0.1:8080/api/status", timeout=900)

  '';
in
pkgs.testers.runNixOSTest {
  name = "secrets-server-${part}";
  node.pkgsReadOnly = false;
  node.specialArgs = {
    inherit inputs;
    identity = import ../private-stub/identity.nix;
    machine = { name = "server"; user = { name = owner; home = "/home/${owner}"; }; };
  };

  nodes.server = {
    imports = [ ../modules/nixos (network [ "192.0.2.1" ]) ] ++ lib.optional (part == "phone") {
      dotfiles.nixos.secretsServer.shell.passwordHashFile = toString (pkgs.runCommand "fake-password-hash" { nativeBuildInputs = [ pkgs.mkpasswd ]; } "mkpasswd -m yescrypt fake-login > $out");
      users.users.root.initialPassword = lib.mkForce null;
      dotfiles.nixos.secretsServer = {
        shell = {
          secondFactor = "password";
          keys = lib.mkForce [ "ssh-ed25519 AAAAstub stub" ];
          addresses = lib.mkForce [ ];
        };
        outbound = {
          deny = [ "192.0.2.0/24" ];
          allow = [{ address = "192.0.2.50"; port = 22; }];
        };
      };
    };
    specialisation = lib.mkIf (part == "shell") {
      next.configuration = {
        security.audit.rules = [ "-a always,exit -F arch=b64 -S settimeofday -k clock" ];
        systemd.services.auditd.environment.NEXT = "yes";
      };
      waits-for-cut.configuration.systemd.services.wait-for-cut = {
        wantedBy = [ "multi-user.target" ];
        path = [ pkgs.gnugrep ];
        serviceConfig = { Type = "oneshot"; RemainAfterExit = true; TimeoutStartSec = 300; };
        script = "until systemctl list-units --state=failed --no-legend --plain 'session-*.scope' | grep .; do sleep 1; done";
      };
      broken-web.configuration.systemd.services.nginx.preStart = lib.mkForce "exit 1";
      broken-wall.configuration.systemd.services.nftables.serviceConfig.ExecReload = lib.mkForce "${pkgs.coreutils}/bin/false";
    };
    virtualisation = { memorySize = 3072; cores = 4; diskSize = 8192; };
    boot.loader.grub.enable = false;
    services.openssh.authorizedKeysFiles = lib.mkForce [ "/run/test-keys/%u" ];
    dotfiles.nixos = {
      hostName = "server";
      stateVersion = "25.11";
      systemdBoot = false;
      secretsServer = {
        enable = true;
        interface = "eth1";
        inherit domain;
        admins = [ phone ];
        writers = [ desktop ];
        readers = [ reader ];
        shell = {
          keys = [ "sk-ssh-ed25519@openssh.com AAAAstub stub" ];
          addresses = [ desktop ];
          idleMinutes = 1;
          maxMinutes = 2;
        };
        update.flake = "git+https://example.com/you/dotfiles";
        backup = {
          recipients = [ ageRecipient ];
          target = "vault@192.0.2.50";
          hostKey = snakeOil.snakeOilEd25519PublicKey;
        };
      };
    };
  };

  nodes.client = {
    imports = [ (network addresses) ];
    environment.systemPackages = [ pkgs.curl pkgs.infisical pkgs.jq pkgs.openssh pkgs.netcat ];
    environment.etc."ssh/fake_host_key" = { source = snakeOil.snakeOilEd25519PrivateKey; mode = "0400"; };
    networking.firewall.allowedTCPPorts = [ 443 ];
    services.openssh = {
      enable = true;
      hostKeys = [ ];
      extraConfig = "HostKey /etc/ssh/fake_host_key";
      authorizedKeysFiles = lib.mkForce [ "/run/vault-keys" ];
    };
    users.users.vault = { isSystemUser = true; group = "vault"; home = "/var/lib/vault"; createHome = true; useDefaultShell = true; };
    users.groups.vault = { };
  };

  testScript = {
    web = "import re\n" + common + ''
    start_all()
    client.wait_for_unit("sshd.service")
    server.wait_for_unit("nginx.service")
    server.wait_for_unit("sshd.service")
    answers()

    authority = server.succeed("cat /var/lib/secrets-server-tls/authority.crt")
    client.succeed(f"cat > /root/authority.crt <<'EOF'\n{authority}EOF")

    with subtest("only named addresses reach the web port, and nothing else is open"):
        client.succeed(f"nc -z -w 3 -s {PHONE} 192.0.2.1 443")
        client.fail(f"nc -z -w 3 -s {STRANGER} 192.0.2.1 443")
        client.fail(f"nc -z -w 3 -s {STRANGER} 192.0.2.1 22")
        client.fail(f"nc -z -w 3 -s {READER} 192.0.2.1 22")
        for port in (5432, 6379, 8080):
            client.fail(f"nc -z -w 3 -s {PHONE} 192.0.2.1 {port}")

    with subtest("the first admin needs the token from the keyboard"):
        admin = {"email": "alex@example.com", "password": "fake-Password-123!", "organization": "lab"}
        assert curl(DESKTOP, "/api/v1/admin/bootstrap", method="POST", body=admin)[0] == 403
        refused = curl(PHONE, "/api/v1/admin/bootstrap", method="POST", body=admin | {"setupToken": "wrong-token"})
        assert refused[0] in (400, 401, 403), refused
        setup = server.succeed("secrets-server show-setup-token").strip()
        created = ok(curl(PHONE, "/api/v1/admin/bootstrap", method="POST", body=admin | {"setupToken": setup}))
        root = created["identity"]["credentials"]["token"]
        organization = created["organization"]["id"]

    def new_project(name):
        return ok(curl(PHONE, "/api/v1/projects", method="POST", token=root, body={"projectName": name}))["project"]["id"]

    def new_login(name, project, role):
        identity = ok(curl(PHONE, "/api/v1/identities", method="POST", token=root, body={"name": name, "organizationId": organization, "role": "no-access"}))["identity"]["id"]
        client_id = ok(curl(PHONE, f"/api/v1/auth/universal-auth/identities/{identity}", method="POST", token=root, body={"accessTokenTTL": 900, "accessTokenMaxTTL": 900}))["identityUniversalAuth"]["clientId"]
        client_secret = ok(curl(PHONE, f"/api/v1/auth/universal-auth/identities/{identity}/client-secrets", method="POST", token=root, body={}))["clientSecret"]
        ok(curl(PHONE, f"/api/v1/projects/{project}/memberships/identities/{identity}", method="POST", token=root, body={"role": role}))
        return client_id, client_secret

    project = new_project("everyday")
    closed = new_project("lab-admin")
    writer = new_login("desktop", project, "member")
    viewer = new_login("laptop", project, "viewer")

    def use_address(source):
        client.succeed(f"ip route replace 192.0.2.0/24 dev eth1 src {source}")

    def infisical(source, command, login):
        use_address(source)
        return (
            f"export SSL_CERT_FILE=/root/authority.crt INFISICAL_DISABLE_UPDATE_CHECK=true; "
            f"T=$(infisical login --method=universal-auth --client-id={login[0]} --client-secret={login[1]} --domain={WEB}/api --plain --silent) && "
            f"INFISICAL_TOKEN=$T infisical {command} --projectId={project} --env=dev --domain={WEB}/api"
        )

    with subtest("the real client writes from a writer and reads from a reader"):
        client.succeed(infisical(DESKTOP, f"secrets set FAKE={FAKE}", writer))
        assert client.succeed(infisical(DESKTOP, "secrets get FAKE --plain --silent", writer)).strip() == FAKE
        assert client.succeed(infisical(READER, "secrets get FAKE --plain --silent", viewer)).strip() == FAKE
        assert FAKE in client.succeed(infisical(READER, "export", viewer))

    with subtest("a reader changes nothing, not even with the login of a writer"):
        client.fail(infisical(READER, "secrets set FAKE=changed", viewer))
        client.fail(infisical(READER, "secrets set FAKE=changed", writer))
        assert client.succeed(infisical(DESKTOP, "secrets get FAKE --plain --silent", writer)).strip() == FAKE

    with subtest("a machine login sees no other project"):
        token = ok(curl(DESKTOP, "/api/v1/auth/universal-auth/login", method="POST", body={"clientId": writer[0], "clientSecret": writer[1]}))["accessToken"]
        other = curl(DESKTOP, f"/api/v4/secrets?projectId={closed}&environment=dev", token=token)
        assert other[0] == 403, other

    with subtest("a machine cannot claim the address of another one"):
        client_id, client_secret = new_login("phone-only", project, "viewer")
        trusted = json.dumps([{"ipAddress": PHONE, "type": "ipv4"}])
        server.succeed(
            f"runuser -u postgres -- psql -v ON_ERROR_STOP=1 infisical <<'EOF' | grep -qx 'UPDATE 1'\n"
            f"UPDATE identity_universal_auths SET \"clientSecretTrustedIps\" = '{trusted}' WHERE \"clientId\" = '{client_id}';\nEOF"
        )
        def log_in(source, *headers):
            return curl(source, "/api/v1/auth/universal-auth/login", method="POST", body={"clientId": client_id, "clientSecret": client_secret}, headers=headers)
        assert log_in(PHONE)[0] == 200
        assert log_in(READER)[0] in (400, 401, 403)
        for header in ("CF-Connecting-IP", "Cf-Pseudo-IPv4", "X-Client-IP", "X-Envoy-External-Address", "X-Forwarded-For", "X-Real-IP", "True-Client-IP", "Forwarded"):
            claimed = log_in(READER, f"{header}: {PHONE}")
            assert claimed[0] in (400, 401, 403), (header, claimed)

    with subtest("machines reach no page and no admin path, even with the token of an admin"):
        for path in (
            "/", "/login", "/api/status", "/api/v1/projects", "/api/v1/identities", "/api/v1/admin/config",
            "/api/v4/secrets/../../v1/projects", "/api/v4/secrets/%2e%2e/%2e%2e/v1/projects", "/api/v4/secrets/..%2f..%2fv1%2fprojects",
            "//api/v1/projects", "/api/v4/secrets;/api/v1/projects", "/API/v1/projects",
            "/api/v1/auth/universal-auth/login/../../../projects",
        ):
            for source in (DESKTOP, READER):
                code, text = curl(source, path, token=root, raw=True)
                assert code in (400, 403) and "nginx" in text, (source, path, code, text)
        assert curl(PHONE, "/api/v1/projects", token=root)[0] == 200
        assert curl(PHONE, "/", raw=True)[0] == 200

    with subtest("the log names who read what and never holds a value"):
        reads = server.succeed("secrets-server logs reads")
        assert re.search(rf"reader {re.escape(READER)} GET /api/v4/secrets\S*{project}\S* 200", reads), reads
        assert f"writer {DESKTOP}" in reads
        everything = server.succeed("journalctl --no-pager")
        for value in (FAKE, writer[1], viewer[1], root, setup):
            assert value not in everything, "a secret is in the journal"

    with subtest("Infisical opens no connection of its own"):
        code = "const s=require('net').connect(443,process.argv[1]);s.on('connect',()=>process.exit(0));s.on('error',()=>process.exit(1));setTimeout(()=>process.exit(1),4000)"
        client.succeed("systemd-run nc -lk 443")
        client.wait_until_succeeds("nc -z 192.0.2.10 443")
        server.succeed("${pkgs.netcat}/bin/nc -z -w 3 192.0.2.10 443")
        server.fail(f"podman exec infisical node -e \"{code}\" 192.0.2.10")

    with subtest("a backup goes out locked, and the sender cannot replace an old one"):
        server.fail("systemctl start secrets-server-backup.service")
        sender = server.succeed("cat /var/lib/secrets-server-backup/send.key.pub").strip()
        client.succeed(f"echo 'restrict,command=\"${receive}\" {sender}' > /run/vault-keys; chmod 644 /run/vault-keys")
        server.succeed("secrets-server backup")
        name = server.succeed("cat /var/lib/secrets-server-backup/last-good").strip()
        client.succeed(f"head -c 21 /var/lib/vault/{name} | grep -q age-encryption.org")
        client.fail(f"grep -q PGDMP /var/lib/vault/{name}")
        refused = server.fail(f"ssh -F none -i /var/lib/secrets-server-backup/send.key -o BatchMode=yes -o StrictHostKeyChecking=no vault@192.0.2.50 'receive {name}' < /dev/null 2>&1")
        assert "cannot overwrite existing file" in refused, refused

    with subtest("a restore on a machine with another key needs the key from paper"):
        key = server.succeed("secrets-server show-key").strip()
        server.succeed(
            "systemctl stop podman-infisical",
            "rm /var/lib/secrets-server/infisical.env",
            "systemctl restart secrets-server-keys",
            "runuser -u postgres -- dropdb infisical",
            "runuser -u postgres -- createdb -O infisical infisical",
            "systemctl start podman-infisical",
        )
        answers()
        assert server.succeed("secrets-server show-key").strip() != key
        client.fail(infisical(READER, "secrets get FAKE --plain --silent", viewer))
        client.copy_from_machine(f"/var/lib/vault/{name}", "stored")
        server.copy_from_host(str(client.out_dir / "stored" / name), "/root/backup.age")
        server.succeed(f"echo {key} | secrets-server import-key", "secrets-server restore /root/backup.age ${ageKey}")
        assert client.succeed(infisical(READER, "secrets get FAKE --plain --silent", viewer)).strip() == FAKE

    with subtest("after a power cut it serves again by itself"):
        server.crash()
        server.start()
        server.wait_for_unit("nginx.service")
        answers()
        assert client.succeed(infisical(READER, "secrets get FAKE --plain --silent", viewer)).strip() == FAKE

    '';
    shell = common + ''
    start_all()
    client.wait_for_unit("sshd.service")
    server.wait_for_unit("nginx.service")
    server.wait_for_unit("sshd.service")
    answers()

    authority = server.succeed("cat /var/lib/secrets-server-tls/authority.crt")
    client.succeed(f"cat > /root/authority.crt <<'EOF'\n{authority}EOF")

    client.succeed(
        "printf '#!/bin/sh\\necho 1234\\n' > /root/pin; chmod +x /root/pin",
        "ssh-keygen -q -t ed25519-sk -O verify-required -w ${fakeHardwareKey}/lib/sk-dummy.so -N ''' -f /root/good",
        "ssh-keygen -q -t ed25519-sk -w ${fakeHardwareKey}/lib/sk-dummy.so -N ''' -f /root/touch-only",
        "ssh-keygen -q -t ed25519 -N ''' -f /root/plain",
    )
    server.succeed("mkdir -m 755 /run/test-keys")
    for user in ("${owner}", "root"):
        options = server.succeed(f"cat /etc/ssh/authorized_keys.d/{user}").split("sk-ssh-ed25519")[0]
        for key in ("good", "touch-only", "plain"):
            public = client.succeed(f"cat /root/{key}.pub").strip()
            server.succeed(f"echo '{options}{public}' >> /run/test-keys/{user}")

    with subtest("only a hardware key with PIN and touch opens the shell, and only from the named devices"):
        for source in (PHONE, DESKTOP):
            client.succeed("echo 'id -un' > /root/in")
            assert "${owner}" in client.succeed(ssh(source, "${owner}", stdin="/root/in"))
        for key in ("touch-only", "plain"):
            for user in ("${owner}", "root"):
                refused = client.fail(ssh(PHONE, user, "status", key=key))
                assert "Permission denied" in refused, refused

    with subtest("the shell has no root and cannot reach the secrets"):
        commands = [
            "test ! -e /run/wrappers/bin/sudo && echo no-sudo",
            "curl -s --max-time 5 http://127.0.0.1:8080/api/status || echo no-port",
            "psql -h /run/postgresql -U infisical infisical -c 'select 1' 2>/dev/null || echo no-database",
            "cat /var/lib/secrets-server/infisical.env 2>/dev/null || echo no-key",
            "ls /var/lib/secrets-server-backup 2>/dev/null || echo no-backup",
            "journalctl -t secrets_access 2>/dev/null | grep -q api || echo no-log",
            "secrets-server status 2>/dev/null || echo no-action",
            "nix-store --add /etc/hostname 2>/dev/null || echo no-nix",
            "loginctl enable-linger 2>/dev/null || echo no-linger",
        ]
        client.succeed("cat > /root/in <<'EOF'\n" + "\n".join(commands) + "\nEOF")
        out = client.succeed(ssh(DESKTOP, "${owner}", stdin="/root/in"))
        for want in ("no-sudo", "no-port", "no-database", "no-key", "no-backup", "no-log", "no-action", "no-nix", "no-linger"):
            assert want in out, (want, out)

    with subtest("a key that somebody adds from inside the shell is ignored"):
        public = client.succeed("cat /root/plain.pub").strip()
        client.succeed(f"echo 'mkdir -p .ssh && echo \"{public}\" > .ssh/authorized_keys' > /root/in")
        client.succeed(ssh(DESKTOP, "${owner}", stdin="/root/in"))
        server.succeed("sed -i '/ssh-ed25519 AAAA/d' /run/test-keys/${owner}", "test -s /home/${owner}/.ssh/authorized_keys")
        client.fail(ssh(DESKTOP, "${owner}", key="plain"))

    with subtest("no forwarding"):
        assert "HTTP" not in client.execute(ssh(DESKTOP, "${owner}", options="-W 127.0.0.1:8080"))[1]
        client.fail(ssh(DESKTOP, "${owner}", "-N", options="-o ExitOnForwardFailure=yes -R 9999:127.0.0.1:22"))

    with subtest("a connection ends with its session, so the next one needs a new touch"):
        client.succeed("echo 'id -un' > /root/in")
        for user, command in (("${owner}", ""), ("root", "status")):
            shared = "-o ControlMaster=auto -o ControlPersist=1h -o ControlPath=/root/shared"
            client.succeed(ssh(DESKTOP, user, command, options=shared, stdin="/root/in"))
            again = client.execute(f"ssh -F none -o ControlMaster=no -o BatchMode=yes -o ControlPath=/root/shared {user}@192.0.2.1 {command} < /root/in")
            assert again[0] != 0, again
            client.wait_until_fails(f"ssh -F none -O check -o ControlPath=/root/shared {user}@192.0.2.1")

    with subtest("nothing started in the shell outlives it"):
        client.succeed("echo 'setsid nohup sleep 98765 > /dev/null 2>&1 &' > /root/in")
        client.succeed(ssh(DESKTOP, "${owner}", stdin="/root/in"))
        server.wait_until_fails("pgrep -f '[s]leep 98765'", timeout=20)

    with subtest("root over SSH does the listed actions and nothing else"):
        assert "podman-infisical: active" in client.succeed(ssh(DESKTOP, "root", "status"))
        for command in ("restore", "show-key", "show-setup-token", "lock-disk"):
            assert "only at the keyboard" in client.fail(ssh(PHONE, "root", command))
        for command in ("", "id", "'status; id'", "'status $(id)'", "'logs reads; id'", "bash"):
            out = client.fail(ssh(PHONE, "root", command))
            assert "uid=" not in out and "Actions over SSH" in out, (command, out)
        commit = "0" * 40
        for command in (f"update {commit}", "rollback"):
            assert "only from an admin device" in client.fail(ssh(DESKTOP, "root", command))
        assert "full commit" in client.fail(ssh(PHONE, "root", "update main"))

    with subtest("the box keeps a log of logins and commands"):
        logins = server.succeed("secrets-server logs logins")
        assert f"asked from {DESKTOP}: status" in logins, logins
        assert f"Accepted publickey for ${owner} from {DESKTOP}" in logins, logins
        commands = server.succeed("secrets-server logs commands")
        assert "sleep" in commands and "98765" in commands, commands
        assert "enabled 2" in server.succeed("auditctl -s")

    with subtest("an update that changes the audit system still succeeds, and so does the way back"):
        first = server.succeed("readlink -f /run/current-system").strip()
        following = server.succeed(f"readlink -f {first}/specialisation/next").strip()
        server.wait_until_succeeds("test -z \"$(systemctl list-units --no-legend --state=active,activating,deactivating 'user@*.service')\"", timeout=120)
        for system in (following, first):
            server.succeed(f"{system}/bin/switch-to-configuration test >&2")
            assert server.succeed("readlink -f /run/current-system").strip() == system
            server.succeed("systemctl is-active auditd audit-rules-nixos", "auditctl -s | grep -qx 'enabled 2'", "auditctl -l | grep -q execve")
        answers()
        reload = server.succeed("systemctl show -p ExecStart --value audit-rules-nixos").split("argv[]=")[1].split(" ;")[0]
        server.fail(reload)
        assert "immutable" in server.succeed("journalctl -b --no-pager -t auditctl")

    GIT = "${pkgs.git}/bin/git -C /root/flake -c user.name=test -c user.email=test@example.com"

    def commit_of(name):
        system = server.succeed(f"readlink -f {first}/specialisation/{name}").strip()
        server.succeed(f"cat > /root/flake/flake.nix <<'EOF'\n{{ outputs = _: {{ nixosConfigurations.server.config.system.build.toplevel = builtins.appendContext \"{system}\" {{ \"{system}\" = {{ path = true; }}; }}; }}; }}\nEOF")
        server.succeed(f"{GIT} add flake.nix", f"{GIT} commit -qm {name}")
        return system, server.succeed(f"{GIT} rev-parse HEAD").strip()

    def running():
        return server.succeed("readlink -f /run/current-system").strip()

    server.succeed(
        "${pkgs.git}/bin/git config --system url.file:///root/flake.insteadOf https://example.com/you/dotfiles",
        "${pkgs.git}/bin/git init -q /root/flake",
        f"nix-env --profile /nix/var/nix/profiles/system --set {first}",
    )
    server.execute("systemctl start secrets-server-backup.service")
    sender = server.succeed("cat /var/lib/secrets-server-backup/send.key.pub").strip()
    client.succeed(f"echo 'restrict,command=\"${receive}\" {sender}' > /run/vault-keys; chmod 644 /run/vault-keys")

    with subtest("an idle shell ends, a busy one ends at the limit, and an update that runs meanwhile stays"):
        client.succeed("rm -f /root/idle /root/busy")
        idle = ssh(DESKTOP, "${owner}", stdin="/dev/stdin")
        begin = int(client.succeed("date +%s"))
        for name, feed in (("idle", "sleep 170"), ("busy", "for i in $(seq 34); do echo date; sleep 5; done")):
            client.succeed(f"cat > /root/{name}.sh <<'EOF'\n({feed}) | ({idle}; date +%s > /root/{name})\nEOF")
            client.succeed(f"systemd-run --setenv=PATH=$PATH sh /root/{name}.sh")
        system, commit = commit_of("waits-for-cut")
        out = server.succeed(f"secrets-server update {commit} 2>&1")
        ended = {}
        for name in ("idle", "busy"):
            client.wait_until_succeeds(f"test -s /root/{name}", timeout=200)
            ended[name] = int(client.succeed(f"cat /root/{name}")) - begin
        print(f"ended after {ended}")
        assert 55 <= ended["idle"] <= 100 < ended["busy"] <= 150, ended
        assert "warning: the following units failed: session-" in out and f"Running {commit}." in out, out
        assert running() == system

    with subtest("rollback goes back to the system before"):
        client.succeed(ssh(PHONE, "root", "rollback"))
        assert running() == first

    with subtest("an update that breaks a needed service is undone"):
        for broken, unit in (("broken-web", "nginx"), ("broken-wall", "nftables")):
            system, commit = commit_of(broken)
            out = client.fail(ssh(PHONE, "root", f"update {commit}"))
            assert f"{unit} failed." in out and "the old one is back" in out, out
            assert running() == first
            server.succeed("systemctl is-active nginx nftables")
    '';
    phone = common + ''
    start_all()
    client.wait_for_unit("sshd.service")
    server.wait_for_unit("sshd.service")
    answers()

    client.succeed("ssh-keygen -q -t ed25519 -N ''' -f /root/good")
    public = client.succeed("cat /root/good.pub").strip()
    server.succeed("mkdir -m 755 /run/test-keys")
    for user in ("${owner}", "root"):
        options = server.succeed(f"cat /etc/ssh/authorized_keys.d/{user}").split("ssh-ed25519")[0]
        server.succeed(f"echo '{options}{public}' >> /run/test-keys/{user}")

    def password(text):
        client.succeed(f"printf '#!/bin/sh\\necho {text}\\n' > /root/pin; chmod +x /root/pin")

    client.succeed("echo 'id -un' > /root/in")

    with subtest("the key and the password together open the shell, from the phone only"):
        password("fake-login")
        assert "${owner}" in client.succeed(ssh(PHONE, "${owner}", stdin="/root/in"))
        client.fail(ssh(DESKTOP, "${owner}", stdin="/root/in"))

    with subtest("neither the key nor the password is enough alone"):
        for user in ("${owner}", "root"):
            assert "Permission denied" in client.fail(ssh(PHONE, user, "status", options="-o PasswordAuthentication=no"))
            assert "Permission denied" in client.fail(ssh(PHONE, user, "status", options="-o PubkeyAuthentication=no"))
        password("wrong")
        for user in ("${owner}", "root"):
            assert "Permission denied" in client.fail(ssh(PHONE, user, "status"))

    with subtest("root over SSH still runs only the listed actions"):
        password("fake-login")
        assert "podman-infisical: active" in client.succeed(ssh(PHONE, "root", "status"))
        assert "Actions over SSH" in client.fail(ssh(PHONE, "root", "id"))
        assert server.succeed("secrets-server show-key").strip() in client.succeed(ssh(PHONE, "root", "show-key"))

    with subtest("the server opens no connection into the network it is plugged into"):
        server.succeed("${pkgs.netcat}/bin/nc -z -w 3 192.0.2.50 22")
        server.fail("${pkgs.netcat}/bin/nc -z -w 3 192.0.2.10 22")
        server.succeed("nft flush chain inet secrets-server output", "${pkgs.netcat}/bin/nc -z -w 3 192.0.2.10 22")
    '';
  }.${part};
}
