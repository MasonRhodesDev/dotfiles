{ pkgs }:
let
  platform = "36";
  imageType = "google_apis";
  abi = "x86_64";
  sdk = (pkgs.androidenv.composeAndroidPackages {
    platformVersions = [ platform ];
    includeEmulator = true;
    includeSystemImages = true;
    systemImageTypes = [ imageType ];
    abiVersions = [ abi ];
    toolsVersion = null;
    buildToolsVersions = [ ];
    includeCmake = false;
  }).androidsdk;
in
pkgs.writeShellApplication {
  name = "android-emulator-run";
  runtimeInputs = with pkgs; [ coreutils gawk passt util-linux ];
  runtimeEnv = {
    EMULATOR_SDK = "${sdk}/libexec/android-sdk";
    EMULATOR_IMAGE = "system-images;android-${platform};${imageType};${abi}";
  };
  text = builtins.readFile ./run.sh;
}
