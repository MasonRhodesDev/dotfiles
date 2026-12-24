label=org.nix-community.home.hammerspoon
session=gui/$(id -u)

ask() { timeout 5 "$HAMMERSPOON_APP/Contents/Frameworks/hs/hs" -a -c "$1" < /dev/null 2> /dev/null | tail -n 1; }

agent_pid() { launchctl print "$session/$label" 2> /dev/null | sed -n 's/^	pid = //p'; }

is_the_agents_only_copy() {
  local running
  running=$(pgrep -x Hammerspoon) && [ "$running" = "$(agent_pid)" ]
}

shortcuts_on() {
  is_the_agents_only_copy \
    && [ "$(ask 'return not Reloading and Tap and (Tap:isEnabled() or not hs.accessibilityState(false)) and "on" or "off"')" = on ]
}

is_the_installed_version() {
  local installed
  installed=$(PlistBuddy -c 'Print :CFBundleShortVersionString' "$HAMMERSPOON_APP/Contents/Info.plist") \
    && [ "$(ask 'return hs.processInfo.version')" = "$installed" ]
}

can_reload() { is_the_agents_only_copy && is_the_installed_version; }

within() {
  local seconds=$1 deadline
  shift
  deadline=$(($(date +%s) + seconds))
  until "$@"; do
    [ "$(date +%s)" -lt "$deadline" ] || return 1
    sleep 0.5
  done
}

reload() {
  if within 5 can_reload; then
    if [ "$(ask 'Reloading = hs.timer.doAfter(1, hs.reload) return "reloading"')" = reloading ]; then
      sleep 3
      if within 15 shortcuts_on; then return 0; fi
    fi
    echo "Hammerspoon did not come back from a reload. Restarting it."
  fi
  pkill -x Hammerspoon || true
  launchctl kickstart -k "$session/$label" || true
  within 30 shortcuts_on
}

launchctl print "$session" > /dev/null 2>&1 || exit 0

case $1 in
  reload) reload ;;
  check) within 5 shortcuts_on ;;
esac || {
  echo "The keyboard shortcuts are off, because Hammerspoon is not running the keymap." >&2
  echo "If the end of ~/Library/Logs/hammerspoon.log says it waits for Cmd and Opt, touch the trackpad or tap both keys. It then starts by itself." >&2
  exit 1
}
