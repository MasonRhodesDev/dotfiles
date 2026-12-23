{ pkgs }:
let
  nix = pkgs.writeScriptBin "nix" ''
    #!${pkgs.python3}/bin/python3
    import json, os, re, subprocess, sys
    args = sys.argv[1:]
    flake, attr = next(a for a in args if "#" in a).split("#")
    check = attr.removeprefix("checks.x86_64-linux").removeprefix(".").removesuffix(".drvPath")
    rev = re.search(r"\?rev=(.*)", flake)
    def read(path):
        if rev:
            return subprocess.run(["git", "show", f"{rev[1]}:{path}"], check=True, capture_output=True, text=True).stdout
        return open(path).read()
    if args[0] == "build":
        open(os.environ["BUILT"], "a").write(check + "\n")
        sys.exit("broken" in read(f"drv/{check}"))
    if "--apply" in args:
        print(json.dumps(sorted(os.listdir("drv"))))
    else:
        text = read(f"drv/{check}")
        if "broken" in text:
            sys.exit(1)
        print(text, end="")
  '';
in
pkgs.runCommand "check-flake-checks-tool" { nativeBuildInputs = [ nix pkgs.git pkgs.jq pkgs.python3 ]; } ''
  fail() { echo "FAIL $1"; exit 1; }
  export HOME=$TMPDIR BUILT=$TMPDIR/built
  git config --global user.name fixture
  git config --global user.email fixture@example.invalid
  git init -q $TMPDIR/repo
  cd $TMPDIR/repo
  mkdir -p drv lib tools
  cp ${../tools/flake-checks} tools/flake-checks
  chmod +x tools/flake-checks
  patchShebangs tools
  for check in machine-box machine-laptop machine-laptop-without-private-key private-closure resolver; do echo one > drv/$check; done
  touch README flake.lock lib/default.nix
  git add .
  git commit -qm base

  planned() { tools/flake-checks plan "$@" | jq -r '.machines | join(" ")'; }
  expect() {
    local what=$1 want=$2 got
    got=$(planned --base HEAD) || fail "plan exits with an error after $what"
    [ "$got" = "$want" ] || fail "after $what the plan is '$got', not '$want'"
    git checkout -q .
  }

  [ "$(planned)" = "box laptop" ] || fail "a plan with no base has every machine"
  [ "$(tools/flake-checks plan | jq -r '.groups | join(" ")')" = "closure other" ] || fail "a check in no group is in the group named other"
  echo x > README; expect "a README change" ""
  echo two > drv/machine-box; expect "a change to one machine" "box"
  echo two > drv/machine-laptop-without-private-key; expect "a change to one laptop variant" "laptop"
  echo broken > drv/machine-box; expect "a machine stops evaluating" "box"
  echo x > flake.lock; expect "a flake.lock change" "box laptop"
  echo x > lib/default.nix; expect "a change in lib" "box laptop"

  echo broken > drv/machine-box
  git commit -qam "broken base"
  echo one > drv/machine-box; expect "a machine whose base does not evaluate" "box"

  : > $BUILT
  tools/flake-checks run machine:laptop group:closure || fail "a run of passing checks succeeds"
  [ "$(sort $BUILT | xargs)" = "machine-laptop machine-laptop-without-private-key private-closure" ] || fail "a run builds only the named checks, not $(xargs < $BUILT)"
  ! tools/flake-checks run machine:box machine:laptop || fail "a run with a failing check fails"
  ! tools/flake-checks run machine:nowhere || fail "a run refuses a name it does not know"

  git checkout -q .
  for name in closure other secrets system; do
    echo one > drv/machine-$name
    : > $BUILT
    tools/flake-checks run machine:$name || fail "a machine named like the group $name runs"
    [ "$(cat $BUILT)" = machine-$name ] || fail "a machine named like the group $name runs its own check, not $(xargs < $BUILT)"
  done
  : > $BUILT
  tools/flake-checks run group:closure || fail "a group named like a machine runs"
  [ "$(cat $BUILT)" = private-closure ] || fail "a group named like a machine runs its own checks, not $(xargs < $BUILT)"
  touch $out
''
