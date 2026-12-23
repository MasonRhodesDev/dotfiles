{ dot, lib, pkgs, stub }:
let
  identity = import ../private-stub/identity.nix;
  laptop = import ../private-stub/machines/stub-work-laptop.nix;
  headless = import ../private-stub/machines/stub-headless.nix;
  homeOf = m: if m.platform == "darwin" then m.configuration.config.home-manager.users.${m.user.name} else m.configuration.config;
  step = m: (homeOf m).home.activation.withdrawSessionEnv or null;
  switched = name: entry: dot.machineFrom identity name name (entry // { private = (entry.private or { }) // { agentsNameSecrets = true; }; });
  on = switched "agents-name-secrets" laptop;

  wrong =
    map (m: "${m.name} changes the user session without private.agentsNameSecrets") (lib.filter (m: step m != null) (lib.attrValues stub))
    ++ lib.optional (step (switched "headless-agents-name-secrets" headless) != null) "a headless machine, whose user session never gets the keys, still changes it"
    ++ lib.optional (step on == null || (step on).before != [ "reloadSystemd" ] || (step on).after != [ "linkGeneration" ])
      "with private.agentsNameSecrets the switch does not remove the keys before it restarts services";

  setup = pkgs.writeText "user-session.json" (builtins.toJSON {
    switch = ".config/dotfiles/agents-name-secrets";
    writer = lib.take 2 (homeOf stub.stub-work-laptop).dotfiles.services.dotfiles-session-env.command;
    mode = lib.last (homeOf stub.stub-work-laptop).dotfiles.services.dotfiles-session-env.command;
    activation = if step on == null then "false" else (step on).data;
  });
in
assert lib.assertMsg (wrong == [ ]) "check user-session failed:\n${lib.concatMapStrings (f: "  - ${f}\n") wrong}";
pkgs.runCommand "check-user-session" { } ''
  env -i PATH=${lib.makeBinPath [ pkgs.bash pkgs.coreutils pkgs.python3 ]} TMPDIR="$TMPDIR" python3 -I ${./user-session.py} ${setup}
  touch $out
''
