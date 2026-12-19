{ lib, ... }:
{
  fileSystems."/" = { device = "/dev/disk/by-label/stub-root"; fsType = "ext4"; };
  fileSystems."/boot" = { device = "/dev/disk/by-label/stub-boot"; fsType = "vfat"; };
  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  boot.initrd.availableKernelModules = [ "ahci" "sd_mod" ];
}
