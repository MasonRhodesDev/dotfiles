{
  name = "OOM policy";
  description = "When one program in a systemd user scope or service is killed for memory, only that program ends and the rest of the unit keeps running. A unit that sets its own OOMPolicy keeps it.";
  platforms = [ "linux" ];

  linux.home.systemd.user.settings.Manager.DefaultOOMPolicy = "continue";
}
