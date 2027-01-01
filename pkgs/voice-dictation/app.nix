{ lib, runCommand, rcodesign, voice-dictation }:

let
  name = "Voice Dictation";
  identifier = "com.voicedictation.daemon";
in
runCommand "voice-dictation-app-${voice-dictation.version}"
{
  nativeBuildInputs = [ rcodesign ];
  passthru = {
    inherit identifier;
    bundle = "Applications/${name}.app";
  };
  meta = voice-dictation.meta // { description = "${voice-dictation.meta.description}, as a signed macOS app"; };
} ''
  app="$out/Applications/${name}.app"
  install -Dm755 ${lib.getExe voice-dictation} "$app/Contents/MacOS/voice-dictation"
  substitute ${voice-dictation.src}/dist/macos/Info.plist "$app/Contents/Info.plist" \
    --replace-fail '@VERSION@' '${voice-dictation.version}' \
    --replace-fail '<key>CFBundleName</key>
      <string>voice-dictation</string>' '<key>CFBundleName</key>
      <string>${name}</string>
      <key>CFBundleExecutable</key>
      <string>voice-dictation</string>
      <key>CFBundlePackageType</key>
      <string>APPL</string>
      <key>LSUIElement</key>
      <true/>'
  grep -q '<string>${identifier}</string>' "$app/Contents/Info.plist"
  rcodesign sign "$app"
''
