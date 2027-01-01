{ lib, contributed ? "", path ? "/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin" }:
let
  contributedBind = line:
    let
      fields = lib.splitString "\t" line;
      field = n: if lib.length fields > n then lib.elemAt fields n else "";
    in
    if lib.length fields < 3 || lib.length fields > 5 then
      throw "keymap/mac: each line is chord, description, command, an optional command for the key's release and the bind's chord on Linux if it has one, separated by tabs, not: ${line}"
    else {
      desc = builtins.unsafeDiscardStringContext (field 1);
      mac = { chord = builtins.unsafeDiscardStringContext (field 0); run = field 2; }
        // lib.optionalAttrs (field 3 != "") { release = field 3; };
    } // lib.optionalAttrs (field 4 != "") { linux = builtins.unsafeDiscardStringContext (field 4); };
  added = map contributedBind (lib.filter (line: line != "") (lib.splitString "\n" contributed));
  takenByAdded = b: b ? mac && b.mac ? does && lib.elem b.mac.chord (map (a: a.mac.chord) added);
  keymap = lib.filter (b: !takenByAdded b) (import ./keymap.nix) ++ added;

  parse = chord:
    let parts = lib.splitString " + " chord; in
    { mods = lib.init parts; key = lib.last parts; };

  remapKey = key: { minus = "-"; equal = "="; slash = "/"; }.${key} or (lib.toLower key);
  remapMods = mods: lib.sort lib.lessThan (map lib.toLower (lib.remove "SUPER" mods));

  appleKeys = {
    F1 = { name = "brightnessdown"; label = "brightness down"; systemKey = "BRIGHTNESS_DOWN"; };
    F2 = { name = "brightnessup"; label = "brightness up"; systemKey = "BRIGHTNESS_UP"; };
    F3 = { name = "missioncontrol"; label = "Mission Control"; keyCode = 160; };
    F4 = { name = "spotlight"; label = "Spotlight"; keyCode = 177; };
    F5 = { name = "dictation"; label = "dictation"; keyCode = 176; };
    F6 = { name = "donotdisturb"; label = "Do Not Disturb"; keyCode = 178; };
  };

  hidUsage = { capslock = 57; leftshift = 225; };
  keyboardUsage = name: 30064771072 + hidUsage.${name};
  userKeyMapping = [
    { HIDKeyboardModifierMappingSrc = keyboardUsage "capslock"; HIDKeyboardModifierMappingDst = keyboardUsage "leftshift"; }
  ];

  viaSuper = b: lib.elem "SUPER" (parse b.hypr).mods;
  bound = lib.filter (b: b ? does) keymap;
  taken = lib.filter viaSuper bound;
  direct = lib.filter (b: !viaSuper b) bound;
  onAppleKey = lib.filter (b: b ? mac && (b.mac ? run || b.mac ? press)) keymap;
  fnRule = b:
    let p = parse b.mac.chord; in
    { key = appleKeys.${p.key}.name or (remapKey p.key); mods = lib.sort lib.lessThan (map lib.toLower p.mods); };
  onRelease = b: lib.optionalAttrs (b.mac ? release) { release = shellCommand b.mac.release; };

  terminals = [
    "net.kovidgoyal.kitty"
    "net.kovidgoyal.kitty-quick-access"
    "com.apple.Terminal"
    "com.github.wez.wezterm"
    "com.mitchellh.ghostty"
  ];

  remoteScreens = [ "com.apple.ScreenSharing" ];

  shellCommand = command: [ "/bin/bash" "-c" command ];
  actionOf = b: if b.does ? run then { run = shellCommand b.does.run; } else b.does;
  fnAction = b: if b.mac ? press then { inherit (b.mac) press; } else { run = shellCommand b.mac.run; };
  chordRule = b: let p = parse b.hypr; in
    { key = remapKey p.key; mods = remapMods p.mods; desc = "${b.desc} (${b.hypr})"; } // actionOf b;

  remap = {
    inherit path terminals remoteScreens;
    ctrlToCmd = "abcdefghijklmnopqrstuvwxyz";
    super = map chordRule taken;
    fn = map (b: fnRule b // { desc = "${b.desc} (${b.mac.chord})"; } // fnAction b // onRelease b) onAppleKey
      ++ map chordRule direct;
    appleKeys = {
      keyCodes = lib.listToAttrs (map (k: lib.nameValuePair (toString k.keyCode) k.name) (lib.filter (k: k ? keyCode) (lib.attrValues appleKeys)));
      systemKeys = lib.listToAttrs (map (k: lib.nameValuePair k.systemKey k.name) (lib.filter (k: k ? systemKey) (lib.attrValues appleKeys)));
    };
  };

  usual = {
    "Cmd+Q" = "Quit app";
    "Cmd+C" = "Copy";
    "Cmd+E" = "Use selection for Find";
    "Cmd+V" = "Paste";
    "Cmd+R" = "Reload (browsers)";
    "Cmd+J" = "Downloads (browsers)";
    "Cmd+F" = "Find";
    "Cmd+Left" = "Start of line";
    "Cmd+Right" = "End of line";
    "Cmd+Up" = "Top of document";
    "Cmd+Down" = "End of document";
    "Cmd+Shift+Left" = "Select to start of line";
    "Cmd+Shift+Right" = "Select to end of line";
    "Cmd+Shift+Up" = "Select to top";
    "Cmd+Shift+Down" = "Select to end";
    "Cmd+0" = "Actual size (zoom reset)";
    "Cmd+Shift+3" = "Screenshot of the screen";
    "Cmd+Shift+4" = "Screenshot of a region";
    "Cmd+Shift+5" = "Screenshot and recording toolbar";
    "Cmd+S" = "Save";
    "Cmd+Shift+S" = "Save As or Duplicate";
    "Cmd+Shift+=" = "Zoom in (some apps)";
    "Cmd+L" = "Address bar (browsers)";
    "Cmd+M" = "Minimize window";
    "Cmd+T" = "New tab";
    "Cmd+/" = "Toggle comment (editors)";
    "Cmd+D" = "Bookmark (browsers), Duplicate (Finder)";
    "Cmd+W" = "Close window or tab";
    "Cmd+H" = "Hide app";
    "Cmd+Tab" = "App switcher";
    "Cmd+Space" = "Spotlight";
    "Cmd+`" = "Next window of the app";
    "Cmd+N" = "New window";
    "Cmd+P" = "Print";
    "Cmd+Z" = "Undo";
    "Cmd+X" = "Cut";
    "Cmd+A" = "Select all";
    "Cmd+Shift+/" = "Search the Help menu";
    "Cmd+Shift+V" = "Paste and match style";
    "Ctrl+Cmd+Q" = "Lock screen";
  } // lib.listToAttrs (map (n: lib.nameValuePair "Cmd+${n}" "Tab ${n} (browsers, terminals)") (map toString (lib.range 1 9)));

  pretty = chord:
    let
      p = parse chord;
      modName = { CTRL = "Ctrl"; SUPER = "Cmd"; CMD = "Cmd"; ALT = "Opt"; SHIFT = "Shift"; };
      order = [ "CTRL" "SUPER" "CMD" "ALT" "SHIFT" ];
      keyName = {
        slash = "/"; minus = "-"; equal = "="; space = "Space";
        left = "Left"; right = "Right"; up = "Up"; down = "Down";
        "mouse:272" = "left drag"; "mouse:273" = "right drag"; mouse_down = "scroll down"; mouse_up = "scroll up";
      }.${p.key} or (if builtins.match "[a-z]" p.key != null then lib.toUpper p.key else p.key);
    in
    lib.concatStringsSep "+" (map (m: modName.${m}) (lib.filter (m: lib.elem m p.mods) order) ++ [ keyName ]);
  physical = b: pretty b.hypr;
  isLetter = key: builtins.match "[A-Za-z]" key != null;
  original = b:
    let p = parse b.hypr; others = lib.remove "SUPER" p.mods; in
    if isLetter p.key && lib.all (m: m == "SHIFT") others
    then "Ctrl${lib.concatMapStrings (_: "+Shift") others}+${p.key} in GUI apps, or right Cmd"
    else "right Cmd";

  takenChords = map physical taken;

  category = b: lib.head (lib.splitString ": " b.desc);
  action = b: b.macAction or (lib.concatStringsSep ": " (lib.tail (lib.splitString ": " b.desc)));
  onMac = b:
    if b ? unsupported then "not on macOS: ${b.unsupported}"
    else if b ? mac && !(b ? hypr || b ? linux) then (if b.mac ? does then "left to macOS: ${b.mac.does}" else "macOS only")
    else if b ? onMac then b.onMac
    else if b ? mac then pretty b.mac.chord + lib.optionalString (appleKeys ? ${(parse b.mac.chord).key}) ", the ${appleKeys.${(parse b.mac.chord).key}.label} key"
    else "";
  row = b: "| ${pretty (b.hypr or b.linux or b.mac.chord)} | ${action b} | ${onMac b} |";

  cheatsheet = "# Keys\n\n" + ''
    Super is the left Cmd key. Right Cmd stays a plain Cmd. Caps Lock is a second Shift key. Ctrl+letter does what Cmd+letter does on a stock Mac, except in kitty, Terminal, WezTerm and Ghostty.
    ${lib.concatStrings (lib.mapAttrsToList
      (name: binds: "\n## ${name}\n\n| Keys | Action | On macOS |\n| --- | --- | --- |\n${lib.concatMapStrings (b: row b + "\n") binds}")
      (lib.groupBy category keymap))}
    ## Chords taken from macOS and apps

    Hammerspoon catches these on the left Cmd key before any app sees them. In a password field macOS pauses it, so there left Cmd is a plain Cmd and Ctrl is a plain Ctrl.

    | Left Cmd chord | Usually | Now | The original is on |
    | --- | --- | --- | --- |
    ${lib.concatMapStrings
      (b: "| ${physical b} | ${usual.${physical b} or "nothing common"} | ${action b} | ${original b} |\n")
      taken}
    ## Left alone

    | Chord | Does |
    | --- | --- |
    ${lib.concatMapStrings (c: "| ${c} | ${usual.${c}} |\n")
      (lib.filter (c: !(lib.elem c takenChords)) (lib.attrNames usual))}
    ## Ctrl outside terminals

    Ctrl+letter and Ctrl+Shift+letter become Cmd+letter in every app but the terminals above, so the Cocoa text keys (Ctrl+A, Ctrl+E, Ctrl+K and the rest) only work in terminals. Ctrl with Opt, Cmd or Fn is left alone, so Ctrl+Cmd+Q still locks the screen and Fn+Ctrl+F still fills it.

    Hammerspoon also catches these everywhere, so no app receives them:

    ${lib.concatMapStrings (b: "- ${pretty b.hypr}: ${action b}\n") direct}
    ## Remote screens

    While Screen Sharing is in front, left Cmd and Ctrl belong to the computer it shows: none of the left Cmd chords and mouse drags above act on the Mac, and Ctrl stays Ctrl. The Apple keys of the function row still act on the Mac. Click another window to get the Mac's shortcuts back.

    ## Desktops

    Cmd+1 to Cmd+9 go to a desktop that exists. Add desktops with the plus button in Mission Control. A desktop key with no desktop behind it does nothing.
    '';

  fnCase = b:
    let rule = fnRule b; in
    { name = b.mac.chord; key = (parse b.mac.chord).key; cmd = lib.elem "cmd" rule.mods; shift = lib.elem "shift" rule.mods; ctrl = lib.elem "ctrl" rule.mods; alt = lib.elem "alt" rule.mods; what = lib.head (lib.attrNames (fnAction b)); arg = lib.head (lib.attrValues (fnAction b)); } // onRelease b;

  chordCase = b:
    let rule = chordRule b; what = lib.head (lib.attrNames b.does); in
    { name = b.hypr; inherit (rule) key; inherit what; arg = rule.${what}; }
    // lib.genAttrs [ "cmd" "ctrl" "alt" "shift" ] (mod: lib.elem mod rule.mods);

  cases.fn = map fnCase onAppleKey ++ map chordCase direct;
  cases.userKeyMapping = userKeyMapping;
  cases.super = map chordCase taken;
in
{
  inherit remap cheatsheet cases userKeyMapping;

  hyprLines = lib.concatMapStrings (b: "${b.hypr}\t${b.desc}\n") (lib.filter (b: b ? hypr) keymap);
}
