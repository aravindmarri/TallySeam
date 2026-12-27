#!/bin/sh
# Pictures of TallySeam on Apple Watch: installs a Debug build of the watch app on a small and a large watch simulator,
# opens it in each state (TallySeamWatch/WatchDemo.swift, made-up figures) and saves one PNG for each.
#
#   sh tools/ci_watch_screens.sh <TallySeamWatch.app> [output folder]
#
# Build the app first, for example:
#   xcodebuild build -project TallySeam.xcodeproj -scheme TallySeamWatch -configuration Debug \
#     -destination "generic/platform=watchOS Simulator" -derivedDataPath build/WatchData CODE_SIGNING_ALLOWED=NO
#   sh tools/ci_watch_screens.sh build/WatchData/Build/Products/Debug-watchsimulator/TallySeamWatch.app build/watch-screens
#
# The simulators are created here and deleted at the end. A Mac with Xcode only.
set -eu

APP=${1:?"Usage: sh tools/ci_watch_screens.sh <TallySeamWatch.app> [output folder]"}
OUT=${2:-build/watch-screens}
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Info.plist")
mkdir -p "$OUT"

UDID=""
cleanup() {
  if [ -n "$UDID" ]; then
    xcrun simctl shutdown "$UDID" >/dev/null 2>&1 || true
    xcrun simctl delete "$UDID" >/dev/null 2>&1 || true
    UDID=""
  fi
}
trap cleanup EXIT INT TERM

# The newest watchOS this Xcode can run, and a device of the wanted size: "<device type> <runtime> <mm>".
pick() {
  SDK=$(xcrun --sdk watchsimulator --show-sdk-version) SIZES=$1 python3 - <<'PY'
import json, os, re, subprocess, sys
def simctl(kind):
    return json.loads(subprocess.check_output(["xcrun", "simctl", "list", kind, "--json"]))[kind]
def version(text):
    return [int(p) for p in text.split(".")]
sdk = version(os.environ["SDK"])
runtimes = [r for r in simctl("runtimes") if r.get("isAvailable") and "watchOS" in r["name"] and version(r["version"])[:2] <= sdk[:2]]
runtimes.sort(key=lambda r: version(r["version"]), reverse=True)
for runtime in runtimes:
    supported = {d["identifier"] for d in runtime.get("supportedDeviceTypes", [])}
    for size in os.environ["SIZES"].split():
        for device in reversed(simctl("devicetypes")):
            if re.search(r"Watch.*\(?" + size + "mm", device["name"]) and (not supported or device["identifier"] in supported):
                print(device["identifier"], runtime["identifier"], size)
                sys.exit()
sys.exit("No watch simulator of " + os.environ["SIZES"] + " mm")
PY
}

shoot() { # <picture> <state>
  xcrun simctl terminate "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
  xcrun simctl launch "$UDID" "$BUNDLE_ID" "--tallyseam-watch-demo=$2" >/dev/null
  sleep "${SETTLE:-5}"
  xcrun simctl io "$UDID" screenshot --type=png "$OUT/$1-$SIZE.png" >/dev/null
  echo "$OUT/$1-$SIZE.png"
}

for sizes in "40 41 42" "49 46 45"; do
  # shellcheck disable=SC2046
  set -- $(pick "$sizes")
  SIZE=$3mm
  UDID=$(xcrun simctl create "TallySeam Watch $SIZE" "$1" "$2")
  xcrun simctl boot "$UDID"
  xcrun simctl bootstatus "$UDID" -b
  xcrun simctl install "$UDID" "$APP"

  shoot fc-13-watch-home home
  shoot fc-13b-watch-home-amounts-hidden home-dark-hidden
  shoot fc-13c-watch-home-locked locked
  shoot fc-13g-watch-home-progress home-progress
  shoot fc-13d-watch-home-empty empty
  shoot fc-13e-watch-home-earlier-day stale
  shoot fc-13f-watch-home-over-today home-over
  shoot fc-14-watch-expense capture-expense
  shoot fc-15-watch-income capture-income
  shoot fc-16-watch-keypad keypad
  shoot fc-17-watch-delivered sent
  shoot fc-17b-watch-waiting waiting
  shoot fc-17c-watch-not-sent failed
  shoot fc-17d-watch-pending pending
  shoot fc-18-watch-complications complications
  shoot fc-18b-watch-complications-private complications-private

  # The App Store set, from the large watch only: opaque copies of pictures taken above.
  if [ "$SIZE" = 49mm ]; then
    mkdir -p "$OUT/app-store"
    for pair in 01-today:fc-13-watch-home 02-amount:fc-16-watch-keypad 03-expense:fc-14-watch-expense \
                04-delivered:fc-17-watch-delivered 05-waiting:fc-17d-watch-pending; do
      sips -s format jpeg -s formatOptions 100 "$OUT/${pair#*:}-$SIZE.png" --out "$OUT/app-store/tmp.jpg" >/dev/null
      sips -s format png "$OUT/app-store/tmp.jpg" --out "$OUT/app-store/${pair%%:*}.png" >/dev/null
    done
    rm -f "$OUT/app-store/tmp.jpg"
    sips -g pixelWidth -g pixelHeight -g hasAlpha "$OUT"/app-store/*.png
  fi

  # The largest text the simulator offers. Older versions can't change it for a watch; then there is no picture.
  if xcrun simctl ui "$UDID" content_size accessibility-extra-extra-extra-large >/dev/null 2>&1; then
    shoot fc-13g-watch-home-largest-text home
    shoot fc-14b-watch-expense-largest-text capture-expense
    shoot fc-16b-watch-keypad-largest-text keypad
  else
    echo "This simulator can't change the text size: no pictures with the largest text."
  fi
  cleanup
done
