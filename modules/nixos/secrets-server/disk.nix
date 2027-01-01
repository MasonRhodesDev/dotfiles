{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  nixos = config.dotfiles.nixos;
  cfg = nixos.secretsServer;
in
{
  options.dotfiles.nixos.secretsServer.disk = {
    device = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "/dev/disk/by-partlabel/secrets";
      description = "The LUKS partition that holds the system. The TPM opens it at the start, and only after Secure Boot has checked the boot files. It appears as /dev/mapper/secrets. Null leaves the disk and the boot loader alone.";
    };
    volumeKeyHash = mkOption {
      type = types.nullOr (types.strMatching "[0-9a-f]{64}");
      default = null;
      description = "What `secrets-server disk-hash` prints. With it, the start refuses another encrypted partition that somebody put in this one's place.";
    };
  };

  config = lib.mkIf (cfg.enable && cfg.disk.device != null) {
    dotfiles.nixos.systemdBoot = false;

    boot = {
      loader.efi.canTouchEfiVariables = true;
      loader.timeout = lib.mkDefault 3;
      loader.limine = {
        enable = true;
        efiSupport = true;
        maxGenerations = 10;
        secureBoot = {
          enable = true;
          autoGenerateKeys = true;
          autoEnrollKeys.enable = true;
        };
      };
      kernelParams = [ "systemd.tpm2_measured_os=1" ];
      initrd = {
        systemd.emergencyAccess = false;
        availableKernelModules = [ "tpm_tis" "tpm_crb" ];
        luks.devices.secrets = {
          device = cfg.disk.device;
          crypttabExtraOpts = [ "tpm2-device=auto" "tpm2-measure-pcr=yes" ]
            ++ lib.optional (cfg.disk.volumeKeyHash != null) "fixate-volume-key=${cfg.disk.volumeKeyHash}";
        };
      };
    };
  };
}
