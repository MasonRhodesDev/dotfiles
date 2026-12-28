{
  name = "WirePlumber";
  description = "Soft-mixer policy: software volume on the outputs whose hardware mixer is too coarse. The default microphone follows the default output when that device has one.";
  platforms = [ "linux" ];

  linux.home = { lib, machine, ... }: {
    xdg.configFile."wireplumber/wireplumber.conf.d/51-soft-mixer.conf" = lib.mkIf (machine.private ? softMixerNodes) {
      text = import ./soft-mixer.nix machine.private.softMixerNodes;
    };

    systemd.user.services.mic-follows-output = lib.mkIf (!machine.traits.headless) {
      Unit = {
        Description = "Move the default microphone with the default output";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session.target" "wireplumber.service" ];
      };
      Service = {
        ExecStart = "/usr/bin/wpexec ${./mic-follows-output.lua}";
        Restart = "always";
        RestartSec = 2;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };
  };

  linux.root.packages = {
    arch = [ "wireplumber" ];
    fedora = [ "wireplumber" ];
  };
}
