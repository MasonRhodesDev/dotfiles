let
  label = "com.voicedictation.daemon";
  toggle = "CTRL + ALT + SHIFT + v";
  package = pkgs: pkgs.callPackage ../../../../pkgs/voice-dictation { };
  appOf = pkgs: pkgs.callPackage ../../../../pkgs/voice-dictation/app.nix { voice-dictation = package pkgs; };
in
{
  name = "Voice dictation";
  description = "Local speech to text (the voice-dictation app: Parakeet through ONNX Runtime) that types into the focused app. Linux: the hypr-DE preset's daemon runs idle-prioritised at login, logs warnings only, and Ctrl+Alt+Shift+V toggles it; it types with wtype from a layer-shell overlay. macOS: a launchd agent (${label}) runs the daemon from Voice Dictation.app, which keeps one place and one identity so that the privacy lists hold one entry, with onnxruntime from nixpkgs; it relaunches it after a crash or Restart Daemon and leaves it stopped after Quit; activation downloads the model; holding F5, the dictation key, records and releasing it types, and Ctrl+Alt+Shift+V toggles; dot switch asks for Microphone, Accessibility and Automation, again after each new version, because macOS ties them to the exact program.";
  platforms = [ "linux" "darwin" ];
  requires = [ "window-manager@linux" ];

  linux.home = { ... }: {
    dotfiles.fragments."hypr/local.lua" = ''
      hl.bind("${toggle}", hl.dsp.exec_cmd("voice-dictation toggle"), { desc = "System: Voice dictation" })
    '';
    xdg.configFile."systemd/user/voice-dictation.service.d/50-login-storm.conf".source = ./50-login-storm.conf;
    xdg.configFile."systemd/user/voice-dictation.service.d/50-log-level.conf".source = ./50-log-level.conf;
  };

  darwin.home = { config, lib, pkgs, machine, ... }:
    let
      bin = lib.getExe (package pkgs);
      app = appOf pkgs;
      installed = "${config.home.homeDirectory}/${config.targets.darwin.copyApps.directory}/${baseNameOf app.bundle}/Contents/MacOS/voice-dictation";
      granted = "${config.xdg.stateHome}/voice-dictation/granted-signature";
    in
    {
      home.packages = [ app ];
      home.file.".local/bin/voice-dictation".source = config.lib.file.mkOutOfStoreSymlink installed;

      dotfiles.services.voice-dictation = {
        description = "Voice dictation daemon";
        command = [ installed "daemon" ];
        environment = {
          ORT_DYLIB_PATH = "${pkgs.onnxruntime}/lib/libonnxruntime.dylib";
          NO_COLOR = "1";
          DOTFILES_APP = "${app}";
        };
        launchd = {
          Label = label;
          ProcessType = "Interactive";
        };
      };

      home.activation.voiceDictationModel = lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "writeBoundary" ] ''
        if ! run ${bin} download-model; then
          warnEcho "voice-dictation could not download its model, so its daemon keeps restarting until the model is there. Finish it with: voice-dictation download-model"
        fi
      '';

      home.activation.voiceDictationGrants = lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "copyApps" ] ''
        signature=$(/usr/bin/codesign -d -r- ${lib.escapeShellArg "${app}/${app.bundle}"} 2>/dev/null)
        if [ "$(cat ${lib.escapeShellArg granted} 2>/dev/null)" != "$signature" ]; then
          run --silence /usr/bin/tccutil reset All ${app.identifier} || true
          run mkdir -p ${lib.escapeShellArg (dirOf granted)}
          [[ -v DRY_RUN ]] || printf '%s\n' "$signature" > ${lib.escapeShellArg granted}
        fi
      '';

      dotfiles.fragments."keymap/mac" = lib.mkIf (lib.elem "keymap" machine.enabled) (lib.concatMapStrings (fields: lib.concatStringsSep "\t" fields + "\n") [
        [ "F5" "System: Voice dictation, held to talk and released to type" "${bin} start" "${bin} confirm" ]
        [ "CTRL + ALT + SHIFT + V" "System: Voice dictation" "${bin} toggle" "" toggle ]
      ]);
    };

  darwin.system =
    let
      grant = name: pane: {
        what = "${name} for Voice Dictation, then Restart Daemon from its menu bar icon";
        inherit pane;
        check = ''
          since=$(TZ=UTC0 /usr/bin/stat -f %SB -t %Y-%m-%dT%H:%M:%S "$HOME/Library/Application Support/voice-dictation/daemon.sock") || exit 0
          ! /usr/bin/awk -v since="$since" -v missing="${name} permission is missing" '$1 ~ /^[0-9][0-9][0-9][0-9]-/ && substr($1, 1, 19) >= since && index($0, missing) { found = 1 } END { exit !found }' "$HOME/Library/Logs/voice-dictation.log"
        '';
      };
    in
    {
      dotfiles.permissions = {
        voice-dictation-microphone = grant "Microphone" "microphone";
        voice-dictation-accessibility = grant "Accessibility" "accessibility";
        voice-dictation-automation = grant "Automation" "automation";
      };
    };
}
