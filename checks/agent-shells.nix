{ dot, lib, pkgs, stub }:
let
  identity = import ../private-stub/identity.nix;
  laptop = import ../private-stub/machines/stub-work-laptop.nix;
  homeOf = m: if m.platform == "darwin" then m.configuration.config.home-manager.users.${m.user.name} else m.configuration.config;
  files = m: (homeOf m).home.file;
  switch = ".config/dotfiles/agents-name-secrets";
  on = dot.machineFrom identity "agents-name-secrets" "stub-work-laptop with agentsNameSecrets"
    (laptop // { private = laptop.private // { agentsNameSecrets = true; }; });

  wrong =
    map (m: "${m.name} has the switch file without private.agentsNameSecrets") (lib.filter (m: files m ? ${switch}) (lib.attrValues stub))
    ++ lib.optional (!(files on ? ${switch})) "private.agentsNameSecrets = true writes no ~/${switch}";

  writer = (homeOf stub.stub-work-laptop).dotfiles.services.dotfiles-session-env.command;
  setup = pkgs.writeText "agent-shells.json" (builtins.toJSON {
    inherit switch;
    writer = lib.take 2 writer;
    files = {
      ".bash_profile" = ../solutions/shell/core/bash/bash_profile;
      ".bashrc" = ../solutions/shell/core/bash/bashrc;
      ".profile" = ../solutions/shell/core/bash/profile;
      ".bashrc.d/00-path-helpers.bashrc" = ../solutions/shell/core/bash/bashrc.d/00-path-helpers.bashrc;
    } // lib.genAttrs [ ".bashrc.d/dev-slice.bashrc" ".bashrc.d/zz-dotfiles-env.bashrc" ] (name: (files stub.stub-work-laptop).${name}.source);
  });
in
assert lib.assertMsg (wrong == [ ]) "check agent-shells failed:\n${lib.concatMapStrings (f: "  - ${f}\n") wrong}";
pkgs.runCommand "check-agent-shells" { } ''
  env -i PATH=${lib.makeBinPath [ pkgs.bashInteractive pkgs.coreutils pkgs.python3 ]} TMPDIR="$TMPDIR" python3 -I ${./agent-shells.py} ${setup}
  touch $out
''
