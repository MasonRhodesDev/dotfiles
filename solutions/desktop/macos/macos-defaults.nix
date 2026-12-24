let
  desktops = import ../keymap/keymap/desktops.nix;
  disabledHotkeys = [
    { id = 21; name = "kCGSHotKeyInvertScreen"; chord = "Ctrl+Opt+Cmd+8"; why = "Invert colors; the keymap sends this chord to go to desktop 8"; }
    { id = 32; name = "kCGSHotKeyExposeAllWindows"; chord = "Ctrl+Up"; why = "Mission Control; terminals and editors use Ctrl+Up"; }
    { id = 33; name = "kCGSHotKeyExposeApplicationWindows"; chord = "Ctrl+Down"; why = "App windows; terminals and editors use Ctrl+Down"; }
    { id = 60; name = "kCGSHotKeySelectPreviousInputSource"; chord = "Ctrl+Space"; why = "one layout; terminals and editors use Ctrl+Space"; }
    { id = 61; name = "kCGSHotKeySelectNextInputSource"; chord = "Ctrl+Opt+Space"; why = "one layout"; }
    { id = 79; name = "kCGSHotKeySpaceLeft"; chord = "Ctrl+Left"; why = "shells move by word on Ctrl+Left"; }
    { id = 80; name = "kCGSHotKeySpaceLeftSlow"; chord = "Ctrl+Shift+Left"; why = "as above"; }
    { id = 81; name = "kCGSHotKeySpaceRight"; chord = "Ctrl+Right"; why = "shells move by word on Ctrl+Right"; }
    { id = 82; name = "kCGSHotKeySpaceRightSlow"; chord = "Ctrl+Shift+Right"; why = "as above"; }
  ];
  hotkey = character: keyCode: modifiers: {
    enabled = true;
    value = { type = "standard"; parameters = [ character keyCode modifiers ]; };
  };
  noCharacter = 65535;
  enabledHotkeys = {
    "64" = hotkey 32 49 1048576;
  } // builtins.listToAttrs (map
    (n: { name = toString (117 + n); value = hotkey noCharacter desktops.keyCodes.${toString n} desktops.modifiers; })
    (builtins.genList (i: i + 1) 9));
in
{
  name = "macOS defaults";
  description = ''
    nix-darwin system.defaults for a keyboard-driven desktop: fast key repeat, no press-and-hold, Dock autohide, reduced motion, Ctrl+Cmd+drag moves windows, one Space across displays, and the system hotkeys that would take Linux-style chords turned off. Invert colors has no shortcut, because its default is the one that goes to desktop 8. Spotlight has Cmd+Space, and Ctrl+Opt+Cmd+1 to 9 go to a desktop, which is what the keymap's left Cmd+1 to 9 send.
    `bootstrap` sets up a fresh Mac. Reduce motion needs Full Disk Access for the terminal that runs the switch, and is skipped with a warning without it. One Space across displays takes effect at the next login.'';
  platforms = [ "darwin" ];

  darwin.system = { config, lib, ... }: {
    system.defaults = {
      NSGlobalDomain = {
        KeyRepeat = 2;
        InitialKeyRepeat = 15;
        ApplePressAndHoldEnabled = false;
        NSAutomaticWindowAnimationsEnabled = false;
        NSWindowShouldDragOnGesture = true;
        _HIHideMenuBar = false;
      };
      dock = {
        autohide = true;
        mru-spaces = false;
        expose-group-apps = true;
      };
      spaces.spans-displays = true;

      CustomUserPreferences."com.apple.symbolichotkeys".AppleSymbolicHotKeys =
        lib.listToAttrs (map (h: lib.nameValuePair (toString h.id) { enabled = false; }) disabledHotkeys) // enabledHotkeys;
    };

    system.activationScripts.postActivation.text = ''
      asUser() {
        launchctl asuser "$(id -u -- ${lib.escapeShellArg config.system.primaryUser})" \
          sudo --user=${lib.escapeShellArg config.system.primaryUser} -- "$@"
      }
      asUser /System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u || true
      if ! asUser defaults write com.apple.universalaccess reduceMotion -bool true 2>/dev/null; then
        echo "warning: reduce motion not set: the terminal running the switch needs Full Disk Access. Grant it, or turn on System Settings > Accessibility > Display > Reduce motion." >&2
      fi
    '';
  };
}
