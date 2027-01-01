{
  name = "Tiling window manager";
  description = "Hyprland with the hypr-DE preset under uwsm, personal layer in hypr/local.lua.";
  platforms = [ "linux" ];

  fragments = [ "hypr/local.lua" "hypr/autostart" ];

  linux.home = { config, lib, pkgs, machine, ... }: {
    dotfiles.fragments."hypr/local.lua" = builtins.readFile ./local-core.lua;

    dotfiles.mutable.".config/hypr/local.lua" = {
      strategy = "overwrite";
      text = ''
        ${config.dotfiles.fragments."hypr/local.lua"}
        hl.on("hyprland.start", function()
            local splash = io.open("/usr/bin/desktop-boot-login-splash", "r")
            if splash then
                splash:close()
                hl.exec_cmd("/usr/bin/desktop-boot-login-splash")
            end
        ${config.dotfiles.fragments."hypr/autostart" or ""}
        end)
      '';
    };

    xdg.configFile."wofi/change-default-audio-device.js".source = "${./audio-menu}/change-default-audio-device.js";
    xdg.configFile."wofi/audio-devices.js".source = "${./audio-menu}/audio-devices.js";

    dotfiles.mutable.".config/hypr/power.conf" = { strategy = "overwrite"; source = ./power.conf; };

    xdg.configFile."uwsm/env".text = ''
      export SSH_AUTH_SOCK="''${XDG_RUNTIME_DIR}/ssh-agent.socket"
    '';
    home.file.".bashrc.d/05-uwsm-env.bashrc" = lib.mkIf (lib.elem "bash" machine.enabled) { source = ./05-uwsm-env.bashrc; };

    xdg.configFile."xdg-desktop-portal/hyprland-portals.conf".source = ./hyprland-portals.conf;
    xdg.configFile."systemd/user/xdg-desktop-portal-hyprland.service.d/file-limit.conf".text = ''
      [Service]
      LimitNOFILE=524288
    '';
    xdg.configFile."electron-flags.conf".source = ./electron-flags.conf;

    systemd.user.services.xdg-desktop-portal-login = {
      Unit = {
        Description = "Restart a portal that started before login, so that it finds Hyprland";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "/usr/bin/env systemctl --user try-restart xdg-desktop-portal.service";
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    xdg.configFile."hypr-de/xwayland-primary" = lib.mkIf (machine.private ? xwaylandPrimary) {
      text = "${machine.private.xwaylandPrimary}\n";
    };

    home.packages = [ pkgs.hyprls ];

    home.activation.hyprDeSetup = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      stamp="''${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/hypr-de-setup"
      if [[ ! -v DRY_RUN ]] && [[ -x /usr/bin/hypr-de-setup ]]; then
        want=$(sha256sum /usr/bin/hypr-de-setup | cut -d' ' -f1)
        if [[ "$(cat "$stamp" 2>/dev/null)" != "$want" ]]; then
          if /usr/bin/hypr-de-setup; then
            mkdir -p "$(dirname "$stamp")" && echo "$want" > "$stamp"
          else
            warnEcho "hypr-de-setup failed. Run it from the desktop session to enable the bar, notifications and idle units."
          fi
        fi
      fi
    '';
  };

  linux.root = { inputs, lib, ... }:
    let
      pins = import ./pins.nix { inherit lib; };
      approved = "c108ed94f59640d324ffe2a1c29cb64ed4c44913b950a5b4c16f52ccd4a91e67";
    in
    {
      repositories = pins.approved approved (pins.parse (builtins.readFile "${inputs.hypr-de}/get-hypr-de.sh"));
      packages = {
        arch = [ "hypr-de" "hyprstate" "uwsm" "wofi" "nodejs" ];
        fedora = [ "hypr-de" "hyprstate" "uwsm" "wofi" "nodejs" ];
      };
    };

  checks = { pkgs, lib, ... }: {
    window-manager-pins = import ./pins-check.nix { inherit lib pkgs; };
  };
}
