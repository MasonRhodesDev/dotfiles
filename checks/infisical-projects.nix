{ dot, lib, pkgs, stub }:
let
  identity = import ../private-stub/identity.nix;
  laptop = import ../private-stub/machines/stub-work-laptop.nix;
  macServer = import ../private-stub/machines/stub-work-mac-server.nix;
  machine = name: entry: dot.machineFrom identity name name entry;
  homeOf = m: if m.platform == "darwin" then m.configuration.config.home-manager.users.${m.user.name} else m.configuration.config;
  installs = m: file: (homeOf m).home.file ? ".local/bin/${file}" && (homeOf m).home.file.".local/bin/${file}".enable;
  warns = m: text: lib.any (lib.hasInfix text) (homeOf m).dotfiles.warnings;
  inherit (macServer.private) nomad;
  withPrivate = change: laptop // { private = laptop.private // { inherit nomad; } // change; };

  remoteMac = machine "remote-dev-mac" (macServer // {
    traits = { headless = false; form = "laptop"; profile = "personal"; secrets = "infisical"; uses = [ "remote-dev" "ios-dev" ]; };
  });
  linux = machine "linux" (withPrivate { });
  typo = machine "nomad-without-its-project" (withPrivate { nomad = lib.recursiveUpdate nomad { token.project = "example-typo"; }; });
  partial = machine "nomad-without-an-address" (withPrivate { nomad = removeAttrs nomad [ "address" ]; });
  broken = machine "a-project-without-an-environment" (withPrivate {
    infisicalProjects = laptop.private.infisicalProjects // { example-broken = { projectId = "example-broken-project"; }; };
  });

  holds = what: ok: lib.optional (!ok) what;
  wrong =
    lib.concatMap (m: holds "${m.name} has private.infisicalProjects and private.nomad, and lacks a command" (installs m "infisical-project" && installs m "nomad"))
      [ linux stub.stub-work-mac-server remoteMac ]
    ++ lib.concatMap (m: holds "${m.name} sets neither key and still gets a command" (!installs m "infisical-project" && !installs m "nomad"))
      (lib.filter (m: !(m.private ? infisicalProjects)) (lib.attrValues stub))
    ++ holds "without private.nomad there is no nomad, and infisical-project stays" (installs stub.stub-work-laptop "infisical-project" && !installs stub.stub-work-laptop "nomad")
    ++ holds "a token project no alias defines gives a warning and no nomad" (!installs typo "nomad" && warns typo "example-typo")
    ++ holds "a missing address gives a warning and no nomad" (!installs partial "nomad" && warns partial "sets no address")
    ++ holds "an incomplete project gives a warning, and the others stay" (installs broken "infisical-project" && warns broken "example-broken sets no environment");

  infisicalProject = (homeOf stub.stub-work-laptop).home.file.".local/bin/infisical-project".source;
  wrapper = import ../solutions/dev/nomad/_wrapper.nix {
    inherit lib pkgs nomad infisicalProject;
    cli = pkgs.writeScriptBin "nomad" ''
      #!${pkgs.runtimeShell} -p
      printf '%s\n' "$@" > "$LOG/nomad-argv"
      printf '%s\n' "''${NOMAD_TOKEN-unset}" "''${NOMAD_ADDR-unset}" "''${INFISICAL_TOKEN-unset}" > "$LOG/nomad-env"
    '';
  };
  credentials = [ "INFISICAL_TOKEN" "INFISICAL_UNIVERSAL_AUTH_CLIENT_ID" "INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET" "INFISICAL_CLIENT_ID" "INFISICAL_CLIENT_SECRET" ];
  setAll = toString (map (name: "${name}=fixture-inherited") credentials);
