{ pkgs, evalHome, root }:
let
  inherit (pkgs) lib;
  built = remoteScreen: (evalHome {
    modules = [{ dotfiles.root.remote-screen = root { inherit lib; machine.private = remoteScreen; }; }];
  }).config.dotfiles;
  settings = {
    address = "192.0.2.10";
    clients = [ "192.0.2.20" "192.0.2.21" ];
    monitor = { connector = "DP-1"; x = 1920; width = 2560; height = 1440; };
    desktop = { width = 4480; height = 1440; };
  };
  program = remoteScreen: "${(built remoteScreen).rootApplyScratch}/bin/dotfiles-root-apply";
  given = program { remoteScreen = settings; };
  moved = program { remoteScreen = settings // { monitor = settings.monitor // { connector = "DP-2"; }; }; };
  apple = program { remoteScreen = settings // { appleKeys = true; }; };
  without = program { };
  refused = builtins.tryEval (builtins.deepSeq (root { inherit lib; machine.private.remoteScreen = settings // { clients = [ ]; }; }) true);
in
assert !refused.success;
pkgs.runCommand "remote-screen" { } ''
  export DOTFILES_ROOT_PREFIX=$TMPDIR/root FAKE=$TMPDIR/fake
  mkdir -p "$DOTFILES_ROOT_PREFIX/etc" "$FAKE/bin"
  echo ID=arch > "$DOTFILES_ROOT_PREFIX/etc/os-release"
  for name in pacman chown; do printf '#!/bin/sh\nexit 0\n' > "$FAKE/bin/$name"; done
  cat > "$FAKE/bin/systemctl" <<'EOF'
  #!${pkgs.runtimeShell}
  echo "$*" >> "$FAKE/calls"
  server=reframe-server@remote-screen.service
  case $* in
    "disable --now $server"*)
      [ ! -e "$FAKE/cannot-disable" ] || exit 1
      rm -f "$FAKE/running"
      ;;
    "enable --now $server" | "restart $server" | try-restart*"$server"*)
      [ "$1" != try-restart ] || [ -e "$FAKE/running" ] || exit 0
      [ "$1" != enable ] || [ ! -e "$FAKE/running" ] || exit 0
      rm -f "$FAKE/running"
      while read -r before; do
        before=$(sed "s|^+||; s|^/usr/bin/grep|grep|; s|^/usr/local|${pkgs.runtimeShell} $DOTFILES_ROOT_PREFIX/usr/local|; s| /etc/| $DOTFILES_ROOT_PREFIX/etc/|" <<< "$before")
        $before || exit 1
      done < <(sed -n 's/^ExecStartPre=//p' "$DOTFILES_ROOT_PREFIX/etc/systemd/system/$server.d/config.conf")
      touch "$FAKE/running"
      ;;
  esac
  EOF
  chmod +x "$FAKE/bin"/*
  export PATH=$FAKE/bin:$PATH
  config=$DOTFILES_ROOT_PREFIX/etc/reframe/remote-screen.conf
  socket=$DOTFILES_ROOT_PREFIX/etc/systemd/system/remote-screen.socket
  failures=0
  fail() { echo "FAIL $1"; failures=$((failures + 1)); }
  line() { grep -qxF -- "$2" "$1" || fail "no line '$2' in $1"; }
  safe() { grep -qxF ip=127.0.0.1 "$config" && grep -q '^password=.' "$config"; }
  never_open() { [ ! -e "$FAKE/running" ] || safe || fail "$1: the server runs without a complete config"; }
  password() { sed -n 's/^password=//p' "$config"; }

  printf '#!/bin/sh\nexit 1\n' > "$FAKE/bin/chown"
  if ${given} > said 2>&1; then fail "a config that cannot be written fails the switch"; fi
  [ ! -e "$FAKE/running" ] || fail "no config, no server"
  [ ! -e "$config" ] || fail "a failed write leaves no config"
  printf '#!/bin/sh\nexit 0\n' > "$FAKE/bin/chown"

  ${given} > said 2>&1 || { cat said; fail "the first run"; }
  [ -e "$FAKE/running" ] || fail "the first run starts the server"
  line "$socket" ListenStream=192.0.2.10:5900
  line "$socket" BindToDevice=tailscale0
  line "$socket" IPAddressDeny=any
  line "$socket" "IPAddressAllow=192.0.2.20 192.0.2.21"
  line "$config" ip=127.0.0.1
  line "$config" connector=DP-1
  [ "$(stat -c %a "$config")" = 640 ] || fail "only root and ReFrame read the password"
  first=$(password)
  [[ $first =~ ^[A-Za-z0-9]{8}$ ]] || fail "the first run makes a password"
  ! grep -qF -- "$first" said || fail "the password is not printed"
  [ "$(grep -n 'enable --now' "$FAKE/calls" | head -n 1 | cut -d: -f1)" -gt "$(grep -n 'daemon-reload' "$FAKE/calls" | head -n 1 | cut -d: -f1)" ] || fail "systemd reads the units before they start"

  ${moved} > said 2>&1 || { cat said; fail "a changed monitor"; }
  line "$config" connector=DP-2
  [ "$(password)" = "$first" ] || fail "a change keeps the password"

  xkb=$DOTFILES_ROOT_PREFIX/etc/xkb
  setting() { sed -n "s/^$1=//p" "$config"; }
  types() {
    XKB_CONFIG_EXTRA_PATH=$xkb ${pkgs.libxkbcommon}/bin/xkbcli how-to-type --keysym "$1" \
      --rules "$(setting rules)" --layout "$(setting layout)" --options "$(setting options)" > typed 2>&1 || { cat typed; fail "no keymap for $1"; }
    awk '/^[0-9]+ .* 1 +\[ \]$/ { print $2 }' typed
  }
  arrives() { [ "$(types "$1")" = "$2" ] || { cat typed; fail "$3: $1 is not $2 but '$(types "$1")'"; }; }
  arrives Alt_L LALT "without appleKeys"
  [ ! -e "$xkb/rules/remote-screen" ] || fail "without appleKeys there is no keymap file"

  ${apple} > said 2>&1 || { cat said; fail "appleKeys"; }
  arrives Alt_L LWIN "appleKeys, Cmd"
  arrives Meta_L LALT "appleKeys, Option"
  arrives Control_L LCTL "appleKeys, Ctrl"
  arrives l AC09 "appleKeys, a letter"
  [ "$(password)" = "$first" ] || fail "appleKeys keeps the password"

  ${moved} > said 2>&1 || { cat said; fail "appleKeys taken away"; }
  [ ! -e "$xkb/rules/remote-screen" ] && [ ! -e "$xkb/symbols/remote-screen" ] || fail "taking appleKeys away removes its keymap"
  arrives Alt_L LALT "appleKeys taken away"

  rm "$config"
  ${moved} > said 2>&1 || { cat said; fail "a config deleted by hand"; }
  line "$config" connector=DP-2
  [[ $(password) =~ ^[A-Za-z0-9]{8}$ && $(password) != "$first" ]] || fail "a deleted config comes back with a new password"
  never_open "a config deleted by hand"

  template=$DOTFILES_ROOT_PREFIX/etc/reframe/remote-screen.template
  server=reframe-server@remote-screen.service
  cp "$template" whole
  cp "$config" good
  refuses() {
    if systemctl restart "$server" > said 2>&1; then fail "$1: the server starts"; fi
    never_open "$1"
    [ ! -e "$config.new" ] || fail "$1: a part of a config is left"
  }
  damaged() {
    refuses "$1"
    cmp -s "$config" good || fail "$1: the good config is replaced"
    rm "$config"
    refuses "$1, with no config"
    [ ! -e "$config" ] || fail "$1: an incomplete config is put in place"
    cp good "$config"
    cp whole "$template"
  }
  : > "$template"; damaged "an empty template"
  sed '/^\[vnc\]$/,$d' whole > "$template"; damaged "a template cut off before [vnc]"
  sed '/^password=$/,$d' whole > "$template"; damaged "a template cut off before the password"
  sed '/^port=/,$d' whole > "$template"; damaged "a template cut off after the password"
  rm "$template"; damaged "no template"

  incomplete() {
    before=$(cat "$config")
    if ${pkgs.runtimeShell} ${./write-config} "$(sha256sum < "$template" | cut -d ' ' -f 1)" > said 2>&1; then fail "$1: write-config accepts it"; fi
    [ "$(cat "$config")" = "$before" ] || fail "$1: the config is replaced"
    cp whole "$template"
    cp good "$config"
  }
  : > "$template"; incomplete "an empty template with its own checksum"
  sed '/^\[vnc\]$/,$d' whole > "$template"; incomplete "a template without [vnc] with its own checksum"
  sed '/^password=$/,$d' whole > "$template"; incomplete "a template without a password with its own checksum"
  sed '/^ip=/d' whole > "$template"; incomplete "a template without an address with its own checksum"
  sed 's/^ip=.*/ip=0.0.0.0/' whole > "$template"; incomplete "a template with an open address with its own checksum"
  sed '/^\[vnc\]$/d' whole > "$template"; incomplete "a template with the address in another section"
  echo password=second >> "$config"; incomplete "two passwords"
  sed -i 's/^password=.*/password=a\\q/' "$config"; incomplete "a password with a backslash"

  cp "$DOTFILES_ROOT_PREFIX/usr/local/libexec/dotfiles-remote-screen-config" program
  : > "$DOTFILES_ROOT_PREFIX/usr/local/libexec/dotfiles-remote-screen-config"
  : > "$config"
  refuses "an empty program and an empty config"
  cp program "$DOTFILES_ROOT_PREFIX/usr/local/libexec/dotfiles-remote-screen-config"

  : > "$config"
  systemctl restart "$server" || fail "an empty config is written again"
  never_open "an empty config"
  [ -e "$FAKE/running" ] || fail "the server starts again after the repair"

  line "$FAKE/calls" "enable --now remote-screen.socket"
  wanted=$DOTFILES_ROOT_PREFIX/etc/systemd/system/sys-subsystem-net-devices-tailscale0.device.wants/remote-screen.socket
  mkdir -p "''${wanted%/*}"
  ln -s "$socket" "$wanted"
  touch "$FAKE/cannot-disable"
  if ${without} > said 2>&1; then fail "a server that cannot be disabled fails the switch"; fi
  never_open "a server that cannot be disabled"
  rm "$FAKE/cannot-disable"

  ${given} > said 2>&1 || { cat said; fail "the option given again"; }
  mkdir -p "''${wanted%/*}"
  ln -sf "$socket" "$wanted"
  ${without} > said 2>&1 || { cat said; fail "the option taken away"; }
  [ ! -e "$config" ] && [ ! -e "$socket" ] || fail "taking the option away removes the config and the port"
  [ ! -e "$FAKE/running" ] || fail "taking the option away stops the server"
  line "$FAKE/calls" "stop remote-screen.socket remote-screen.service"
  ! grep -q 'disable.* remote-screen.socket' "$FAKE/calls" || fail "systemd cannot disable a unit whose file is gone"
  [ ! -L "$wanted" ] || fail "taking the option away removes the link that opens the port at boot"
  for unit in reframe@remote-screen.socket reframe-server@remote-screen.service; do
    line "$FAKE/calls" "disable --now $unit"
  done

  [ "$failures" = 0 ]
  touch $out
''
