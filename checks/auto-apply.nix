{ inputs, lib, pkgs }:
let
  uid = 1000;
  runners = [ "a" "b" "c" ];

  runSh = pkgs.writeScript "run.sh" ''
    #!/bin/bash
    trap 'exit 0' TERM INT
    echo "Listening for Jobs"
    until [ -e /tmp/job ]; do sleep 0.2; done
    mkdir -p _diag
    touch _diag/Worker_1.log
    /home/runner/bin/Runner.Worker &
    wait
  '';
  worker = pkgs.writeScript "Runner.Worker" ''
    #!/bin/bash
    until [ -e /tmp/finish ]; do sleep 0.2; done
  '';
  configSh = pkgs.writeScript "config.sh" ''
    #!/bin/bash
    for file in .runner .credentials .credentials_rsaparams; do echo x > "$file"; done
  '';
  runnerBase = pkgs.dockerTools.buildLayeredImage {
    name = "runner-base";
    tag = "latest";
    contents = [ pkgs.bashInteractive pkgs.coreutils pkgs.gnused pkgs.util-linux ];
    fakeRootCommands = ''
      mkdir -p etc home/runner/bin tmp state
      echo 'root:x:0:0::/root:/bin/bash' > etc/passwd
      echo 'runner:x:1000:1000::/home/runner:/bin/bash' >> etc/passwd
      echo 'root:x:0:' > etc/group
      echo 'runner:x:1000:' >> etc/group
      cp ${runSh} home/runner/run.sh
      cp ${worker} home/runner/bin/Runner.Worker
      cp ${configSh} home/runner/config.sh
      chown -R 1000:1000 home/runner
      chmod 1777 tmp
    '';
  };
  dockerfile = version: pkgs.writeText "Dockerfile" ''
    FROM runner-base:latest
    RUN sleep 5; echo ${version} > /version
  '';

  silentDockerfile = pkgs.writeText "Dockerfile" ''
    FROM runner-base:latest
    RUN echo three > /version; sed -i '/Listening for Jobs/d' /home/runner/run.sh
  '';

  flake = pkgs.writeText "flake.nix" ''
    {
      inputs.private = { url = "path:./stub"; flake = false; };
      outputs = { private, ... }: {
        nixosConfigurations.box.config.system.build.toplevel = derivation {
          name = "system";
          system = "${pkgs.stdenv.hostPlatform.system}";
          builder = "/bin/sh";
          PATH = builtins.appendContext "${pkgs.coreutils}/bin" { "${pkgs.coreutils}" = { path = true; }; };
          args = [ "-c" ("echo built-in $(cat /proc/self/cgroup) >&2; ln -s " + import (private + "/system.nix") + " $out; exit $?") ];
        };
      };
    }
  '';
