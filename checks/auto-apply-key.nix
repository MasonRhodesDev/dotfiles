{ pkgs }:
let
  infisical = import ../solutions/secrets/runtime/_infisical.nix {
    inherit pkgs;
    machine = { name = "box"; private.infisical = { projectId = "example-project"; environment = "example-env"; }; };
  };
  fakeInfisical = pkgs.writeShellScriptBin "infisical" ''
    case $1 in
      login) [ "$INFISICAL_UNIVERSAL_AUTH_CLIENT_ID" = fixture-id ] && echo fixture-token ;;
      export)
        [ "$INFISICAL_TOKEN" = fixture-token ] || exit 1
        [ "$*" = "export --format=json --silent --projectId example-project --env example-env --path /auto-apply" ] || exit 1
        if [ -e "$FAKE/export-error" ]; then cat "$FAKE/export-error" >&2; exit 1; fi
        cat "$FAKE/folder.json" ;;
    esac
  '';
  fakeGit = pkgs.writeShellScriptBin "git" ''
    echo "$GIT_SSH_COMMAND" > "$FAKE/ssh"
    cp "$HOME/deploy-key" "$FAKE/key"
    exit 2
  '';
in
pkgs.runCommand "check-auto-apply-key" { nativeBuildInputs = [ fakeInfisical fakeGit pkgs.jq ]; } ''
  fail() { echo "FAIL $1"; cat $FAKE/said; exit 1; }
  export FAKE=$TMPDIR/fake HOME=$TMPDIR/runtime STATE_DIRECTORY=$TMPDIR/state
  export AUTO_APPLY_BRANCH=main AUTO_APPLY_FLAKE=git+https://example.invalid/public AUTO_APPLY_PRIVATE=git+ssh://example.invalid/private
  export AUTO_APPLY_DEPLOY_KEY=/auto-apply/DEPLOY_KEY AUTO_APPLY_IDENTITY=$FAKE/machine.env AUTO_APPLY_LOGIN=${infisical.login}
  export AUTO_APPLY_PROJECT=example-project AUTO_APPLY_ENVIRONMENT=example-env AUTO_APPLY_RETRY=1
  mkdir -p $FAKE $HOME $STATE_DIRECTORY
  apply() {
    status=0
    ${pkgs.runtimeShell} "$@" -o errexit -o nounset -o pipefail ${../modules/nixos/auto-apply/apply.sh} > $FAKE/said 2>&1 || status=$?
  }
  inert() {
    apply
    [ "$status" = 0 ] && [ ! -e $FAKE/ssh ] && [ ! -s $STATE_DIRECTORY/history ] && grep -q "Nothing to do" $FAKE/said \
      || fail "$1: the service exits $status and does something"
  }

  inert "no identity"
  printf 'INFISICAL_CLIENT_ID=fixture-id\nINFISICAL_CLIENT_SECRET=fixture-secret\n' > $FAKE/machine.env
  { echo "Response Code: 404 Not Found"; echo "Message: Folder with path '/auto-apply' in environment with slug 'example-env' not found"; } > $FAKE/export-error
  inert "no folder in Infisical"
  for error in "error: dial tcp: lookup example.invalid: no such host" "Response Code: 403 Forbidden" "Response Code: 404 Not Found"; do
    echo "$error" > $FAKE/export-error
    apply
    [ "$status" != 0 ] && [ ! -e $FAKE/ssh ] && ! grep -q "Nothing to do" $FAKE/said || fail "an export that fails with '$error' looks like success"
  done
  rm $FAKE/export-error
  echo '[{"key": "OTHER", "value": "x"}]' > $FAKE/folder.json
  inert "no such secret in the folder"

  echo '[{"key": "OTHER", "value": "x"}, {"key": "DEPLOY_KEY", "value": "first line\nlast line"}]' > $FAKE/folder.json
  apply -x
  [ "$status" = 1 ] || fail "an unreachable repository exits $status"
  [ "$(cat $FAKE/key)" = "$(printf 'first line\nlast line')" ] && [ -z "$(tail -c 1 $FAKE/key)" ] || fail "the key file is not the secret with a final newline"
  [ "$(stat -c %a $HOME/deploy-key)" = 600 ] || fail "others can read the key file"
  grep -q -- "-i $HOME/deploy-key .*StrictHostKeyChecking=yes" $FAKE/ssh || fail "git does not connect with the key and a known host"
  ! grep -q -e "last line" -e fixture-token -e fixture-secret $FAKE/said || fail "a secret is in the output"

  printf 'INFISICAL_CLIENT_ID=revoked\nINFISICAL_CLIENT_SECRET=x\n' > $FAKE/machine.env
  apply
  [ "$status" != 0 ] || fail "a refused login looks like success"
  touch $out
''
