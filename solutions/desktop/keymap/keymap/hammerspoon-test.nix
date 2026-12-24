{ lib, pkgs }:
let
  hammerspoon = import ./hammerspoon.nix { inherit lib pkgs; };
  inApp = lib.last hammerspoon.command;
  fakeOsascript = pkgs.writeText "osascript.js" ''
    import * as std from "std";
    const [, , , script, ...args] = scriptArgs;
    const looks = Number(std.getenv("LOOKS_DOWN"));
    let down = { 55: 0, 58: 0 };
    const counts = (key) => key === Number(std.getenv("ONLY_KEY") || key) && down[key]++ < looks;
    globalThis.ObjC = { import() {} };
    globalThis.$ = {
      exit: (code) => { std.err.flush(); std.exit(code); },
      CGEventSourceKeyState(state, key) {
        if (state !== 0) throw new Error("reads another state than Hammerspoon");
        return counts(key);
      },
    };
    globalThis.delay = () => {};
    globalThis.console = { log: (line) => std.err.puts(line + "\n") };
    std.evalScript(std.loadFile(script) + "\nglobalThis.run = run;");
    globalThis.run(args);
  '';
in
pkgs.runCommand "keymap-start" { nativeBuildInputs = [ pkgs.quickjs ]; } ''
  fail() { echo "FAIL $1"; [ -z "''${2:-}" ] || printf '%s\n' "$2"; exit 1; }
  export HOME=$TMPDIR/home FAKE=$TMPDIR/fake
  mkdir -p $HOME $FAKE/bin $FAKE/app/Contents/Frameworks/hs

  printf '#!/bin/sh\nexec qjs --std -m ${fakeOsascript} "$@"\n' > $FAKE/bin/osascript
  printf '#!/bin/sh\necho started\n' > $FAKE/bin/Hammerspoon
  chmod +x $FAKE/bin/*

  start() {
    set -- ${lib.escapeShellArgs (map (lib.replaceStrings [ "/usr/bin/osascript" inApp ] [ "osascript" "Hammerspoon" ]) hammerspoon.command)}
    env PATH="$FAKE/bin:$PATH" "$@" 2>&1
  }
  [ "$(LOOKS_DOWN=0 start)" = started ] || fail "with the keys up, Hammerspoon starts" "$(LOOKS_DOWN=0 start)"
  [ "$(LOOKS_DOWN=5 start)" = started ] || fail "with the keys down for a second, it starts once they are up" "$(LOOKS_DOWN=5 start)"
  [ "$(LOOKS_DOWN=99999 ONLY_KEY=55 start)" = started ] || fail "with only Cmd down, it starts"
  status=0; said=$(LOOKS_DOWN=99999 start) || status=$?
  [ "$status" = 75 ] || fail "with the keys down past the limit, the start ends with 75 for launchd to try again, not $status" "$said"
  ! grep -qx started <<< "$said" || fail "with the keys down past the limit, Hammerspoon does not start" "$said"
  [ "$(printf '%s\n' "$said" | grep -c 'still counts left Cmd and left Opt as down')" = 1 ] || fail "the limit logs one line" "$said"
  printf '#!/bin/sh\nexit 1\n' > $FAKE/bin/osascript
  [ "$(start)" = started ] || fail "when the keys cannot be read, Hammerspoon starts"
  echo "ok start" > $out

  cat > $FAKE/bin/launchctl <<'EOF'
  #!/bin/sh
  case "$1 $2" in
    "print gui/"*/*) [ -e $FAKE/pid ] && printf '\tpid = %s\n' "$(cat $FAKE/pid)" ;;
    "print gui/"*) [ ! -e $FAKE/logged-out ] ;;
    "kickstart -k") echo restart >> $FAKE/did; if [ ! -e $FAKE/waits ]; then echo 20 > $FAKE/pid; echo 20 > $FAKE/copies; echo 2 > $FAKE/version; touch $FAKE/on; fi ;;
  esac
  EOF
  printf '#!/bin/sh\n[ -s $FAKE/copies ] && cat $FAKE/copies\n' > $FAKE/bin/pgrep
  printf '#!/bin/sh\nrm -f $FAKE/copies $FAKE/on\n' > $FAKE/bin/pkill
  printf '#!/bin/sh\necho 2\n' > $FAKE/bin/PlistBuddy
  printf '#!/bin/sh\n[ "$1" != 3 ] || rm -f $FAKE/reloading\n' > $FAKE/bin/sleep
  cat > $FAKE/bin/date <<'EOF'
  #!/bin/sh
  now=$(($(cat $FAKE/now 2> /dev/null || echo 0) + 1))
  echo $now | tee $FAKE/now
  EOF
  cat > $FAKE/app/Contents/Frameworks/hs/hs <<'EOF'
  #!/bin/sh
  [ "$1" = -a ] || { echo alert >> $FAKE/did; exit 69; }
  [ ! -e $FAKE/silent ] || exit 69
  [ ! -e $FAKE/reloading ] || echo crash >> $FAKE/did
  case "$3" in
    *'doAfter(1, hs.reload)'*) [ ! -e $FAKE/loses-request ] || exit 69; echo reloading; echo reload >> $FAKE/did; touch $FAKE/reloading; [ ! -e $FAKE/breaks ] || rm -f $FAKE/on ;;
    *version*) cat $FAKE/version ;;
    *isEnabled*) if [ -e $FAKE/on ]; then echo on; else echo off; fi ;;
  esac
  EOF
  chmod +x $FAKE/bin/* $FAKE/app/Contents/Frameworks/hs/hs

  running() { rm -f $FAKE/{did,reloading,silent,loses-request,breaks,waits,logged-out}; echo 10 > $FAKE/pid; echo 10 > $FAKE/copies; echo 2 > $FAKE/version; touch $FAKE/on; }
  control() { env PATH="$FAKE/bin:$PATH" HAMMERSPOON_APP=$FAKE/app bash ${./hammerspoon-control.sh} "$@" 2>&1; }
  expect() {
    said=$(control reload) || fail "$1: the switch goes on" "$said"
    [ "$(cat $FAKE/did 2> /dev/null | xargs)" = "$2" ] || fail "$1: expected '$2'" "$(cat $FAKE/did 2>&1)"
    said=$(control check) || fail "$1: the check passes after it" "$said"
  }

  running; expect "Hammerspoon answers" "reload"
  running; echo 1 > $FAKE/version; expect "a new version is installed" "restart"
  running; printf '10\n11\n' > $FAKE/copies; expect "a second copy runs" "restart"
  running; touch $FAKE/breaks; expect "the reload leaves the shortcuts off" "reload restart"
  running; touch $FAKE/loses-request; expect "the reload request is lost" "restart"
  running; rm $FAKE/copies; expect "Hammerspoon does not run" "restart"
  running; touch $FAKE/logged-out; rm $FAKE/copies; expect "nobody is logged in" ""

  running; touch $FAKE/silent
  ! said=$(control reload) || fail "a Hammerspoon that never answers fails the reload" "$said"
  [ "$(cat $FAKE/did)" = restart ] || fail "a Hammerspoon that does not answer is restarted"
  running; rm $FAKE/copies; touch $FAKE/waits
  ! said=$(control reload) || fail "a start that still waits for the keys fails the reload" "$said"
  ! said=$(control check) || fail "a start that still waits for the keys fails the check" "$said"
  case $said in *"shortcuts are off"*) ;; *) fail "the check says the shortcuts are off" "$said" ;; esac
  echo "ok reload" >> $out
  cat $out
''
