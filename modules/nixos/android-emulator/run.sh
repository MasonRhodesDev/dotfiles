usage() {
  cat >&2 <<'TXT'
usage: android-emulator-run COMMAND [ARGS...]

Boots a new headless Android emulator, runs COMMAND with ANDROID_SERIAL set to
it, then stops and deletes the emulator. Exits with COMMAND's status.

The emulator, adb and COMMAND share a private network. They reach the internet,
but nothing on the host's localhost, and the host cannot reach them. Any number
of runs can use the same ports.

  ANDROID_EMULATOR_DEVICE         hardware profile (pixel_9a)
  ANDROID_EMULATOR_MEMORY_MIB     memory of the device (2560)
  ANDROID_EMULATOR_CORES          CPU cores of the device (4)
  ANDROID_EMULATOR_BOOT_SECONDS   how long it may take to boot (300)
  ANDROID_EMULATOR_IDLE_SECONDS   how long to wait after that for the first-boot
                                  work to end, then go on anyway (180)
  ANDROID_EMULATOR_LOG            copy the emulator's log to this file
TXT
  exit 2
}

if [ "${ANDROID_EMULATOR_INSIDE:-}" != 1 ]; then
  [ $# -gt 0 ] || usage
  case $1 in -h | --help) usage ;; esac
  [ -r /dev/kvm ] && [ -w /dev/kvm ] || { echo "android-emulator-run: cannot open /dev/kvm" >&2; exit 1; }
  ANDROID_EMULATOR_INSIDE=1 exec pasta --quiet --config-net \
    --tcp-ports none --udp-ports none --tcp-ns none --udp-ns none --no-map-gw -- \
    unshare --user --map-user="$(id -u)" --map-group="$(id -g)" -- "$0" "$@"
fi
unset ANDROID_EMULATOR_INSIDE

state=${XDG_CACHE_HOME:-$HOME/.cache}/android-emulator
mkdir -p "$state"
run=$(mktemp -d "$state/run-XXXXXXXX")
log=$run/emulator.log
adb=$EMULATOR_SDK/platform-tools/adb
emulator=

finish() {
  status=$?
  trap - EXIT
  if [ -n "$emulator" ]; then
    kill "$emulator" 2> /dev/null || true
    timeout 20 tail --pid="$emulator" -f /dev/null || kill -KILL "$emulator" 2> /dev/null || true
  fi
  "$adb" kill-server > /dev/null 2>&1 || true
  [ -z "${ANDROID_EMULATOR_LOG:-}" ] || cp "$log" "$ANDROID_EMULATOR_LOG" || true
  rm -rf "$run"
  exit "$status"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

on_device_sdk() {
  env ANDROID_HOME="$EMULATOR_SDK" ANDROID_SDK_ROOT="$EMULATOR_SDK" ANDROID_USER_HOME="$run" ANDROID_AVD_HOME="$run/avd" "$@"
}

idle_percent() {
  timeout 30 "$adb" shell 'head -n 1 /proc/stat; sleep 3; head -n 1 /proc/stat' 2> /dev/null | awk '
    { total = 0; for (i = 2; i <= 9; i++) total += $i }
    NR == 1 { total0 = total; idle0 = $5 }
    NR == 2 && total > total0 { percent = int(100 * ($5 - idle0) / (total - total0)) }
    END { print percent + 0 }'
}

mkdir "$run/avd"
echo no | on_device_sdk "$EMULATOR_SDK/../../bin/avdmanager" create avd --name headless \
  --package "$EMULATOR_IMAGE" --device "${ANDROID_EMULATOR_DEVICE:-pixel_9a}" > "$log" 2>&1 || { cat "$log" >&2; exit 1; }

export ANDROID_SERIAL=emulator-5554
export PATH="$PATH:$EMULATOR_SDK/platform-tools"
"$adb" start-server > /dev/null 2>&1
on_device_sdk "$EMULATOR_SDK/emulator/emulator" -avd headless -port 5554 \
  -no-window -no-audio -no-boot-anim -no-snapshot -no-metrics -gpu swiftshader_indirect \
  -memory "${ANDROID_EMULATOR_MEMORY_MIB:-2560}" -cores "${ANDROID_EMULATOR_CORES:-4}" >> "$log" 2>&1 &
emulator=$!

deadline=$((SECONDS + ${ANDROID_EMULATOR_BOOT_SECONDS:-300}))
until [ "$(timeout 10 "$adb" shell getprop sys.boot_completed 2> /dev/null | tr -d '\r')" = 1 ]; do
  if ! kill -0 "$emulator" 2> /dev/null; then
    tail -n 40 "$log" >&2
    echo "android-emulator-run: the emulator exited before it booted" >&2
    exit 1
  fi
  if [ "$SECONDS" -ge "$deadline" ]; then
    tail -n 40 "$log" >&2
    echo "android-emulator-run: the emulator did not boot in ${ANDROID_EMULATOR_BOOT_SECONDS:-300} seconds" >&2
    exit 1
  fi
  sleep 1
done
echo "android-emulator-run: $ANDROID_SERIAL booted in $SECONDS seconds" >&2

deadline=$((SECONDS + ${ANDROID_EMULATOR_IDLE_SECONDS:-180}))
idle_samples=0
while [ "$idle_samples" -lt 3 ] && [ "$SECONDS" -lt "$deadline" ]; do
  if [ "$(idle_percent)" -ge 60 ]; then idle_samples=$((idle_samples + 1)); else idle_samples=0; fi
done
if [ "$idle_samples" -eq 3 ]; then
  echo "android-emulator-run: idle after $SECONDS seconds" >&2
else
  echo "android-emulator-run: still busy after $SECONDS seconds, going on" >&2
fi

"$@"
