{ dot, lib }:
let
  identity = import ../private-stub/identity.nix;
  headless = import ../private-stub/machines/stub-headless.nix;
  hosting = private: dot.machineFrom identity "a machine that serves Orca" "stub that serves Orca"
    (headless // { private = (headless.private or { }) // private; });

  loopback = hosting { orcaServer = { }; };
  alarmed = hosting { orcaServer = { bind = "0.0.0.0"; port = 7000; alarmUrl = "http://alerts.example.invalid/api/v2/alerts"; }; };
  without = hosting { };

  home = m: m.configuration.config;
  units = m: (home m).systemd.user.services;
  server = m: (units m).orca-server;
  start = m: lib.concatStringsSep "\n" (lib.toList (server m).Service.ExecStart);
  command = m: lib.last (lib.splitString "/orca-ide " (start m));
  owned = unit: lib.elem "%h/.local/state/orca-server/owns-profile" (lib.toList unit.Unit.ConditionPathExists);

  expect = what: got: want: lib.optional (got != want) "${what}: got ${builtins.toJSON got}, want ${builtins.toJSON want}";
  holds = what: ok: lib.optional (!ok) what;
in
expect "a machine that serves Orca resolves" alarmed.resolution.errors [ ]
++ expect "a machine without private.orcaServer gets no Orca unit"
  (lib.filter (lib.hasPrefix "orca-server") (lib.attrNames (units without))) [ ]
++ holds "a machine without private.orcaServer gets no orca-server command" (!((home without).home.file ? ".local/bin/orca-server"))
++ expect "the server listens on loopback unless the machine's entry says otherwise" (command loopback) "serve --supervise --no-pairing --port 6768 --bind 127.0.0.1"
++ expect "the machine's entry sets address and port" (command alarmed) "serve --supervise --no-pairing --port 7000 --bind 0.0.0.0"
++ holds "the server never starts from the AppImage" (!lib.hasInfix "AppImage" (start alarmed))
++ holds "no unit touches the Orca profile before the takeover" (lib.all (name: owned (units alarmed).${name}) [ "orca-server" "orca-server-alarm" "orca-server-login" ])
++ holds "the server is the form that serves SSH hosts and reads the keyring" (lib.elem "ORCA_SERVE_RUNTIME=electron" (lib.toList (server loopback).Service.Environment))
++ holds "a server that lost its supervisor is stopped before the next start" (lib.hasSuffix "orca-server quit-leftover" (server loopback).Service.ExecStopPost)
++ expect "a stopped server leaves its chats running" (lib.toList (server alarmed).Service.KillMode) [ "process" ]
++ expect "without an alarm URL there is no alarm" ((units loopback) ? orca-server-alarm) false
++ holds "the server starts at boot, through linger" (lib.hasInfix "loginctl enable-linger" ((home loopback).dotfiles.root.orca-server.script or ""))