in
if wrong != [ ] then throw "check infisical-projects failed:\n${lib.concatMapStrings (w: "  - ${w}\n") wrong}"
else pkgs.runCommand "check-infisical-projects" { } ''
  set -u
  fakes=$TMPDIR/fakes
  log=$TMPDIR/log
  scratch=$TMPDIR/scratch
  mkdir -p "$fakes" "$scratch/.config/infisical"
  printf '%s\n' INFISICAL_CLIENT_ID=fixture-id INFISICAL_CLIENT_SECRET=fixture-client-secret > "$scratch/.config/infisical/machine.env"
  printf '%s\n' 'export NOMAD_TOKEN=fixture-session-token' 'echo "$0" >> "$LOG/sourced-session-env"' > "$scratch/session-env.sh"

  cat > "$fakes/infisical" <<'EOF'
  #!${pkgs.runtimeShell} -p
  echo "$*" >> "$LOG/infisical-argv"
  if [ "$1" = login ]; then
    [ "$INFISICAL_UNIVERSAL_AUTH_CLIENT_ID $INFISICAL_UNIVERSAL_AUTH_CLIENT_SECRET" = "fixture-id fixture-client-secret" ] || exit 1
    echo fixture-access-token
    exit
  fi
  [ "''${INFISICAL_TOKEN-}" = fixture-access-token ] || exit 1
  [ "$ANSWER" != helper-then-hang ] || { ${pkgs.coreutils}/bin/sleep 1; exec sleep 600; }
  if [ "$ANSWER" = hang ]; then exec sleep 600; fi
  for arg in "$@"; do
    shift
    if [ "$arg" = -- ] && [ "$ANSWER" = starts-command ]; then "$@"; exit; fi
    if [ "$arg" = -- ]; then FIXTURE_SECRET=fixture-value exec "$@"; fi
  done
  case $ANSWER in
    present) echo fixture-nomad-token ;;
    absent) ;;
    blank) echo ;;
    absent-refused) exit 1 ;;
    multiline) printf 'fixture-first\n\nfixture-last\n\n' ;;
    refused) echo fixture-partial-answer; exit 1 ;;
  esac
  EOF
  cat > "$fakes/fixture-command" <<'EOF'
  #!${pkgs.runtimeShell} -p
  printf '%s\n' "$@" > "$LOG/child-argv"
  for name in FIXTURE_SECRET ${toString credentials}; do
    [ -z "''${!name+x}" ] || echo "$name"
  done > "$LOG/child-has"
  EOF
  chmod +x "$fakes"/*

  failures=0
  fail() { echo "FAIL $1"; echo "  said: $said"; for f in "$log"/*; do sed "s|^|  $(basename "$f"): |" "$f"; done; failures=$((failures + 1)); }
  run() {
    local answer=$1; shift
    rm -rf "$log"; mkdir -p "$log"; : > "$log/infisical-argv"
    said=$(env HOME="$scratch" LOG="$log" ANSWER="$answer" PATH="$fakes:${pkgs.coreutils}/bin" "$@" 2>&1) && status=0 || status=$?
  }
  asked() { tail -n 1 "$log/infisical-argv"; }
  nomad_got() { [ "$(cat "$log/nomad-env" 2>/dev/null)" = "$(printf '%s\n' "$1" "$2" unset)" ]; }

  run present ${wrapper} var get -namespace='*' 'a b'
  [ "$status" = 0 ] && nomad_got fixture-nomad-token http://nomad.example.invalid:4646 || fail "nomad gets the token and the address in its environment"
  [ "$(cat "$log/nomad-argv")" = "$(printf '%s\n' var get '-namespace=*' 'a b')" ] || fail "nomad gets its arguments unchanged"
  [ "$(asked)" = "--projectId=example-shared-project --env=example-shared-env secrets get EXAMPLE_NOMAD_TOKEN --path=/example-tokens --plain --silent" ] \
    || fail "the token is read from the named project, environment, path and key"
  ! grep -q -e fixture-nomad-token -e fixture-access-token -e fixture-client-secret "$log/infisical-argv" "$log/nomad-argv" || fail "no secret is ever an argument"

  run present NOMAD_TOKEN=fixture-own-token BASH_ENV="$scratch/session-env.sh" ${wrapper} status
  nomad_got fixture-own-token http://nomad.example.invalid:4646 || fail "a set NOMAD_TOKEN is left alone, even when the session env file sets another"
  [ ! -s "$log/infisical-argv" ] || fail "a set NOMAD_TOKEN means Infisical is never asked"

  run present NOMAD_TOKEN= ${wrapper} status
  nomad_got "" http://nomad.example.invalid:4646 && [ ! -s "$log/infisical-argv" ] || fail "an empty NOMAD_TOKEN runs nomad without a token"

  run present NOMAD_ADDR=http://other.example.invalid:4646 ${wrapper} status
  nomad_got fixture-nomad-token http://other.example.invalid:4646 || fail "a set NOMAD_ADDR is left alone"

  run present NOMAD_ADDR= ${wrapper} status
  nomad_got fixture-nomad-token http://nomad.example.invalid:4646 || fail "an empty NOMAD_ADDR counts as unset"

  for answer in absent refused; do
    run $answer ${wrapper} status
    [ "$status" = 3 ] && [ ! -e "$log/nomad-env" ] || fail "nomad does not run when the token is $answer"
    case $said in *EXAMPLE_NOMAD_TOKEN*example-shared*) ;; *) fail "nomad says which secret it could not read when it is $answer" ;; esac
    case $said in *fixture*) fail "a failed read prints nothing Infisical answered" ;; esac
  done

  run present BASH_ENV="$scratch/session-env.sh" ${infisicalProject} example-shared secrets
  [ "$status" = 0 ] && [ ! -e "$log/sourced-session-env" ] || fail "neither infisical-project nor its login sources BASH_ENV"

  fetch() {
    local answer=$1; shift
    run "$answer" ${pkgs.runtimeShell} -c '"$@" > "$LOG/stdout" 2> "$LOG/stderr"' fetch ${infisicalProject} example-shared "$@"
  }
  got() { [ "$status" = "$1" ] && printf "$2" | cmp -s - "$log/stdout" && [ "$(cat "$log/stderr")" = "$3" ]; }
  nothing="infisical-project: EXAMPLE_KEY is missing or empty"

  fetch present secrets get EXAMPLE_KEY --plain --silent
  got 0 'fixture-nomad-token\n' "" || fail "an existing name prints its value and nothing else"
  [ "$(asked)" = "--projectId=example-shared-project --env=example-shared-env secrets get EXAMPLE_KEY --plain --silent" ] || fail "a fetch passes its arguments on unchanged"
  fetch multiline secrets get EXAMPLE_KEY --plain
  got 0 'fixture-first\n\nfixture-last\n\n' "" || fail "a value of several lines keeps every byte"
  fetch refused secrets get EXAMPLE_KEY --plain
  got 1 'fixture-partial-answer\n' "" || fail "an answer with a failure keeps its output and exit code"

  while read -r args; do
    fetch absent $args
    got 1 "" "$nothing" || fail "'$args' fails and names the secret when the CLI exits 0 with no output"
    fetch absent-refused $args
    got 1 "" "$nothing" || fail "'$args' fails and names the secret when the CLI exits 1 with no output"
  done <<'EOF'
  secrets get EXAMPLE_KEY --plain --silent
  secrets get --plain EXAMPLE_KEY
  secrets get --plain=true --path /theirs EXAMPLE_KEY
  secrets get EXAMPLE_KEY --plain=1
  secrets get EXAMPLE_KEY --plain=t
  secrets get EXAMPLE_KEY --plain=TRUE
  secrets get --token fixture-value --plain EXAMPLE_KEY
  --silent secrets --env theirs get --plain EXAMPLE_KEY
  secrets-manager secrets get EXAMPLE_KEY --plain
  sm secrets get EXAMPLE_KEY --plain
  EOF
  fetch blank secrets get EXAMPLE_KEY --plain
  got 1 '\n' "$nothing" || fail "an existing secret with an empty value fails"

  while read -r args; do
    fetch absent $args
    got 0 "" "" || fail "'$args' with no output still exits 0"
  done <<'EOF'
  secrets
  secrets get --plain
  secrets get EXAMPLE_KEY
  secrets get EXAMPLE_KEY --plain --plain=false
  secrets delete EXAMPLE_KEY --plain
  secrets folders get EXAMPLE_KEY --plain
  export --format=json
  EOF

  for traced in "${pkgs.runtimeShell} -x" "${pkgs.runtimeShell} -xv" "env SHELLOPTS=xtrace"; do
    run present ${pkgs.runtimeShell} -c '"$@" 2>&1 > "$LOG/stdout"' fetch $traced ${infisicalProject} example-shared secrets get EXAMPLE_KEY --plain
    [ "$status" = 0 ] && [ "$(cat "$log/stdout")" = fixture-nomad-token ] || fail "a fetch under '$traced' still answers"
    case $said in *fixture-nomad-token* | *fixture-access-token*) fail "a fetch under '$traced' traces neither the value nor the token" ;; esac

    run present $traced ${wrapper} version
    [ "$status" = 0 ] && nomad_got fixture-nomad-token http://nomad.example.invalid:4646 || fail "nomad under '$traced' still gets the token"
    case $said in *fixture-nomad-token* | *fixture-access-token*) fail "nomad under '$traced' traces no token" ;; esac
  done

  hung_get() (
    log=$TMPDIR/hung-get failures=0
    run hang ${pkgs.coreutils}/bin/timeout 50 ${infisicalProject} example-shared secrets get EXAMPLE_KEY --plain
    [ "$status" = 124 ] && [ "$said" = "infisical-project: Infisical did not answer within 30 seconds" ] || fail "a fetch that Infisical never answers ends by itself and says so, not $status"
    [ "$failures" = 0 ]
  )
  hung_run() (
    log=$TMPDIR/hung-run-$1 failures=0
    run "$1" ${pkgs.coreutils}/bin/timeout 50 ${infisicalProject} example-scoped run -- fixture-command
    [ "$status" != 0 ] && [ "$status" != 124 ] && [ ! -e "$log/child-argv" ] || fail "run ends by itself when Infisical never answers ($1), not $status"
    case $said in *"did not answer"*) ;; *) fail "run says that Infisical did not answer ($1)" ;; esac
    [ "$failures" = 0 ]
  )
  long_run() (
    log=$TMPDIR/long-run failures=0
    run starts-command ${pkgs.coreutils}/bin/timeout 50 ${infisicalProject} example-scoped run -- ${pkgs.bash}/bin/bash -c 'sleep 34; echo finished'
    [ "$status $said" = "0 finished" ] || fail "run never ends a command that started, not $status"
    [ "$failures" = 0 ]
  )
  hung_get & hung=($!)
  hung_run hang & hung+=($!)
  hung_run helper-then-hang & hung+=($!)
  long_run & hung+=($!)
  for scenario in "''${hung[@]}"; do wait "$scenario" || failures=$((failures + 1)); done

  run absent ${pkgs.runtimeShell} -c '( KEY=$("$@") && export KEY && fixture-command )' fetch ${infisicalProject} example-shared secrets get EXAMPLE_KEY --plain
  [ "$status" = 1 ] && [ ! -e "$log/child-argv" ] || fail "a command after && does not run when the secret is missing"
  run present ${pkgs.runtimeShell} -c '( KEY=$("$@") && export KEY && fixture-command )' fetch ${infisicalProject} example-shared secrets get EXAMPLE_KEY --plain
  [ "$status" = 0 ] && [ -e "$log/child-argv" ] || fail "a command after && runs when the secret exists"

  child_ran() { [ "$status" = 0 ] && [ "$(cat "$log/child-argv" 2>/dev/null)" = "$1" ] && [ "$(cat "$log/child-has")" = FIXTURE_SECRET ]; }

  run present ${setAll} ${infisicalProject} example-scoped run -- fixture-command --path=/theirs
  child_ran --path=/theirs || fail "a command under run gets the project's secrets and its own arguments, and no Infisical credential"
  case $(asked) in "--projectId=example-scoped-project --env=example-scoped-env --path=/example-scoped-path run -- "*) ;; *) fail "infisical-project adds the alias's project, environment and path" ;; esac
  run present ${setAll} ${infisicalProject} example-scoped secrets-manager run --silent --path /mine -- fixture-command run
  child_ran run || fail "a command under secrets-manager run gets no Infisical credential"
  case $(asked) in "--projectId=example-scoped-project --env=example-scoped-env secrets-manager run --silent --path=/mine -- "*) ;; *) fail "a path on the command line replaces the alias's path" ;; esac

  refused() {
    [ "$status" = 2 ] && [ ! -s "$log/infisical-argv" ] && [ ! -e "$log/child-argv" ] || fail "infisical-project refuses '$1' before it logs in"
    case $said in *fixture-value*) fail "infisical-project prints no secret for '$1'" ;; esac
  }
  while read -r args; do
    run present ${infisicalProject} example-shared $args
    refused "$args"
  done <<'EOF'
  run
  run fixture-command
  run --command fixture-command
  run --command=fixture-command
  run -c fixture-command
  run -cfixture-command
  run -c true -- fixture-command
  run --command=fixture-command -- true
  run -l -h fixture-command
  run -t -h fixture-command
  run --project-config-dir -h fixture-command
  run --project-config-dir --help fixture-command
  run --help fixture-command
  run fixture-command -- true
  run --silent fixture-command -- true
  run --path /mine fixture-command -- true
  run --path -- fixture-command
  run -l -- fixture-command
  -l -- run fixture-command
  --silent run -- fixture-command
  secrets-manager run fixture-command
  secrets-manager -l -- run fixture-command
  sm run -l -h fixture-command
  secrets agent-proxy run -- fixture-command
  secrets agent-proxy connect -- fixture-command
  run --
  run --silent --
  run -- A=b
  run -- A=b fixture-command
  run -- -0
  run -- -u X
  run -- -- fixture-command
  run -- --help
  EOF
  run present ${infisicalProject} example-shared run -- ""
  refused "run -- with an empty command"

  for args in "run -h" "run --help" "secrets-manager run --help"; do
    run present ${infisicalProject} example-shared $args
    [ "$status" = 0 ] && [ "$(asked)" = "--projectId=example-shared-project --env=example-shared-env $args" ] || fail "infisical-project passes '$args' on"
  done

  for args in "example-typo secrets" "example-shared" ""; do
    run present ${infisicalProject} $args
    [ "$status" = 2 ] && [ ! -s "$log/infisical-argv" ] || fail "infisical-project refuses '$args' before it logs in"
    case $said in *example-scoped*example-shared*) ;; *) fail "infisical-project lists the aliases for '$args'" ;; esac
  done

  rm "$scratch/.config/infisical/machine.env"
  run present ${infisicalProject} example-shared secrets
  [ "$status" = 3 ] && [ ! -s "$log/infisical-argv" ] || fail "infisical-project without the machine identity exits 3"

  [ "$failures" = 0 ]
  touch $out
''
