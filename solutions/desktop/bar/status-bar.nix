let
  height = 40;
  islandHeight = 28;
  workspaces = map toString (builtins.genList (i: i + 1) 10) ++ [ "S" ];
in
{
  name = "Status bar";
  description = "Linux: waybar with workspace buttons. darwin: SketchyBar in place of the hidden menu bar, laid out like hypr-DE's waybar: a transparent bar with three rounded, slightly translucent islands. AeroSpace workspaces with a pill on the focused one sit on the left, the front app in the center, and a keep-awake toggle, volume, battery and clock on the right, in SF Pro and SF Symbols with colors that follow light and dark mode.";
  platforms = [ "linux" "darwin" ];
  requires = [ "window-manager" ];

  linux.root.packages = {
    arch = [ "waybar" "waybar-workspace-buttons" ];
    fedora = [ "waybar" "waybar-workspace-buttons" ];
  };

  darwin.home = { config, lib, pkgs, osConfig, ... }:
    let
      aerospace = "${osConfig.homebrew.prefix}/bin/aerospace";
      sketchybar = "${config.programs.sketchybar.finalPackage}/bin/sketchybar";

      palette = pkgs.writeText "sketchybar-palette" ''
        if [ "$(/usr/bin/defaults read -g AppleInterfaceStyle 2>/dev/null)" = Dark ]; then
          island=0xe6161616 text=0xf2ffffff muted=0x8cffffff pill=0x33ffffff
        else
          island=0xe6f2f2f2 text=0xe6000000 muted=0x80000000 pill=0x1f000000
        fi
      '';
      theme = pkgs.writeShellScript "sketchybar-theme" ''
        . ${palette}
        ${sketchybar} --set '/.*/' icon.color=$text label.color=$text \
          --set '/space\..*/' background.color=$pill \
          --set '/island\..*/' background.color=$island
        ${sketchybar} --trigger aerospace_workspace_change --trigger caffeine_refresh
      '';
      spaces = pkgs.writeShellScript "sketchybar-spaces" ''
        . ${palette}
        focused=''${FOCUSED_WORKSPACE:-$(${aerospace} list-workspaces --focused)}
        occupied=" $(${aerospace} list-workspaces --monitor all --empty no | tr '\n' ' ') "
        args=()
        for sid in ${lib.concatStringsSep " " workspaces}; do
          if [ "$sid" = "$focused" ]; then
            args+=(--set "space.$sid" drawing=on background.drawing=on label.color=$text)
          elif [ "''${occupied#* $sid }" != "$occupied" ]; then
            args+=(--set "space.$sid" drawing=on background.drawing=off label.color=$muted)
          else
            args+=(--set "space.$sid" drawing=off)
          fi
        done
        ${sketchybar} "''${args[@]}"
      '';
      frontApp = pkgs.writeShellScript "sketchybar-front-app" ''
        case $SENDER in
          front_app_switched) ${sketchybar} --set "$NAME" label="$INFO" ;;
          mouse.clicked)
            ${sketchybar} --bar hidden=on
            (sleep 8; ${sketchybar} --bar hidden=off) > /dev/null 2>&1 &
            ;;
        esac
      '';
      volume = pkgs.writeShellScript "sketchybar-volume" ''
        settings=$(/usr/bin/osascript -e 'get volume settings')
        vol=''${INFO:-$(printf '%s' "$settings" | sed -E 's/^output volume:([0-9]+).*/\1/')}
        case $settings in *"output muted:true"*) vol=0 ;; esac
        if [ "$vol" -eq 0 ]; then icon=􀊣
        elif [ "$vol" -ge 66 ]; then icon=􀊩
        elif [ "$vol" -ge 33 ]; then icon=􀊧
        else icon=􀊥; fi
        ${sketchybar} --set "$NAME" icon="$icon"
      '';
      battery = pkgs.writeShellScript "sketchybar-battery" ''
        info=$(/usr/bin/pmset -g batt)
        pct=$(printf '%s' "$info" | grep -Eo '[0-9]+%' | head -1 | tr -d %)
        [ -n "$pct" ] || exit 0
        if [ "$pct" -ge 88 ]; then icon=􀛨
        elif [ "$pct" -ge 63 ]; then icon=􀺸
        elif [ "$pct" -ge 38 ]; then icon=􀺶
        elif [ "$pct" -ge 13 ]; then icon=􀛩
        else icon=􀛪; fi
        case $info in *"AC Power"*) icon=􀢋 ;; esac
        ${sketchybar} --set "$NAME" icon="$icon" label="$pct%"
      '';
      caffeine = pkgs.writeShellScript "sketchybar-caffeine" ''
        . ${palette}
        awake() { /usr/bin/pgrep -fxq "/usr/bin/caffeinate -di"; }
        if [ "$SENDER" = mouse.clicked ]; then
          if awake; then /usr/bin/pkill -fx "/usr/bin/caffeinate -di"
          else /usr/bin/nohup /usr/bin/caffeinate -di > /dev/null 2>&1 &
          fi
          sleep 0.2
        fi
        if awake; then
          ${sketchybar} --set "$NAME" icon=􀸙 icon.color=$text
        else
          ${sketchybar} --set "$NAME" icon=􀸘 icon.color=$muted
        fi
      '';
    in
    {
      programs.sketchybar = {
        enable = true;
        config = ''
          . ${palette}
          sketchybar --bar position=top height=${toString height} color=0x00000000 blur_radius=0 \
            shadow=off sticky=on topmost=on padding_left=5 padding_right=5 font_smoothing=on

          sketchybar --default \
            icon.drawing=on icon.font="SF Pro:Regular:14.0" icon.color=$text \
            label.drawing=on label.font="SF Pro:Medium:13.0" label.color=$text \
            padding_left=0 padding_right=0 icon.padding_left=0 icon.padding_right=0 \
            label.padding_left=0 label.padding_right=0 \
            background.color=$pill background.corner_radius=6 background.height=22 background.drawing=off

          sketchybar --add event aerospace_workspace_change \
            --add event theme_change AppleInterfaceThemeChangedNotification \
            --add event caffeine_refresh
          sketchybar --add item theme left --set theme drawing=off script="${theme}" --subscribe theme theme_change
          ${lib.concatMapStrings (sid: ''
            sketchybar --add item space.${sid} left \
              --set space.${sid} label=${sid} width=28 align=center label.font="SF Pro:Semibold:13.0" padding_left=3 padding_right=3 \
                click_script="${aerospace} workspace ${sid}"
          '') workspaces}
          sketchybar --add item spaces left --set spaces drawing=off script="${spaces}" \
            --subscribe spaces aerospace_workspace_change
          sketchybar --add item front_app center \
            --subscribe front_app front_app_switched mouse.clicked \
            --set front_app padding_left=10 padding_right=10 label.font="SF Pro:Semibold:13.0" script="${frontApp}"

          sketchybar --add item clock right --set clock update_freq=15 padding_left=14 padding_right=10 \
            script='sketchybar --set $NAME label="$(date "+%a %b %-d  %-I:%M %p")"'
          sketchybar --add item battery right --subscribe battery power_source_change system_woke \
            --set battery update_freq=120 padding_left=14 icon.padding_right=5 script="${battery}"
          sketchybar --add item volume right --subscribe volume volume_change --set volume padding_left=14 script="${volume}"
          sketchybar --add item caffeine right --subscribe caffeine mouse.clicked system_woke caffeine_refresh \
            --set caffeine update_freq=60 padding_left=10 script="${caffeine}"

          sketchybar --add bracket island.left '/space\..*/' \
            --add bracket island.center front_app \
            --add bracket island.right caffeine volume battery clock \
            --set '/island\..*/' background.drawing=on background.color=$island \
              background.corner_radius=8 background.height=${toString islandHeight}

          sketchybar --update
        '';
      };

      home.activation.sketchybarReload = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
        if [[ ! -v DRY_RUN ]]; then ${sketchybar} --reload 2>/dev/null || true; fi
      '';

      programs.aerospace.settings = {
        exec-on-workspace-change = [
          "/bin/bash"
          "-c"
          "${sketchybar} --trigger aerospace_workspace_change FOCUSED_WORKSPACE=$AEROSPACE_FOCUSED_WORKSPACE"
        ];
        gaps.outer.top = height + 5;
      };
    };

  darwin.system = {
    system.defaults.NSGlobalDomain._HIHideMenuBar = true;
    homebrew.casks = [ "sf-symbols" ];
  };
}
