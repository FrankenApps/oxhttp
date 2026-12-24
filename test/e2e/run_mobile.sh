#!/usr/bin/env bash
# Runs the end-to-end tests with oxhttp_flutter on an Android emulator or an
# iOS simulator: builds and starts the test server on this machine, boots an
# emulator or simulator if none is running (and shuts it down afterwards), and
# runs oxhttp_flutter_e2e/integration_test against the server.
#
# Usage: test/e2e/run_mobile.sh android|ios [flutter test options...]
#
# Environment:
#   OXHTTP_E2E_DEVICE  Flutter device id to run on (default: the running
#                      emulator or simulator, else one booted by this script).
#   OXHTTP_E2E_HOST    IP address under which the device reaches this machine
#                      (default: 10.0.2.2 on an Android emulator, 127.0.0.1 on
#                      an iOS simulator). For a physical device, set the LAN IP
#                      of this machine; the server then listens on all
#                      interfaces.
#   ANDROID_AVD        AVD to boot if no Android device is connected
#                      (default: the first one).
#   IOS_SIMULATOR      Name prefix of the simulator to boot if none is booted
#                      (default: iPhone).
set -euo pipefail

platform="${1:-}"
case "$platform" in
  android | ios) shift ;;
  *)
    sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'
    exit 64
    ;;
esac

e2e_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work_dir="$(mktemp -d)"
server_pid=""
started_device=""
system_proxy=false
previous_proxy=""

cleanup() {
  if [[ "$system_proxy" == true ]]; then
    "$adb" -s "$device" shell settings put global http_proxy "$previous_proxy" || true
  fi
  if [[ -n "$server_pid" ]]; then
    kill "$server_pid" 2>/dev/null || true
  fi
  if [[ -n "$started_device" ]]; then
    echo "Shutting down $started_device"
    if [[ "$platform" == android ]]; then
      "$adb" -s "$started_device" emu kill >/dev/null 2>&1 || true
    else
      xcrun simctl shutdown "$started_device" || true
    fi
  fi
  rm -rf "$work_dir"
}
trap cleanup EXIT

# --- Device -------------------------------------------------------------------

