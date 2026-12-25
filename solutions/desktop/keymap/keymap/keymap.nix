let
  desktops = import ./desktops.nix;
  shell = command: { run = command; };
  call = name: args: { call = [ name ] ++ args; };
  press = key: flags: { press = { inherit key flags; }; };
  leftCmd = 1048584;

  bind = hypr: desc: does: { inherit hypr desc does; };
  bindAs = hypr: desc: macAction: does: { inherit hypr desc macAction does; };
  skip = hypr: desc: unsupported: { inherit hypr desc unsupported; };
  mouse = hypr: desc: onMac: { inherit hypr desc onMac; };
  fnKey = hypr: desc: chord: run: { inherit hypr desc; mac = { inherit chord run; }; };
  macKey = chord: desc: run: { inherit desc; mac = { inherit chord run; }; };
  macPress = chord: desc: does: { inherit desc; mac = { inherit chord; } // does; };
  stock = chord: desc: does: { inherit desc; mac = { inherit chord does; }; };
  workspaces = builtins.genList (i: toString (i + 1)) 9;
  half = { left = "left"; right = "right"; up = "top"; down = "bottom"; };
  directions = [ "left" "right" "up" "down" ];
  media = "macOS handles media and brightness keys itself";

  backlight = step: "osascript -l JavaScript ~/.hammerspoon/keyboard-backlight.js ${step}";
  snip = ''d=~/Pictures/Screenshots; mkdir -p "$d"; f="$d/Screenshot $(date '+%Y-%m-%d %H.%M.%S').png"; screencapture -i "$f" && [ -s "$f" ] && open -a Preview "$f"'';

  noTiling = "macOS windows float, so left Cmd keeps its usual job here";
  noScratchpad = "macOS has no scratchpad";
  noZones = "macOS desktops have no zones";
  noMove = "macOS has no supported way to send a window to another desktop from a key; drag it there in Mission Control";
in
[
  (bind "SUPER + Q" "Apps: Terminal" (shell "open -na kitty"))
  (bindAs "SUPER + C" "Windows: Close window" "Quit app (in Finder and Tailscale, close the window)" (call "quit" [ ]))
  (bind "SUPER + E" "Apps: File manager" (shell "open -a Finder"))
  (skip "SUPER + V" "Windows: Toggle floating" noTiling)
  (skip "SUPER + SHIFT + V" "Windows: Pin (show on all workspaces)" "macOS cannot pin a window from a key")
  (bindAs "SUPER + R" "Apps: App launcher" "App launcher (Spotlight)" (press "space" leftCmd))
  (skip "SUPER + P" "Windows: Pseudo-tile" noTiling)
  (skip "SUPER + J" "Windows: Toggle split direction" noTiling)
  (bindAs "SUPER + F" "Windows: Fullscreen" "Fill the screen, and again to put the window back" (call "fill" [ ]))
]
++ map (d: bind "SUPER + ${d}" "Focus: Focus ${d}" (call "focus" [ d ])) directions
++ [
  (bind "CTRL + ALT + SHIFT + h" "Focus: Focus left (vim)" (call "focus" [ "left" ]))
  (bind "CTRL + ALT + SHIFT + j" "Focus: Focus down (vim)" (call "focus" [ "down" ]))
  (bind "CTRL + ALT + SHIFT + k" "Focus: Focus up (vim)" (call "focus" [ "up" ]))
  (bind "CTRL + ALT + SHIFT + l" "Focus: Focus right (vim)" (call "focus" [ "right" ]))
]
++ map (d: bindAs "SUPER + SHIFT + ${d}" "Windows: Move window ${d}" "Tile window to the ${half.${d}} half" (call "tile" [ d ])) directions
++ map (n: bindAs "SUPER + ${n}" "Workspaces: Go to workspace ${n}" "Go to desktop ${n}" (press n desktops.leftHandModifiers)) workspaces
++ map (n: skip "SUPER + SHIFT + ${n}" "Workspaces: Move window to workspace ${n}" noMove) workspaces
++ [
  (skip "SUPER + 0" "Workspaces: Toggle scratchpad" noScratchpad)
  (skip "SUPER + SHIFT + 0" "Workspaces: Move window to workspace 10" noMove)
  (skip "SUPER + S" "Workspaces: Toggle scratchpad" noScratchpad)
  (skip "SUPER + SHIFT + S" "Workspaces: Move window to scratchpad" noScratchpad)
  (skip "SUPER + ALT + S" "Workspaces: Toggle zone" noZones)
  (skip "SUPER + ALT + SHIFT + S" "Workspaces: Move window to zone" noZones)
  (skip "SUPER + CTRL + ALT + S" "Workspaces: Move window to zone (silent)" noZones)
  (skip "SUPER + SHIFT + minus" "Workspaces: Move workspace to previous monitor" "macOS desktops stay on their monitor")
  (skip "SUPER + SHIFT + equal" "Workspaces: Move workspace to next monitor" "macOS desktops stay on their monitor")
  (skip "SUPER + mouse_down" "Workspaces: Next workspace (scroll)" "left Cmd+scroll stays with the app")
  (skip "SUPER + mouse_up" "Workspaces: Previous workspace (scroll)" "left Cmd+scroll stays with the app")
  (fnKey "Print" "Screenshots: Region screenshot + annotate" "F3" snip)
  (fnKey "SHIFT + Print" "Screenshots: Screen recording" "SHIFT + F3" "open -a Screenshot")
  (bind "SUPER + L" "System: Lock screen" (shell "pmset displaysleepnow"))
  (bind "SUPER + M" "System: Power menu" (shell "osascript -e 'tell application \"loginwindow\" to «event aevtrsdn»'"))
  (bind "SUPER + T" "System: Toggle light/dark theme" (shell "osascript -e 'tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode'"))
  (skip "SUPER + N" "System: Notification center" "Notification Center has no command to open it")
  (bind "SUPER + slash" "Help: Welcome and keybinds" (shell "open -e ~/.config/keymap/cheatsheet.md"))
  (skip "SUPER + SHIFT + slash" "Help: Search keybinds" "the cheatsheet is one page")
  (bind "SUPER + D" "System: Clear clipboard (drag-and-drop prep)" (shell "pbcopy < /dev/null"))
  (skip "ALT + Tab" "Windows: Cycle floating windows" "Cmd+Tab and Cmd+` switch apps and windows")
  (skip "SHIFT + XF86AudioPlay" "System: Audio patchbay" "no patchbay on macOS")
  (skip "XF86AudioPlay" "Media: Play/pause" media)
  (skip "XF86AudioStop" "Media: Stop" media)
  (skip "XF86AudioMute" "Media: Mute" media)
  (skip "XF86AudioNext" "Media: Next track" media)
  (skip "XF86AudioPrev" "Media: Previous track" media)
  (skip "XF86AudioRaiseVolume" "Media: Volume up" media)
  (skip "XF86AudioLowerVolume" "Media: Volume down" media)
  (skip "XF86MonBrightnessUp" "Media: Brightness up" media)
  (skip "XF86MonBrightnessDown" "Media: Brightness down" media)
  (mouse "SUPER + mouse:272" "Windows: Drag window (mouse)" "anywhere in the window; a click without a drag reaches the app")
  (mouse "SUPER + mouse:273" "Windows: Resize window (mouse)" "from the nearest corner; a click without a drag reaches the app")
  (macPress "F4" "Apps: App launcher (Spotlight key)" (press "space" leftCmd))
  (macKey "CMD + F1" "System: Keyboard backlight down" (backlight "-0.0625"))
  (macKey "CMD + F2" "System: Keyboard backlight up" (backlight "0.0625"))
  (stock "F5" "System: Dictation" "macOS dictation")
  (stock "F6" "System: Do Not Disturb" "macOS toggles Do Not Disturb")
]
