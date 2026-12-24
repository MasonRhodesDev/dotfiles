{ lib }:
let
  inherit ((import ./generate.nix { inherit lib; })) remap;
  desktops = import ./desktops.nix;
  defaults = lib.importJSON ./macos-hotkeys.json;
  configured = ((import ../../macos/macos-defaults.nix).darwin.system {
    inherit lib;
    config = { };
  }).system.defaults.CustomUserPreferences."com.apple.symbolichotkeys".AppleSymbolicHotKeys;

  command = 1048576;
  shift = 131072;
  modifiersOf = flags: builtins.bitAnd flags 16711680;

  keyCodes = desktops.keyCodes // {
    space = 49;
    a = 0; b = 11; c = 8; d = 2; e = 14; f = 3; g = 5; h = 4; i = 34; j = 38; k = 40; l = 37; m = 46;
    n = 45; o = 31; p = 35; q = 12; r = 15; s = 1; t = 17; u = 32; v = 9; w = 13; x = 7; y = 16; z = 6;
  };

  meantByCtrlToCmd = {
    "233" = "Ctrl+M minimizes the window, as Cmd+M does";
    "157" = "Apple does not name it, and Ctrl+Shift+F is Cmd+Shift+F for the app";
  };

  named = lib.listToAttrs (map (d: lib.nameValuePair (toString d.id) d.name) defaults);
  untouched = lib.filter (d: !(configured ? ${toString d.id})) defaults;
  ours = lib.mapAttrsToList
    (id: h: {
      inherit id;
      key = lib.elemAt h.value.parameters 1;
      modifiers = lib.elemAt h.value.parameters 2;
    })
    (lib.filterAttrs (_: h: h.enabled) configured);
  active = map (d: { id = toString d.id; inherit (d) key modifiers; }) untouched ++ ours;

  hotkeysOn = sent: lib.filter (h: h.key == sent.key && h.modifiers == sent.modifiers) active;
  show = h: "${toString h.id} (${if named.${h.id} or null == null then "unnamed by Apple" else named.${h.id}})";

  pressed = map
    (rule: {
      name = rule.desc;
      key = keyCodes.${rule.press.key};
      modifiers = modifiersOf rule.press.flags;
    })
    (lib.filter (rule: rule ? press) (remap.super ++ remap.fn));

  rewritten = lib.concatMap
    (letter: [
      { name = "Ctrl+${lib.toUpper letter}"; key = keyCodes.${letter}; modifiers = command; }
      { name = "Ctrl+Shift+${lib.toUpper letter}"; key = keyCodes.${letter}; modifiers = command + shift; }
    ])
    (lib.stringToCharacters remap.ctrlToCmd);

  pressFailures = lib.concatMap
    (sent:
      let
        clashes = lib.filter (h: !(lib.elem h ours)) (hotkeysOn sent);
        wanted = lib.length (lib.filter (h: lib.elem h ours) (hotkeysOn sent));
      in
      map (h: "${sent.name} also triggers macOS hotkey ${show h}. Turn it off in macos-defaults.nix or send another combination.") clashes
      ++ lib.optional (wanted != 1) "${sent.name} reaches ${toString wanted} hotkeys that macos-defaults.nix turns on, not 1.")
    pressed;

  rewriteFailures = lib.concatMap
    (sent: map (h: "${sent.name} triggers macOS hotkey ${show h}, which nothing says is meant.")
      (lib.filter (h: !(meantByCtrlToCmd ? ${h.id})) (hotkeysOn sent)))
    rewritten;
in
{
  failures = pressFailures ++ rewriteFailures;
  compared = "${toString (lib.length (pressed ++ rewritten))} combinations against ${toString (lib.length active)} active macOS hotkeys";
}
