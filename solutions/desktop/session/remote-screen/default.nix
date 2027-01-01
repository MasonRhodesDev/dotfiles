let
  program = "/usr/local/libexec/dotfiles-remote-screen-config";
  root = { lib, machine, ... }:
    let
      settings = machine.private.remoteScreen or null;
      inherit (settings) address clients monitor;
      port = toString (settings.port or 5900);
      interface = settings.interface or "tailscale0";
      desktop = settings.desktop or { inherit (monitor) width height; };
      appleKeys = settings.appleKeys or false;
      template = lib.generators.toINI { } {
        reframe = {
          card = "";
          inherit (monitor) connector;
          rotation = 0;
          desktop-width = desktop.width;
          desktop-height = desktop.height;
          monitor-x = monitor.x or 0;
          monitor-y = monitor.y or 0;
          default-width = monitor.width;
          default-height = monitor.height;
          resize = false;
          share = false;
          cursor = true;
          wakeup = true;
          wakeup-device = "keyboard";
          damage = "cpu";
          fps = 30;
        };
        xkb = {
          rules = lib.optionalString appleKeys "remote-screen";
          model = "";
          layout = settings.layout or "us";
          variant = "";
          options = "lv3:lsgt_switch" + lib.optionalString appleKeys ",remote-screen:apple";
        };
        vnc = {
          ip = "127.0.0.1";
          inherit port;
          password = "";
          backend = "libvncserver";
        };
      };
      reload = builtins.readFile ./reload;
      unit = text: { inherit text reload; };
    in
    if settings == null then { }
    else if clients == [ ] then throw "private.remoteScreen.clients is empty, so no machine could open the remote screen"
    else {
      distros = [ "arch" ];
      packages.arch = [ "reframe" ];
      files = {
        "/etc/reframe/remote-screen.template" = unit template;
        ${program} = {
          text = builtins.readFile ./write-config;
          mode = "0755";
        };
        "/etc/systemd/system/reframe-server@remote-screen.service.d/config.conf" = unit ''
          [Service]
          ExecStartPre=+${program} ${builtins.hashString "sha256" template}
          ExecStartPre=/usr/bin/grep -qxF ip=127.0.0.1 /etc/reframe/remote-screen.conf
          ExecStartPre=/usr/bin/grep -q ^password=. /etc/reframe/remote-screen.conf
        '';
        "/etc/systemd/system/reframe-streamer@remote-screen.service.d/uinput.conf" = unit ''
          [Service]
          CapabilityBoundingSet=CAP_SYS_ADMIN CAP_SYS_PTRACE CAP_DAC_OVERRIDE
        '';
        "/etc/systemd/system/remote-screen.socket" = unit ''
          [Unit]
          Description=Remote screen for the machines that may open it

          [Socket]
          ListenStream=${address}:${port}
          FreeBind=yes
          BindToDevice=${interface}
          IPAddressDeny=any
          IPAddressAllow=${toString clients}

          [Install]
          WantedBy=sys-subsystem-net-devices-${interface}.device
        '';
        "/etc/systemd/system/remote-screen.service" = unit ''
          [Unit]
          Description=Pass the remote screen port to ReFrame on loopback
          Requires=remote-screen.socket
          After=remote-screen.socket reframe-server@remote-screen.service

          [Service]
          ExecStart=/usr/lib/systemd/systemd-socket-proxyd 127.0.0.1:${port}
          DynamicUser=yes
          ProtectSystem=strict
          ProtectHome=yes
          NoNewPrivileges=yes
        '';
      } // lib.optionalAttrs appleKeys {
        "/etc/xkb/rules/remote-screen" = unit ''
          ! include %S/evdev

          ! option = symbols
            remote-screen:apple = +remote-screen(apple)
        '';
        "/etc/xkb/symbols/remote-screen" = unit ''
          partial modifier_keys
          xkb_symbols "apple" {
              key <LALT> {[ Meta_L ]};
              key <LWIN> {[ Alt_L ]};
          };
        '';
      };
      units = [ "reframe@remote-screen.socket" "reframe-server@remote-screen.service" ];
      script = ''
        [ -e "''${DOTFILES_ROOT_PREFIX:-}/etc/reframe/remote-screen.conf" ] || systemctl restart reframe-server@remote-screen.service
        systemctl enable --now remote-screen.socket
      '';
    };
in
{
  name = "Remote screen";
  description = "Arch: the VNC server ReFrame, which shows the login screen and the lock screen too. It listens on loopback, and a socket on one network interface passes on the listed machines only. Inert without private.remoteScreen.";
  platforms = [ "linux" ];

  linux.root = root;

  linux.home = { lib, machine, ... }: lib.mkIf (machine.private ? remoteScreen) {
    xdg.configFile."autostart/reframe-session.desktop".text = ''
      [Desktop Entry]
      Type=Application
      Name=ReFrame session
      Hidden=true
    '';
  };

  checks = { pkgs, evalHome, ... }: {
    remote-screen = import ./check.nix { inherit pkgs evalHome root; };
  };
}