in
pkgs.testers.runNixOSTest {
  name = "auto-apply";
  node.specialArgs = {
    inherit inputs;
    identity = import ../private-stub/identity.nix;
    machine = { name = "box"; user = { name = "alex"; home = "/home/alex"; }; private = { }; };
  };
  node.pkgsReadOnly = false;

  nodes.machine = { config, ... }: {
    imports = [ ../modules/nixos ];
    virtualisation = { memorySize = 3072; cores = 2; diskSize = 6144; };
    services.openssh.enable = lib.mkForce true;
    environment.systemPackages = [ pkgs.git ];
    environment.etc."generation".text = lib.mkDefault "first";
    nix.settings.substituters = lib.mkForce [ ];
    system.extraDependencies = [ pkgs.coreutils ];

    dotfiles.nixos = {
      hostName = "box";
      stateVersion = "25.11";
      systemdBoot = false;
      networkManager = false;
      enableNixLd = false;
      autoApply = {
        enable = true;
        flake = "git+file:///srv/public";
        private = "git+file:///srv/private";
        interval = "1d";
        settleSec = 2;
        memoryMiB = 1024;
      };
      ciUser = {
        enable = true;
        githubRunners = {
          dockerfile = lib.mkDefault (dockerfile "one");
          memoryMiB = 1024;
          registerTimeoutSec = 60;
          cpus = 1;
          runners = lib.genAttrs runners (_: { url = "https://example.invalid"; });
        };
      };
    };
    systemd.timers.auto-apply.wantedBy = lib.mkForce [ ];
    users.users.ci.uid = uid;

    specialisation = {
      next.configuration = {
        environment.etc."generation".text = "next";
        dotfiles.nixos.ciUser.githubRunners.dockerfile = dockerfile "two";
      };
      next-docker.configuration = {
        environment.etc."generation".text = "next-docker";
        dotfiles.nixos.ciUser.githubRunners.dockerfile = dockerfile "two";
        virtualisation.docker.rootless.daemon.settings.shutdown-timeout = 20;
      };
      silent-runner.configuration = {
        environment.etc."generation".text = "silent-runner";
        dotfiles.nixos.ciUser.githubRunners.dockerfile = silentDockerfile;
      };
      failing-unit.configuration = {
        environment.etc."generation".text = "failing-unit";
        systemd.services.broken = {
          wantedBy = [ "multi-user.target" ];
          serviceConfig = { Type = "exec"; ExecStart = "${pkgs.coreutils}/bin/false"; };
        };
      };
      failing-check.configuration = {
        environment.etc."generation".text = "failing-check";
        dotfiles.nixos.autoApply.healthCheck = "false";
      };
    };
  };

  testScript = ''
    import re

    runners = ${builtins.toJSON runners}

    def ci(command):
        return f"runuser -u ci -- env XDG_RUNTIME_DIR=/run/user/${toString uid} DOCKER_HOST=unix:///run/user/${toString uid}/docker.sock {command}"

    def pid(runner):
        return machine.succeed(ci(f"systemctl --user show --property MainPID --value github-runner-{runner}")).strip()

    def listening(runner):
        machine.wait_until_succeeds(ci(f"docker logs github-runner-{runner}") + " 2>&1 | grep 'Listening for Jobs'", timeout=300)

    def version(runner):
        return machine.succeed(ci(f"docker exec github-runner-{runner} cat /version")).strip()

    def user_log():
        return machine.succeed("journalctl --output cat _UID=${toString uid}")

    def publish(target):
        machine.succeed(f"echo '\"{target}\"' > /srv/private/system.nix")
        machine.succeed("git -C /srv/private add . && git -C /srv/private commit -qm change")

    def revision(repository):
        return machine.succeed(f"git -C /srv/{repository} rev-parse HEAD").strip()

    def last_record():
        return machine.succeed("tail -n 1 /var/lib/auto-apply/history").strip().split("\t")[1:]

    machine.wait_for_unit("multi-user.target")
    first = machine.succeed("readlink -f /run/current-system").strip()
    systems = {name: machine.succeed(f"readlink -f {first}/specialisation/{name}").strip() for name in ["next", "next-docker", "silent-runner", "failing-unit", "failing-check"]}
    machine.succeed(f"nix-env --profile /nix/var/nix/profiles/system --set {first}")

    machine.succeed(
        "git config --global user.name fixture",
        "git config --global user.email fixture@example.invalid",
        "git config --global init.defaultBranch main",
        "git init -q /srv/public && git init -q /srv/private",
        "mkdir /srv/public/stub && touch /srv/public/stub/keep",
        "cp ${flake} /srv/public/flake.nix",
        "git -C /srv/public add . && git -C /srv/public commit -qm base",
    )

    with subtest("Runners that start together build the image once"):
        machine.wait_until_succeeds(ci("docker info"), timeout=300)
        machine.succeed(ci("systemctl --user stop github-runners-rollout " + " ".join(f"github-runner-{r}" for r in runners)))
        machine.succeed(ci("docker load --input ${runnerBase}"))
        for runner in runners:
            machine.succeed(f"echo token | install -o ci -g ci -m 600 /dev/stdin /run/github-runner-registration/{runner}")
        machine.succeed(ci("systemctl --user reset-failed"))
        machine.succeed(ci("systemctl --user restart --no-block github-runners-rollout " + " ".join(f"github-runner-{r}" for r in runners)))
        for runner in runners:
            listening(runner)
            assert version(runner) == "one"
        assert user_log().count("Successfully tagged") == 1, user_log()

    with subtest("A new pair is applied, and the runners are not restarted by the switch"):
        before = {runner: pid(runner) for runner in runners}
        machine.succeed(ci("docker exec github-runner-b touch /tmp/job"))
        machine.wait_until_succeeds(ci("docker top github-runner-b") + " | grep Runner.Worker")
        publish(systems["next"])
        machine.succeed("systemctl start auto-apply")
        assert machine.succeed("cat /etc/generation") == "next"
        assert machine.succeed("readlink -f /nix/var/nix/profiles/system").strip() == systems["next"]
        assert last_record() == ["applied", revision("public"), revision("private"), systems["next"]], last_record()
        journal = machine.succeed("journalctl --output cat --unit auto-apply")
        assert f"applied public={revision('public')} private={revision('private')}" in journal, journal
        assert re.search(r"built-in 0::/system.slice/auto-apply.service", journal), journal

    with subtest("Runners restart one at a time, and one with a job is left alone until it ends"):
        machine.wait_until_succeeds("journalctl --output cat _UID=${toString uid} | grep 'github-runner-b.service is running a job'", timeout=400)
        listening("a")
        assert version("a") == "two"
        machine.sleep(10)
        assert pid("b") == before["b"] and pid("c") == before["c"], "b or c restarted while b ran a job"
        machine.succeed(ci("docker exec github-runner-b touch /tmp/finish"))
        machine.wait_until_succeeds("journalctl --output cat _UID=${toString uid} | grep 'github-runner-c.service is registered'", timeout=400)
        assert [version(runner) for runner in runners] == ["two"] * 3
        steps = re.findall(r"^(restarting|github-runner-\w\.service is registered)(?: and listening)?(?: (github-runner-\w)\.service)?$", user_log(), re.M)
        order = [step if step != "restarting" else f"restart {unit}" for step, unit in steps][-6:]
        assert order == [line for r in runners for line in (f"restart github-runner-{r}", f"github-runner-{r}.service is registered")], order
        assert user_log().count("Successfully tagged") == 2, user_log()

    with subtest("The image no runner uses is removed"):
        machine.wait_until_succeeds(f"test $({ci('docker image ls --quiet dotfiles-github-runner')} | wc -l) = 1", timeout=120)

    with subtest("A runner that does not register stops the rollout, and the next configuration repairs it"):
        before = {runner: pid(runner) for runner in runners}
        publish(systems["silent-runner"])
        machine.succeed("systemctl start auto-apply")
        machine.wait_until_succeeds("journalctl --output cat _UID=${toString uid} | grep 'github-runner-a.service did not register'", timeout=300)
        assert [version(runner) for runner in runners] == ["three", "two", "two"]
        publish(systems["next"])
        machine.succeed("systemctl start auto-apply")
        machine.wait_until_succeeds(f"test $({ci('docker image ls --quiet dotfiles-github-runner')} | wc -l) = 1", timeout=300)
        assert [version(runner) for runner in runners] == ["two"] * 3
        assert pid("b") == before["b"] and pid("c") == before["c"], "a runner that was already current restarted"

    with subtest("A changed Docker daemon restarts once every runner is idle"):
        daemon = "systemctl --user show --property MainPID --value docker"
        before_daemon = machine.succeed(ci(daemon))
        before = {runner: pid(runner) for runner in runners}
        machine.succeed(ci("docker exec github-runner-b touch /tmp/job"))
        machine.wait_until_succeeds(ci("docker top github-runner-b") + " | grep Runner.Worker")
        publish(systems["next-docker"])
        machine.succeed("systemctl start auto-apply")
        machine.wait_until_succeeds("test $(journalctl --output cat _UID=${toString uid} | grep -c 'github-runner-b.service is running a job') = 2", timeout=240)
        machine.sleep(5)
        assert machine.succeed(ci(daemon)) == before_daemon and pid("b") == before["b"], "the daemon or b restarted while b ran a job"
        machine.succeed(ci("docker exec github-runner-b touch /tmp/finish"))
        for runner in runners:
            listening(runner)
            assert pid(runner) != before[runner]
        assert machine.succeed(ci(daemon)) != before_daemon
        publish(systems["next"])
        machine.succeed("systemctl start auto-apply")
        machine.wait_until_succeeds(ci("systemctl --user is-active github-runners-rollout"))

    with subtest("The same pair is not applied twice"):
        lines = machine.succeed("wc -l < /var/lib/auto-apply/history")
        machine.succeed("systemctl start auto-apply")
        assert machine.succeed("wc -l < /var/lib/auto-apply/history") == lines

    for name in ["failing-unit", "failing-check"]:
        with subtest(f"A system with a {name} is rolled back and not tried again"):
            publish(systems[name])
            machine.fail("systemctl start auto-apply")
            assert machine.succeed("cat /etc/generation") == "next"
            assert machine.succeed("readlink -f /run/current-system").strip() == systems["next"]
            assert machine.succeed("readlink -f /nix/var/nix/profiles/system").strip() == systems["next"]
            assert last_record() == ["rolled-back", revision("public"), revision("private"), systems[name]], last_record()
            machine.succeed("systemctl start auto-apply")
            assert last_record()[0] == "rolled-back"

    with subtest("A build that fails switches nothing"):
        publish("/nonexistent; exit 1;")
        machine.fail("systemctl start auto-apply")
        assert last_record()[0] == "build-failed"
        assert machine.succeed("cat /etc/generation") == "next"

    with subtest("A run that was cut off while switching is rolled back"):
        machine.succeed(f"printf 'now\\tswitching\\tx\\ty\\t{systems['failing-check']}\\n' >> /var/lib/auto-apply/history")
        machine.succeed(f"{systems['failing-check']}/bin/switch-to-configuration test")
        publish(systems["next"])
        machine.succeed("systemctl start auto-apply")
        assert machine.succeed("cat /etc/generation") == "next"
        assert last_record()[0] == "applied"
        assert "rolled-back\tx\ty" in machine.succeed("cat /var/lib/auto-apply/history")

    with subtest("The timer keeps polling after a run that failed"):
        machine.succeed(
            "mkdir -p /run/systemd/system/auto-apply.timer.d",
            "printf '[Timer]\\nOnActiveSec=\\nOnUnitInactiveSec=\\nOnActiveSec=1\\nOnUnitInactiveSec=3\\nAccuracySec=1\\n' > /run/systemd/system/auto-apply.timer.d/fast.conf",
            "systemctl daemon-reload",
        )
        publish("/nonexistent; exit 1; false")
        machine.succeed("systemctl start auto-apply.timer")
        machine.wait_until_succeeds("tail -n 1 /var/lib/auto-apply/history | grep build-failed", timeout=300)
        publish(systems["next-docker"])
        machine.wait_until_succeeds(f"tail -n 1 /var/lib/auto-apply/history | grep 'applied.*{revision('private')}'", timeout=300)
        assert machine.succeed("cat /etc/generation") == "next-docker"
  '';
}
