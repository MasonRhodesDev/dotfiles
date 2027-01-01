{ lib, rustPlatform, fetchzip, pkg-config, oniguruma }:

rustPlatform.buildRustPackage rec {
  pname = "voice-dictation";
  version = "0.12.1";

  src = fetchzip {
    url = "https://github.com/MasonRhodesDev/wayland-voice-dictation/archive/refs/tags/v${version}.tar.gz";
    hash = "sha256-B4czwSSWJMimKlSu6DiKQPZS+AgNRC3yg30/zL9b+yo=";
  };

  cargoLock = {
    lockFile = ./Cargo.lock;
    outputHashes = {
      "hypr-slint-runtime-0.1.0" = "sha256-ZUbG7x10FNSXCOGjA+Q+bdtTflTSZ0XSVmdlB6PIjts=";
      "ksni-0.3.3" = "sha256-zYUT8op7aSSPq9lpwijSN9j9bsgbld/UUNvpJ1jBGTs=";
      "schema-tui-0.1.0" = "sha256-Y24ilpljD7o9pHO8MAGbXawmn8oJlL2Cr2Rtwrv+ORs=";
    };
  };

  nativeBuildInputs = [ rustPlatform.bindgenHook pkg-config ];
  buildInputs = [ oniguruma ];

  doCheck = false;

  meta = {
    description = "Push-to-talk speech to text that types into the focused app, with Parakeet run locally through ONNX Runtime";
    homepage = "https://github.com/MasonRhodesDev/wayland-voice-dictation";
    license = with lib.licenses; [ mit asl20 ];
    mainProgram = "voice-dictation";
    platforms = [ "aarch64-darwin" ];
  };
}
