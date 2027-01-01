{ inputs, lib, pkgs }:
let
  ownerUid = 1000;
  ciUid = 1001;

  base = {
    imports = [ ../modules/nixos ];
    virtualisation = {
      memorySize = 1536;
      cores = 2;
      emptyDiskImages = [{ size = 512; driveConfig.driveExtraOpts."throttling.iops-total" = "150"; }];
    };
    environment.systemPackages = [ pkgs.fio ];
    nix.settings.substituters = lib.mkForce [ ];
    dotfiles.nixos = {
      hostName = "box";
      stateVersion = "25.11";
      systemdBoot = false;
      networkManager = false;
      enableNixLd = false;
      ciUser = { enable = true; rootlessDocker = false; };
    };
    users.users.alex.uid = ownerUid;
    users.users.ci.uid = ciUid;
  };

  startTogether = pkgs.writeShellScript "start-together" ''
    touch "/tmp/out/$1.ready"
    until [ -e /tmp/go ]; do sleep 0.05; done
    exec fio --name="$1" --filename="/srv/disk/$1" --rw=randread --bs=4k --direct=1 --ioengine=psync --time_based --runtime=8 --output-format=json --output="/tmp/out/$1"
  '';
in
pkgs.testers.runNixOSTest {
  name = "disk-priority";
  node.specialArgs = {
    inherit inputs;
    identity = import ../private-stub/identity.nix;
    machine = { name = "box"; user = { name = "alex"; home = "/home/alex"; }; private = { }; };
  };
  node.pkgsReadOnly = false;

  nodes.switched = {
    imports = [ base ];
    specialisation.ranked.configuration.dotfiles.nixos.diskPriority.enable = true;
  };
  nodes.booted = {
    imports = [ base ];
    dotfiles.nixos.diskPriority.enable = true;
  };

  testScript = ''
    import json

    owner = "user.slice/user-${toString ownerUid}.slice"
    ci = "user.slice/user-${toString ciUid}.slice"

    def as_user(name, uid, command):
        return f"runuser -u {name} -- env XDG_RUNTIME_DIR=/run/user/{uid} {command}"

    def as_owner(command):
        return as_user("alex", ${toString ownerUid}, command)

    def as_ci(command):
        return as_user("ci", ${toString ciUid}, command)

    def weight(node, group):
        return node.succeed(f"cat /sys/fs/cgroup/{group}/io.bfq.weight").split()[-1]

    def scheduler(node):
        return {disk: node.succeed(f"cat /sys/block/{disk}/queue/scheduler").split("[")[1].split("]")[0] for disk in ["vda", "vdb"]}

    def daemon_group(node):
        pid = node.succeed("systemctl show --property MainPID --value nix-daemon").strip()
        return node.succeed(f"cat /proc/{pid}/cgroup").strip()

    sleeper = "${pkgs.coreutils}/bin/sleep infinity"
    places = {
        "session": "systemd-run --scope --unit session-90.scope -p Slice=user-${toString ownerUid}.slice",
        "agent": as_owner("systemd-run --user --scope --unit orca_provider_x"),
        "build-scope": as_owner("systemd-run --user --scope --unit build_x -p IOWeight=10"),
        "half-scope": as_owner("systemd-run --user --scope --unit build_y -p IOWeight=50"),
        "nix": "systemd-run --scope --unit nix-build-x --slice builds.slice",
        "ci": as_ci("systemd-run --user --scope --unit job_x"),
    }

    weighed = ["session", "agent", "build-scope", "half-scope"]

    def placed_weights(node):
        for name in weighed:
            node.succeed(f"{places[name]} {sleeper} > /dev/null 2>&1 &")
            node.sleep(1)
        weights = {}
        for name in weighed:
            unit = places[name].split("--unit ")[1].split()[0].removesuffix(".scope") + ".scope"
            weights[name] = node.succeed(f"cat $(find /sys/fs/cgroup -type d -name {unit})/io.bfq.weight").strip()
            node.succeed(f"echo 1 > $(find /sys/fs/cgroup -type d -name {unit})/cgroup.kill")
        node.sleep(1)
        return weights

    def reads(node, names):
        node.succeed("rm -f /tmp/go /tmp/out/*")
        for name in names:
            node.succeed(f"{places[name]} ${startTogether} {name} > /dev/null 2>&1 &")
        node.wait_until_succeeds(" && ".join(f"test -e /tmp/out/{name}.ready" for name in names), timeout=60)
        node.succeed("touch /tmp/go; sleep 9; while pgrep -x fio > /dev/null; do sleep 0.2; done", timeout=60)
        result = {name: json.loads(node.succeed(f"cat /tmp/out/{name}"))["jobs"][0]["read"]["iops"] for name in names}
        print(f"reads per second: {result}")
        return result

    def prepare(node):
        node.wait_for_unit("multi-user.target")
        node.wait_for_unit("user@${toString ownerUid}.service")
        node.wait_for_unit("user@${toString ciUid}.service")
        node.succeed(
            "mkfs.ext4 -q /dev/vdb && mkdir -p /srv/disk /tmp/out && mount /dev/vdb /srv/disk && chmod 777 /srv/disk /tmp/out",
            *[f"dd if=/dev/urandom of=/srv/disk/{name} bs=1M count=16 conv=fsync status=none && chmod 666 /srv/disk/{name}" for name in places],
        )

    def ranked(node):
        assert set(scheduler(node).values()) == {"bfq"}, scheduler(node)
        assert weight(node, ci) == "10" and weight(node, owner) == "100", (weight(node, ci), weight(node, owner))
        found = placed_weights(node)
        assert found == {"session": "default 1000", "agent": "default 100", "build-scope": "default 10", "half-scope": "default 50"}, found
        sessions = reads(node, ["session", "build-scope", "nix", "ci"])
        assert all(sessions["session"] > 1.5 * sessions[name] for name in ["build-scope", "nix", "ci"]), sessions
        agents = reads(node, ["agent", "build-scope", "nix", "ci"])
        assert all(agents["agent"] > 1.5 * agents[name] for name in ["build-scope", "nix", "ci"]), agents
        halves = reads(node, ["agent", "half-scope"])
        assert halves["agent"] > halves["half-scope"], halves

    booted.start()
    prepare(booted)
    with subtest("A machine that boots with the option ranks both layouts"):
        ranked(booted)
        booted.succeed("nix-store --version && systemctl start nix-daemon")
        assert daemon_group(booted) == "0::/builds.slice/nix-daemon.service", daemon_group(booted)
        assert weight(booted, "builds.slice") == "10", weight(booted, "builds.slice")
    booted.shutdown()

    switched.start()
    prepare(switched)
    with subtest("Without the option the disk has no ranking"):
        assert "bfq" not in scheduler(switched).values(), scheduler(switched)
        reads(switched, ["session", "build-scope", "nix", "ci"])
        reads(switched, ["agent", "build-scope", "nix", "ci"])

    with subtest("A switch ranks the machine while it runs"):
        before = switched.succeed("readlink -f /run/current-system").strip()
        switched.succeed(f"systemd-run --scope --unit session-91.scope -p Slice=user-${toString ownerUid}.slice {sleeper} > /dev/null 2>&1 &")
        switched.succeed("systemctl start nix-daemon")
        switched.sleep(2)
        switched.succeed("/run/current-system/specialisation/ranked/bin/switch-to-configuration test >&2")
        assert weight(switched, f"{owner}/session-91.scope") == "1000", weight(switched, f"{owner}/session-91.scope")
        assert daemon_group(switched) == "0::/builds.slice/nix-daemon.service", daemon_group(switched)
        ranked(switched)

    with subtest("A switch back leaves nothing behind"):
        switched.succeed(f"{before}/bin/switch-to-configuration test >&2")
        assert set(scheduler(switched).values()) == {"mq-deadline"}, scheduler(switched)
        assert daemon_group(switched) == "0::/system.slice/nix-daemon.service", daemon_group(switched)
        assert switched.succeed("systemctl list-units --plain --no-legend --state=failed").strip() == ""
  '';
}
