{
  name = "Orca";
  description = "Orca, the IDE that runs coding agents across terminals and worktrees, as the cask from its own Homebrew tap.";
  platforms = [ "darwin" ];
  when.headless = false;

  darwin.system = {
    homebrew.taps = [ "stablyai/orca" ];
    homebrew.casks = [ "stablyai/orca/orca" ];
  };
}
