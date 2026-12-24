{ lib, pkgs }:
let
  app = "/Applications/Hammerspoon.app";
  secondsToWait = 60;
  control = pkgs.writeShellScript "hammerspoon-control" ''
    export PATH=${lib.makeBinPath [ pkgs.coreutils ]}:/usr/bin:/bin:/usr/libexec HAMMERSPOON_APP=${app}
    exec ${pkgs.runtimeShell} ${./hammerspoon-control.sh} "$1"
  '';
in
rec {
  preferences = {
    MJShowDockIconKey = false;
    MJShowMenuIconKey = false;
    HSUploadCrashData = false;
    SUEnableAutomaticChecks = false;
  };

  startUnlessDialog = ''/usr/bin/osascript -l JavaScript "$1" "$2"; [ $? -ne 75 ] || exit 75; exec "$3"'';
  command = [ "/bin/sh" "-c" startUnlessDialog "sh" "${./hammerspoon-wait.js}" (toString secondsToWait) "${app}/Contents/MacOS/Hammerspoon" ];
  environment.HAMMERSPOON_PREFERENCES = builtins.hashString "sha256" (builtins.toJSON preferences);

  reload = "${control} reload";
  check = "${control} check";
}
