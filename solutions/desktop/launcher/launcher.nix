{
  name = "Launcher";
  description = "fuzzel, bound to SUPER+R by hypr-DE; the first switch sets hyprlauncher's config aside. A Mac uses Spotlight.";
  platforms = [ "linux" ];
  requires = [ "window-manager" ];

  linux.root.packages = {
    arch = [ "fuzzel" ];
    fedora = [ "fuzzel" ];
  };
}