device="${OXHTTP_E2E_DEVICE:-}"
if [[ "$platform" == android ]]; then
  sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
  adb="$(command -v adb || echo "$sdk/platform-tools/adb")"
  emulator="$sdk/emulator/emulator"
  host="${OXHTTP_E2E_HOST:-10.0.2.2}"

  if [[ -z "$device" ]]; then
    device="$("$adb" devices | awk 'NR > 1 && $2 == "device" { print $1; exit }')"
  fi
  if [[ -z "$device" ]]; then
    avd="${ANDROID_AVD:-$("$emulator" -list-avds | head -n 1)}"
    if [[ -z "$avd" ]]; then
      echo "No Android device connected and no AVD found. Create one in Android Studio." >&2
      exit 1
    fi
    echo "Booting the Android emulator $avd"
    "$emulator" -avd "$avd" -no-window -no-audio -no-boot-anim -no-snapshot-save \
      >"$work_dir/emulator.log" 2>&1 &
    "$adb" wait-for-device
    device="$("$adb" devices | awk 'NR > 1 && $2 == "device" && /^emulator-/ { print $1; exit }')"
    started_device="$device"
    until [[ "$("$adb" -s "$device" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == 1 ]]; do
      sleep 2
    done
  fi
else
  host="${OXHTTP_E2E_HOST:-127.0.0.1}"
  if [[ -z "$device" ]]; then
    device="$(xcrun simctl list devices booted | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' | head -n 1 || true)"
  fi
  if [[ -z "$device" ]]; then
    # Runtimes are listed oldest first: take the newest matching simulator.
    device="$(xcrun simctl list devices available \
      | grep -E "^ +${IOS_SIMULATOR:-iPhone}" \
      | grep -oE '[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}' | tail -n 1 || true)"
    if [[ -z "$device" ]]; then
      echo "No iOS simulator matching '${IOS_SIMULATOR:-iPhone}' found." >&2
      exit 1
    fi
    echo "Booting the iOS simulator $device"
    xcrun simctl boot "$device"
    started_device="$device"
    xcrun simctl bootstatus "$device" -b >/dev/null
  fi
fi

# --- Server -------------------------------------------------------------------

echo "Building the test server"
server="$(cargo build --manifest-path "$e2e_dir/server/Cargo.toml" \
  --message-format=json-render-diagnostics \
  | grep -oE '"executable":"[^"]+"' | tail -n 1 | cut -d '"' -f 4)"

# An emulator reaches the loopback interface of its host; anything else needs
# the server on all interfaces.
case "$host" in
  127.0.0.1 | 10.0.2.2) bind=127.0.0.1 ;;
  *) bind=0.0.0.0 ;;
esac
"$server" --bind "$bind" --san "$host" >"$work_dir/info.json" &
server_pid=$!
for _ in $(seq 100); do
  [[ -s "$work_dir/info.json" ]] && break
  kill -0 "$server_pid" 2>/dev/null || { echo "The test server exited." >&2; exit 1; }
  sleep 0.1
done
http_port="$(grep -oE '"httpPort":[0-9]+' "$work_dir/info.json" | cut -d : -f 2)"
if [[ -z "$http_port" ]]; then
  echo "The test server did not report its ports." >&2
  exit 1
fi

# An emulator uses the server as its proxy, for the tests of the system proxy. The settings
# of a physical device are not changed.
if [[ "$platform" == android && "$device" == emulator-* ]]; then
  previous_proxy="$("$adb" -s "$device" shell settings get global http_proxy | tr -d '\r')"
  # Android only removes a proxy that is replaced by this value.
  [[ -z "$previous_proxy" || "$previous_proxy" == null ]] && previous_proxy=":0"
  system_proxy=true
  "$adb" -s "$device" shell settings put global http_proxy "$host:$http_port"
fi

# --- Tests --------------------------------------------------------------------

# Runs the suite, also writing a JSON report; extra arguments go to flutter test.
run_tests() {
  flutter test integration_test/e2e_test.dart \
    -d "$device" \
    --dart-define=OXHTTP_E2E_HOST="$host" \
    --dart-define=OXHTTP_E2E_HTTP_PORT="$http_port" \
    --dart-define=OXHTTP_E2E_SYSTEM_PROXY="$system_proxy" \
    --file-reporter "json:$work_dir/report.json" \
    "$@"
}

# Prints what the Android device logged about the app, crashes and killed
# processes since the log was last cleared.
print_device_log() {
  echo "--- Device log ---"
  "$adb" -s "$device" logcat -d -b main,system,crash 2>/dev/null \
    | grep -E 'oxhttp|flutter|AndroidRuntime|DEBUG|lowmemorykiller|lmkd|am_kill|has died' \
    | tail -n 200 || true
  echo "--- End of the device log ---"
}

echo "Running the tests on $device against $host:$http_port"
cd "$e2e_dir/oxhttp_flutter_e2e"
attempts=3
for attempt in $(seq "$attempts"); do
  if [[ "$platform" == android ]]; then
    "$adb" -s "$device" logcat -c 2>/dev/null || true
  fi
  status=0
  run_tests "$@" || status=$?
  [[ "$status" == 0 ]] && exit 0
  if [[ "$platform" == android ]]; then
    print_device_log
  fi
  # On slow machines, flutter can lose the connection to the app it has just
  # launched. No test has run then, so only this failure is worth a retry.
  if ! grep -q 'Failed to start Dart Development Service' "$work_dir/report.json" 2>/dev/null; then
    exit "$status"
  fi
  echo "Lost the connection to the app before the tests started (attempt $attempt of $attempts)."
done
exit "$status"
