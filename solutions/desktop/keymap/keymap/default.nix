{
  name = "Keymap";
  description = "keymap.nix feeds the Hammerspoon remapper and the cheatsheet, and a flake check compares it with Hyprland. darwin: Hammerspoon runs the Super binds on the left Cmd key (focus and tile windows, fill the screen, go to a desktop, quit the app, open Spotlight), moves and resizes windows with left Cmd and the mouse, turns Linux-style Ctrl shortcuts into Cmd outside terminals, leaves left Cmd and Ctrl to the remote computer while Screen Sharing is in front, and runs the binds on the Apple keys of the function row (screenshot and recording on Mission Control, Spotlight on its own key, keyboard backlight on Cmd with the brightness keys) and the Mac binds other solutions add through the keymap/mac fragment, any of which can run a second command when its key is released; a login agent makes Caps Lock a Shift key with hidutil. Going to a desktop needs the shortcuts macos-defaults sets.";
  platforms = [ "linux" "darwin" ];
  requires = [ "window-manager@linux" "macos-defaults@darwin" ];
  fragments = [ "keymap/mac" ];

  darwin.home = { config, lib, pkgs, osConfig, ... }:
    let
      hammerspoon = import ./hammerspoon.nix { inherit lib pkgs; };
      generated = import ./generate.nix {
        inherit lib;
        contributed = config.dotfiles.fragments."keymap/mac" or "";
        path = "${osConfig.homebrew.prefix}/bin:${config.home.profileDirectory}/bin:/usr/bin:/bin:/usr/sbin:/sbin";
      };
    in
    {
      home.file.".hammerspoon/init.lua".source = ./init.lua;
      home.file.".hammerspoon/remap.lua".source = ./remap.lua;
      home.file.".hammerspoon/windows.lua".source = ./windows.lua;
      home.file.".hammerspoon/actions.lua".source = ./actions.lua;
      home.file.".hammerspoon/drag.lua".source = ./drag.lua;
      home.file.".hammerspoon/keymap.json".text = builtins.toJSON generated.remap;
      home.file.".hammerspoon/keyboard-backlight.js".source = ./keyboard-backlight.js;

      dotfiles.services.caps-as-shift = {
        description = "Caps Lock is a Shift key";
        command = [ "/usr/bin/hidutil" "property" "--set" (builtins.toJSON { UserKeyMapping = generated.userKeyMapping; }) ];
      };

      dotfiles.services.hammerspoon = {
        description = "Hammerspoon, the keymap's key remapper";
        inherit (hammerspoon) command environment;
        restart = "always";
        launchd.ProcessType = "Interactive";
      };

      home.activation.hammerspoonReload = lib.hm.dag.entryAfter [ "setupLaunchAgents" ] ''
        run ${hammerspoon.reload} || true
      '';

      xdg.configFile."keymap/cheatsheet.md".text = generated.cheatsheet;
    };

  darwin.system = { lib, pkgs, ... }: let hammerspoon = import ./hammerspoon.nix { inherit lib pkgs; }; in {
    homebrew.casks = [ "hammerspoon" ];

    system.defaults.CustomUserPreferences."org.hammerspoon.Hammerspoon" = hammerspoon.preferences;

    dotfiles.switchChecks.hammerspoon = hammerspoon.check;

    dotfiles.permissions.hammerspoon-accessibility = {
      what = "Accessibility for Hammerspoon";
      pane = "accessibility";
      check = "pgrep -xq Hammerspoon && grep -q '\"accessibility\":true' \"$HOME/.local/state/keymap/remapper.json\"";
    };
  };

  checks = { pkgs, inputs, lib }: {
    keymap-remap =
      let
        generated = import ./generate.nix {
          inherit lib;
          contributed = lib.concatMapStrings (fields: lib.concatStringsSep "\t" fields + "\n") [
            [ "F5" "Test: Hold to talk" "talk start" "talk stop" ]
            [ "CTRL + ALT + SHIFT + V" "Test: Toggle talk" "talk toggle" "" "CTRL + ALT + SHIFT + v" ]
          ];
        };
      in
      pkgs.runCommand "keymap-remap"
        {
          nativeBuildInputs = [ pkgs.lua5_4 ];
          config = "return ${lib.generators.toLua { } generated.remap}";
          cases = "return ${lib.generators.toLua { } generated.cases}";
          cheatsheet = generated.cheatsheet;
          passAsFile = [ "config" "cases" "cheatsheet" ];
        } ''
        for row in '| F5 | Hold to talk | macOS only |' '| Ctrl+Opt+Shift+V | Toggle talk | Ctrl+Opt+Shift+V |'; do
          grep -qxF "$row" "$cheatsheetPath" || { echo "FAIL the cheatsheet has no row: $row"; grep -F talk "$cheatsheetPath"; exit 1; }
        done
        mkdir run
        cp ${./remap.lua} run/remap.lua
        cp ${./windows.lua} run/windows.lua
        cp ${./actions.lua} run/actions.lua
        cp ${./drag.lua} run/drag.lua
        cp ${./init.lua} run/init.lua
        cp "$configPath" run/config.lua
        cp "$casesPath" run/cases.lua
        lua ${./remap-test.lua} run | tee $out
        lua ${./windows-test.lua} run | tee -a $out
        lua ${./actions-test.lua} run | tee -a $out
        lua ${./drag-test.lua} run | tee -a $out
        lua ${./init-test.lua} run | tee -a $out
      '';

    keymap-start = import ./hammerspoon-test.nix { inherit lib pkgs; };

    keymap-hotkeys =
      let
        clashes = import ./hotkey-clashes.nix { inherit lib; };
      in
      pkgs.runCommand "keymap-hotkeys"
        {
          failures = lib.concatMapStrings (f: "FAIL ${f}\n") clashes.failures;
          inherit (clashes) compared;
        } ''
        if [ -n "$failures" ]; then
          printf '%s' "$failures"
          exit 1
        fi
        echo "ok $compared" | tee $out
      '';

    keymap-parity = pkgs.runCommand "keymap-parity"
      {
        nativeBuildInputs = [ pkgs.lua5_4 ];
        keymap = (import ./generate.nix { inherit lib; }).hyprLines;
        passAsFile = [ "keymap" ];
      } ''
      LC_ALL=C sort "$keymapPath" > keymap.nix.binds
      lua ${./hl-stub.lua} ${inputs.hypr-de}/dist/hypr/main.lua | LC_ALL=C sort > hypr-de.binds
      if ! diff -u keymap.nix.binds hypr-de.binds; then
        echo "keymap.nix and hypr-DE's main.lua disagree."
        echo "A line with - is only in keymap.nix. A line with + is only in main.lua."
        exit 1
      fi
      wc -l < hypr-de.binds > $out
    '';
  };
}
