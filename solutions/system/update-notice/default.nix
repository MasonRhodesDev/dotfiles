let
  check = pkgs: pkgs.writeShellScript "dotfiles-update-notice" ''
    set -eu
    state=$1
    dot=$(sed -n 3p "$state/applied")/dot
    [ -x "$dot" ]
    found=$(mktemp "$state/behind.XXXXXX")
    trap 'rm -f "$found"' EXIT
    "$dot" behind > "$found"
    mv "$found" "$state/behind"
  '';
in
{
  name = "Update notice";
  description = "Says in each new interactive shell when the last dot switch is behind the public or the private repository. It asks the remotes in the background at most once an hour and changes nothing. Inert without private.updateNotice.";
  platforms = [ "linux" "darwin" ];
  requires = [ "bash" ];

  home = { lib, pkgs, machine, ... }: lib.mkIf (machine.private.updateNotice or false) {
    home.file.".bashrc.d/90-update-notice.bashrc".source = ./update-notice.bashrc;
    home.file.".local/bin/dotfiles-update-notice".source = check pkgs;
  };

  checks = { pkgs, ... }: {
    update-notice = pkgs.runCommand "check-update-notice" { nativeBuildInputs = [ pkgs.bashInteractive pkgs.git ]; } ''
      fail() { echo "FAIL $1"; exit 1; }
      export HOME=$TMPDIR/home
      state=$HOME/.local/state/dotfiles
      flake=$TMPDIR/dotfiles
      mkdir -p $HOME/bin $state
      git config --global user.name fixture
      git config --global user.email fixture@example.invalid
      git config --global init.defaultBranch main
      commit() { git -C "$1" commit -q --allow-empty -m "$2"; }
      git init -q $TMPDIR/public; commit $TMPDIR/public one
      git init -q $TMPDIR/private; commit $TMPDIR/private one
      git clone -q $TMPDIR/public $flake
      cp ${../../../dot} $flake/dot
      chmod +x $flake/dot
      patchShebangs $flake/dot
      touch $flake/flake.nix
      export DOTFILES_PRIVATE=git+file://$TMPDIR/private DOTFILES_MACHINE=box
      ln -s ${check pkgs} $HOME/bin/dotfiles-update-notice
      export PATH=$HOME/bin:$PATH
      record() { printf '%s\n' "$(git -C $TMPDIR/public rev-parse HEAD)" "$(git -C $TMPDIR/private rev-parse HEAD)" "$flake" > $state/applied; }
      refresh() { rm -f $state/behind; ${check pkgs} $state; }
      shell() { bash --norc -i -c '. ${./update-notice.bashrc}' 2>&1 | grep '^dotfiles:' || true; }

      record
      refresh
      [ -z "$(shell)" ] || fail "a machine at both remotes' heads says: $(shell)"

      commit $TMPDIR/private two
      refresh
      shell | grep -q "private repo" || fail "a private repository that moved on gives no notice"
      ! shell | grep -q "git -C" || fail "an unchanged public repository gives a notice"

      record
      commit $TMPDIR/public two
      refresh
      shell | grep -q "git -C $flake pull" || fail "a public repository that moved on gives no notice"

      git -C $flake pull -q
      commit $flake local
      printf '%s\n' "$(git -C $flake rev-parse HEAD)" "$(git -C $TMPDIR/private rev-parse HEAD)" "$flake" > $state/applied
      refresh
      [ -z "$(shell)" ] || fail "a machine ahead of the public repository says: $(shell)"

      commit $TMPDIR/private three
      rm -f $state/behind $state/behind-checked
      shell > /dev/null
      for _ in {1..100}; do [ -s $state/behind ] && break; sleep 0.1; done
      shell | grep -q "private repo" || fail "a new shell does not look for changes in the background"
      touch $out
    '';
  };
}
