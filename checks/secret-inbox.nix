{ lib, pkgs, stub }:
let
  config = name: stub.${name}.configuration.config;
  service = name: (config name).dotfiles.services.secret-inbox;
  bin = file: (config "stub-work-laptop").home.file.".local/bin/${file}".source;
  tailscale = pkgs.writeShellScriptBin "tailscale" ''exec ${pkgs.python3}/bin/python3 -I ${./fake-tailscale.py} "$@"'';
  login = name: (service name).environment.INBOX_ALLOWED_LOGIN or null;
  wrong =
    lib.optional (login "stub-work-laptop" != "alex@example.invalid") "private.secretInbox.allowedLogin does not reach the service"
    ++ lib.optional (login "stub-gaming-desktop" != null) "a machine without private.secretInbox still names a login"
    ++ lib.optional (!lib.elem "/run/current-system/sw/bin" (service "stub-work-laptop").extraPath) "the service cannot find the tailscale of a NixOS system";
in
assert lib.assertMsg (wrong == [ ]) "check secret-inbox failed:\n${lib.concatMapStrings (f: "  - ${f}\n") wrong}";
pkgs.runCommand "check-secret-inbox" { } ''
  env -i PATH=${lib.makeBinPath [ tailscale pkgs.coreutils pkgs.python3 ]} TMPDIR="$TMPDIR" \
    python3 -I ${./secret-inbox.py} ${bin "secret-inbox"} ${bin "infisical-ask"}
  touch $out
''
