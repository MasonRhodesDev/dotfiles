let
  prune = pkgs: pkgs.lib.getExe (pkgs.writeShellApplication {
    name = "prune-cargo-targets";
    runtimeInputs = [ pkgs.coreutils pkgs.findutils ];
    text = builtins.readFile ./prune-cargo-targets;
  });
in
{
  name = "Rust";
  description = "rustup with a default stable toolchain, cargo-deny, and the weekly prune of stale target dirs.";
  platforms = [ "linux" "darwin" ];

  home = { pkgs, lib, machine, ... }: {
    dotfiles.fragments."bash/completions" = lib.mkIf (lib.elem "bash" machine.enabled) "gen rustup    rustup completions bash\ngen cargo     rustup completions bash cargo\n";
    home.packages = [ pkgs.rustup pkgs.cargo-deny ];
    home.activation.rustupDefault = lib.hm.dag.entryAfter [ "installPackages" ] ''
      if ! ${pkgs.rustup}/bin/rustup show active-toolchain > /dev/null 2>&1; then
        { run ${pkgs.rustup}/bin/rustup default stable && run ${pkgs.rustup}/bin/rustup component add rust-analyzer; } \
          || warnEcho "rustup could not install a default toolchain. Run: rustup default stable && rustup component add rust-analyzer"
      fi
    '';
    home.file.".bashrc.d/rust.bashrc" = lib.mkIf (lib.elem "bash" machine.enabled) { source = ./rust.bashrc; };
    home.file.".local/bin/prune-cargo-targets".source = prune pkgs;
  };

  linux.home = { pkgs, ... }: {
    systemd.user.services.prune-cargo-targets = {
      Unit = {
        Description = "Reclaim Rust build caches nothing is using";
        Documentation = "man:cargo(1)";
      };
      Service = {
        Type = "oneshot";
        ExecStart = prune pkgs;
        Nice = 19;
        IOSchedulingClass = "idle";
      };
    };
    systemd.user.timers.prune-cargo-targets = {
      Unit.Description = "Weekly sweep of unused Rust build caches";
      Timer = {
        OnCalendar = "Sun *-*-* 04:00:00";
        Persistent = true;
        RandomizedDelaySec = 1800;
      };
      Install.WantedBy = [ "timers.target" ];
    };
  };

  checks = { pkgs, lib, evalHome, ... }:
    let
      home = (evalHome {
        modules = [ (import ./default.nix).home (import ./default.nix).linux.home ];
        enabled = [ "rust" ];
      }).config;
      command = lib.replaceStrings [ "%h" ] [ "$HOME" ] (toString home.systemd.user.services.prune-cargo-targets.Service.ExecStart);
    in
    lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
      prune-cargo-targets = pkgs.runCommand "prune-cargo-targets" { } ''
        export HOME=$TMPDIR/home
        mkdir -p "$HOME/.local/bin"
        cp ${home.home.file.".local/bin/prune-cargo-targets".source} "$HOME/.local/bin/prune-cargo-targets"
        chmod +x "$HOME/.local/bin/prune-cargo-targets"

        for repo in stale fresh mixed not-rust; do
          mkdir -p "$HOME/repos/$repo/target/debug"
          touch "$HOME/repos/$repo/target/debug/"{old,new}
          [ "$repo" = not-rust ] || touch "$HOME/repos/$repo/Cargo.toml"
        done
        find "$HOME/repos/"{stale,mixed,not-rust}/target -exec touch -d '30 days ago' {} +
        touch "$HOME/repos/mixed/target/debug/new"
        find "$HOME/repos/mixed/target" -type d -exec touch -d '30 days ago' {} +

        fail() { echo "FAIL $1"; echo "  said: $said"; exit 1; }
        unit() { said=$(env -i HOME="$HOME" "$@" 2>&1); }

        unit "${command}" --dry-run || fail "the unit's command starts with an empty environment"
        unit "$HOME/.local/bin/prune-cargo-targets" --dry-run || fail "the installed command starts with an empty environment"
        [ -e "$HOME/repos/stale/target" ] || fail "a dry run removes nothing"
        for days in abc 1.5 -5 0 "14 days"; do
          unit CARGO_PRUNE_DAYS="$days" "${command}" && fail "an age of '$days' stops the script"
          for repo in stale fresh mixed; do
            [ -e "$HOME/repos/$repo/target/debug/old" ] || fail "an age of '$days' removes nothing"
          done
        done
        unit CARGO_PRUNE_DAYS=99999999999999999999 "${command}" || true
        [ -e "$HOME/repos/fresh/target/debug/old" ] || fail "a cache whose age cannot be read is kept"
        unit "${command}" || fail "the unit's command succeeds"
        [ ! -e "$HOME/repos/stale/target" ] || fail "a cache untouched for longer than the limit is removed"
        [ -e "$HOME/repos/fresh/target/debug/new" ] || fail "a cache in use is kept"
        [ -e "$HOME/repos/mixed/target/debug/old" ] || fail "one recent file keeps the whole cache"
        [ -e "$HOME/repos/not-rust/target/debug/old" ] || fail "a target directory without a Cargo.toml is kept"
        touch $out
      '';
    };
}
