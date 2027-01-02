{ inputs, pkgs }:
let
  inherit (pkgs) lib;
  password = "fake-paper-password";
in
pkgs.testers.runNixOSTest {
  name = "secrets-server-disk";
  node.pkgsReadOnly = false;
  node.specialArgs = {
    inherit inputs;
    identity = import ../private-stub/identity.nix;
    machine = { name = "machine"; user = { name = "alex"; home = "/home/alex"; }; };
  };

  nodes.machine = { config, ... }: {
    imports = [ ../modules/nixos ];

    virtualisation = {
      emptyDiskImages = [ 512 512 ];
      useBootLoader = true;
      useEFIBoot = true;
      efi.OVMF = pkgs.OVMFFull;
      efi.keepVariables = true;
      mountHostNixStore = true;
      tpm.enable = true;
      memorySize = 2048;
    };

    environment.systemPackages = [ pkgs.cryptsetup pkgs.sbctl ];
    virtualisation.oci-containers.containers = lib.mkForce { };
    systemd.services.podman-infisical.enable = false;
    boot.loader.limine.secureBoot = {
      enable = lib.mkOverride 40 false;
      autoGenerateKeys = lib.mkOverride 40 false;
      autoEnrollKeys.enable = lib.mkOverride 40 false;
      autoEnrollKeys.extraArgs = [ "--yes-this-might-brick-my-machine" ];
    };

    dotfiles.nixos = {
      hostName = "machine";
      stateVersion = "25.11";
      secretsServer = {
        enable = true;
        domain = "secrets.example.com";
        admins = [ "192.0.2.10" ];
        update.flake = "git+https://example.com/you/dotfiles";
        backup.recipients = [ "age1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq" ];
        disk.device = "/dev/vdb";
      };
    };
    boot.initrd.luks.devices = lib.mkVMOverride { };

    specialisation =
      let
        secured = {
          boot.loader.limine.secureBoot = {
            enable = lib.mkOverride 30 true;
            autoGenerateKeys = lib.mkOverride 30 true;
            autoEnrollKeys.enable = lib.mkOverride 30 true;
          };
        };
        locked = hash: lib.recursiveUpdate secured {
          virtualisation.rootDevice = "/dev/mapper/secrets";
          dotfiles.nixos.secretsServer.disk.volumeKeyHash = hash;
          boot.initrd.luks.devices = lib.mkOverride 5 {
            secrets = {
              device = "/dev/vdb";
              crypttabExtraOpts = [ "tpm2-device=auto" "tpm2-measure-pcr=yes" ] ++ lib.optional (hash != null) "fixate-volume-key=${hash}";
            };
          };
        };
      in
      {
        secured.configuration = secured;
        locked.configuration = locked null;
        other-disk.configuration = locked (lib.concatStrings (lib.replicate 64 "0"));
      };
  };

  testScript = { nodes, ... }:
    let
      system = nodes.machine.specialisation;
      toplevel = name: system.${name}.configuration.system.build.toplevel;
    in
    ''
      import json

      def secure_boot():
          return machine.succeed("od -An -tu1 -j4 -N1 /sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c").strip()

      def boots(system):
          machine.succeed(f"{system}/bin/switch-to-configuration boot", "sync")
          output = machine.serial_thread
          assert output
          machine.crash()
          output.join(timeout=60)
          assert not output.is_alive(), "a process of the crashed machine is still running"
          machine.start()

      machine.wait_for_unit("multi-user.target")
      assert secure_boot() == "0"

      with subtest("the lock is refused while Secure Boot is off"):
          machine.succeed("echo -n ${password} | cryptsetup luksFormat -q --iter-time=1 /dev/vdb -")
          assert "Secure Boot is off" in machine.fail("PASSWORD=${password} secrets-server lock-disk /dev/vdb 2>&1")

      with subtest("the first install makes the keys and turns Secure Boot on"):
          boots("${toplevel "secured"}")
          machine.wait_for_unit("multi-user.target")
          assert secure_boot() == "1"

      with subtest("lock the disk to this machine"):
          machine.succeed(
              "echo -n ${password} | cryptsetup luksOpen -q /dev/vdb secrets",
              "mkfs.ext4 -q /dev/mapper/secrets",
              "mount --mkdir /dev/mapper/secrets /run/new",
              "mkdir -p /run/new/var/lib",
              "cp -a /var/lib/sbctl /run/new/var/lib/",
              "umount /run/new",
              "PASSWORD=${password} secrets-server lock-disk /dev/vdb",
          )
          token = json.loads(machine.succeed("cryptsetup token export --token-id 0 /dev/vdb"))
          assert token["type"] == "systemd-tpm2" and token["tpm2-pcrs"] == [7, 15], token

      with subtest("the lock does not open again once the system runs from the disk"):
          boots("${toplevel "locked"}")
          machine.wait_for_unit("multi-user.target")
          assert "/dev/mapper/secrets on / type ext4" in machine.succeed("mount")
          digest = machine.succeed("secrets-server disk-hash").strip()
          assert len(digest) == 64, digest
          machine.fail("timeout 60 systemd-cryptsetup attach again /dev/vdb - tpm2-device=auto,headless=yes")
          print(f"volume key hash {digest}")

      with subtest("another encrypted disk in its place is refused"):
          boots("${toplevel "other-disk"}")
          machine.wait_for_console_text("(?i)volume key.*(match|differ|expected)|Failed to (activate|start).*secrets|Dependency failed")
    '';
}
