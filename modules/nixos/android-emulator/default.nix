{ config, lib, pkgs, machine, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.dotfiles.nixos.owner.androidEmulator;
  runner = import ./package.nix { inherit pkgs; };
in
{
  options.dotfiles.nixos.owner.androidEmulator.enable = mkOption {
    type = types.bool;
    default = false;
    description = "Give the owner android-emulator-run, which runs a command with a headless Android emulator of its own, and a JDK for Android builds. Only the owner gets them. Accepts the Android SDK licenses. Needs /dev/kvm.";
  };

  config = lib.mkIf cfg.enable {
    nixpkgs.config.android_sdk.accept_license = true;
    users.users.${machine.user.name}.packages = [ runner pkgs.jdk21_headless ];
  };
}
