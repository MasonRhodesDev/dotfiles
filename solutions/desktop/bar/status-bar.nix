{
  name = "Status bar";
  description = "waybar with workspace buttons. A Mac keeps its own menu bar.";
  platforms = [ "linux" ];
  requires = [ "window-manager" ];

  linux.root.packages = {
    arch = [ "waybar" "waybar-workspace-buttons" ];
    fedora = [ "waybar" "waybar-workspace-buttons" ];
  };
}
