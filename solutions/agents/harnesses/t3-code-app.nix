{
  name = "T3 Code app";
  description = "The T3 Code desktop app, a GUI for coding agents, as a cask.";
  platforms = [ "darwin" ];
  when.headless = false;

  darwin.system.homebrew.casks = [ "t3-code" ];
}
