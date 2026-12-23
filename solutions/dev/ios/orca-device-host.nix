{
  name = "Orca device host";
  description = "Lets an Orca server started on this Mac over SSH open its iOS Simulators. That server ships without serve-sim and looks for it on a PATH that has ~/.local/bin, so this runs the copy inside the installed Orca app. The orca solution installs that app on a Mac with a GUI, and this installs it where the orca solution is not enabled.";
  platforms = [ "darwin" ];
  requires = [ "xcode" ];

  darwin.system = { lib, machine, ... }:
    lib.mkIf (!lib.elem "orca" machine.enabled) (import ../../agents/harnesses/_orca-app.nix);

  darwin.home = { pkgs, ... }: {
    home.file.".local/bin/serve-sim".source = pkgs.writeShellScript "serve-sim" ''
      exec ${pkgs.nodejs}/bin/node /Applications/Orca.app/Contents/Resources/node_modules/serve-sim/dist/serve-sim.js "$@"
    '';
  };
}
