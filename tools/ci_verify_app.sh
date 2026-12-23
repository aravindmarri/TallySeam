#!/bin/bash
# Checks that a built TallySeam.app, with the widgets, the Share extension, the Apple Watch app and its
# complications inside it, is a real device build that is ready for the App Store.
# Used by .github/workflows/ios-build.yml (unsigned IPA) and .github/workflows/testflight.yml
# (signed release archive), so both builds get exactly the same checks.
#
# Usage: bash tools/ci_verify_app.sh <path to TallySeam.app> [path to the .ipa that contains it]
# Needs EXPECTED_BUNDLE_ID in the environment. Runs on macOS only (plutil, lipo, vtool, otool).
# The parts, their places and their bundle IDs come from tools/ci_products.py.
set -euo pipefail

APP="${1:?usage: ci_verify_app.sh <path to .app> [ipa]}"
APP="${APP%/}"
IPA="${2:-}"
: "${EXPECTED_BUNDLE_ID:?set EXPECTED_BUNDLE_ID}"
SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/null}"
TOOLS="$(cd "$(dirname "$0")" && pwd)"
PRODUCTS=$(python3 "$TOOLS/ci_products.py" table)
PLIST="$APP/Info.plist"
BIN="$APP/TallySeam"
FAIL=0

error() { echo "::error title=App verification::$1"; FAIL=1; }
# One value of a property list, or "missing" (plutil may print its complaint where the value goes).
value() {
  if OUT=$(plutil -extract "$2" raw "$1" 2>/dev/null); then printf '%s\n' "$OUT"; else echo missing; fi
}

test -f "$BIN" || { echo "::error::$BIN missing"; exit 1; }
test -f "$PLIST" || { echo "::error::$PLIST missing"; exit 1; }
VERSION=$(value "$PLIST" CFBundleShortVersionString)
BUILD=$(value "$PLIST" CFBundleVersion)

# ---- Every part: device build, bundle ID, version, frameworks, privacy manifest, no debug-only code ----
ROWS=""
COUNT=0
while IFS=$'\t' read -r KEY TARGET PLACE BUNDLE PLATFORM _SECRET _SETTING; do
  COUNT=$((COUNT + 1))
  DIR="$APP"
  [ "$PLACE" = "." ] || DIR="$APP/$PLACE"
  INFO="$DIR/Info.plist"
  EXE="$DIR/$TARGET"
  if [ ! -f "$EXE" ] || [ ! -f "$INFO" ]; then
    error "$TARGET is not in the app: $PLACE has no program or no Info.plist"
    continue
  fi
  if [ "$PLATFORM" = watchos ]; then
    SDK=watchos; SUPPORTED=WatchOS; MACHO=WATCHOS
  else
    SDK=iphoneos; SUPPORTED=iPhoneOS; MACHO=IOS
  fi
  ID=$(value "$INFO" CFBundleIdentifier)
  [ "$ID" = "$BUNDLE" ] || error "$TARGET: bundle ID $ID, expected $BUNDLE"
  FOUND=$(value "$INFO" DTPlatformName)
  [ "$FOUND" = "$SDK" ] || error "$TARGET: DTPlatformName is $FOUND, expected $SDK (device)"
  FOUND=$(value "$INFO" CFBundleSupportedPlatforms.0)
  [ "$FOUND" = "$SUPPORTED" ] || error "$TARGET: CFBundleSupportedPlatforms is $FOUND, expected $SUPPORTED"
  FOUND=$(vtool -show-build "$EXE" | awk '/platform/ {print $2}' | sort -u | xargs)
  [ "$FOUND" = "$MACHO" ] || error "$TARGET: Mach-O build platform is $FOUND, expected $MACHO (not the simulator)"
  ARCHS=$(lipo -archs "$EXE")
  echo "$ARCHS" | grep -qw arm64 || error "$TARGET: architectures are '$ARCHS', expected arm64"
  echo "$ARCHS" | grep -qw x86_64 && error "$TARGET: contains x86_64 (simulator slice)"
  # Apple Watch Series 4 to 8 and SE 2 run arm64_32; App Store Connect requires arm64 as well.
  if [ "$PLATFORM" = watchos ]; then
    echo "$ARCHS" | grep -qw arm64_32 || error "$TARGET: architectures are '$ARCHS', expected arm64_32 as well"
  fi
  # App Store Connect refuses an embedded part whose version or build differs from the app's.
  PART_VERSION=$(value "$INFO" CFBundleShortVersionString)
  PART_BUILD=$(value "$INFO" CFBundleVersion)
  [ "$PART_VERSION ($PART_BUILD)" = "$VERSION ($BUILD)" ] \
    || error "$TARGET: version $PART_VERSION ($PART_BUILD), but the app is $VERSION ($BUILD)"
  MIN_OS=$(value "$INFO" MinimumOSVersion)

  LINKED=$(otool -L "$EXE" | awk '/^[[:space:]]/ {print $1}' | sort -u)
  echo "$TARGET links:"; echo "$LINKED"
  if echo "$LINKED" | grep -E '/(Network|NetworkExtension|CloudKit|WebKit|MultipeerConnectivity|SafariServices)\.framework/'; then
    error "$TARGET links a networking or cloud framework"
  fi
  if echo "$LINKED" | grep -vE '^(/System/Library/|/usr/lib/)'; then
    error "$TARGET links a library that is not part of the system"
  fi
  if [ -d "$DIR/Frameworks" ] && [ -n "$(ls -A "$DIR/Frameworks")" ]; then
    error "$TARGET bundles frameworks: $(ls "$DIR/Frameworks" | xargs)"
  fi

  # Exactly one privacy manifest in the root of each bundle: valid, no tracking, no collected data.
  MANIFEST="$DIR/PrivacyInfo.xcprivacy"
  if [ ! -f "$MANIFEST" ]; then
    error "$TARGET has no PrivacyInfo.xcprivacy"
  elif ! plutil -lint "$MANIFEST" >/dev/null; then
    error "$TARGET: PrivacyInfo.xcprivacy is not a valid property list"
  else
    TRACKING=$(value "$MANIFEST" NSPrivacyTracking)
    [ "$TRACKING" = "false" ] || error "$TARGET: NSPrivacyTracking is '$TRACKING', expected false"
    [ "$(value "$MANIFEST" NSPrivacyCollectedDataTypes)" = 0 ] || error "$TARGET: NSPrivacyCollectedDataTypes is not empty"
  fi

  # The diagnostic test actions and every demo launch argument exist only in DEBUG builds.
  if strings -a "$EXE" | grep -E -e "Simulate service failure|Add synthetic crash report|--tallyseam-"; then
    error "$TARGET: debug-only code (diagnostic actions or a demo argument) is in the release binary"
  fi
  ROWS="$ROWS| $TARGET | \`$ID\` | $PART_VERSION ($PART_BUILD) | $FOUND | $ARCHS | $MIN_OS |"$'\n'
done <<< "$PRODUCTS"

# ---- Nothing else is embedded ----
EXPECTED_PLACES=$(printf '%s\n' "$PRODUCTS" | cut -f3 | grep -vx '\.' | sort)
PLACES=$(cd "$APP" && find . -mindepth 1 \( -name '*.app' -o -name '*.appex' -o -name '*.framework' -o -name '*.dylib' -o -name '*.xctest' \) \
  | sed 's|^\./||' | sort)
[ "$PLACES" = "$EXPECTED_PLACES" ] \
  || error "Embedded parts are: $(echo "$PLACES" | xargs); expected: $(echo "$EXPECTED_PLACES" | xargs)"
MANIFESTS=$(find "$APP" -name '*.xcprivacy' | wc -l | tr -d ' ')
[ "$MANIFESTS" = "$COUNT" ] || error "Found $MANIFESTS privacy manifests, expected one for each of the $COUNT parts"

# ---- What makes each part work: extension points, the watch app's link to the iPhone app, icons ----
extension_point() {
  FOUND=$(value "$APP/$1/Info.plist" NSExtension.NSExtensionPointIdentifier)
  [ "$FOUND" = "$2" ] || error "$1: extension point is $FOUND, expected $2"
}
extension_point PlugIns/TallySeamWidgets.appex com.apple.widgetkit-extension
extension_point PlugIns/TallySeamShare.appex com.apple.share-services
extension_point Watch/TallySeamWatch.app/PlugIns/TallySeamWatchWidgets.appex com.apple.widgetkit-extension
# App Review refuses a Share extension that offers itself for everything.
RULE=$(value "$APP/PlugIns/TallySeamShare.appex/Info.plist" NSExtension.NSExtensionAttributes.NSExtensionActivationRule)
case "$RULE" in
  missing|TRUEPREDICATE) error "TallySeamShare: NSExtensionActivationRule is '$RULE'; name the kinds of files it takes" ;;
esac
WATCH="$APP/Watch/TallySeamWatch.app"
[ "$(value "$WATCH/Info.plist" WKApplication)" = true ] || error "TallySeamWatch: WKApplication is not true"
[ "$(value "$WATCH/Info.plist" WKCompanionAppBundleIdentifier)" = "$EXPECTED_BUNDLE_ID" ] \
  || error "TallySeamWatch: WKCompanionAppBundleIdentifier is not $EXPECTED_BUNDLE_ID"
xcrun assetutil --info "$WATCH/Assets.car" 2>/dev/null | grep -q '"AppIcon"' \
  || error "TallySeamWatch has no AppIcon in its Assets.car"

# ---- The iPhone app: name, icon and Apple Intelligence (FoundationModels must be weak-linked) ----
DISPLAY_NAME=$(value "$PLIST" CFBundleDisplayName)
ICON=$(value "$PLIST" CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName)
[ "$ICON" = "AppIcon" ] && [ -f "$APP/Assets.car" ] || error "App icon missing (icon name '$ICON')"
[ "$DISPLAY_NAME" = "TallySeam" ] || error "Display name is $DISPLAY_NAME, expected TallySeam"
if otool -L "$BIN" | grep -q '/FoundationModels.framework/'; then
  otool -l "$BIN" | grep -B3 FoundationModels.framework | grep -q LC_LOAD_WEAK_DYLIB \
    || error "FoundationModels must be weak-linked so the app runs on iOS before 26"
  AI="weak-linked"
else
  AI="not included"
fi

# ---- Info.plist keys App Review needs ----
for KEY in NSCameraUsageDescription NSPhotoLibraryAddUsageDescription NSFaceIDUsageDescription NSMicrophoneUsageDescription NSSpeechRecognitionUsageDescription; do
  TEXT=$(value "$PLIST" "$KEY")
  [ -n "$TEXT" ] && [ "$TEXT" != missing ] || error "Info.plist has no $KEY"
done
plutil -extract UILaunchScreen xml1 -o - "$PLIST" >/dev/null 2>&1 || error "Info.plist has no UILaunchScreen"
# The static launch screen is the brand colour the launch animation starts on (TallySeam/Info.plist,
# merged with the generated keys), and that colour must be in the compiled asset catalog.
LAUNCH_COLOR=$(value "$PLIST" UILaunchScreen.UIColorName)
[ "$LAUNCH_COLOR" = "LaunchBackground" ] || error "UILaunchScreen.UIColorName is '$LAUNCH_COLOR', expected LaunchBackground"
xcrun assetutil --info "$APP/Assets.car" 2>/dev/null | grep -q '"LaunchBackground"' \
  || error "Assets.car has no LaunchBackground colour"
plutil -extract UIApplicationSceneManifest xml1 -o - "$PLIST" >/dev/null 2>&1 || error "Info.plist has no UIApplicationSceneManifest"
ENCRYPTION=$(value "$PLIST" ITSAppUsesNonExemptEncryption)
[ "$ENCRYPTION" = "false" ] || error "ITSAppUsesNonExemptEncryption is '$ENCRYPTION', expected false"
CAPABILITIES=$(plutil -extract UIRequiredDeviceCapabilities xml1 -o - "$PLIST" 2>/dev/null || true)
echo "$CAPABILITIES" | grep -qE '<string>arm64</string>|<key>arm64</key>' \
  || error "UIRequiredDeviceCapabilities does not contain arm64"
[ "$FAIL" = 0 ] || exit 1

# ---- Report ----
if [ -n "$IPA" ]; then
  KIND="IPA"
  SIZE="$(wc -c < "$IPA" | tr -d ' ') bytes"
else
  KIND="App"
  SIZE="$(du -sk "$APP" | awk '{print $1}') KB (app folder)"
fi
echo "::notice title=$KIND verified::name=$DISPLAY_NAME, icon=$ICON, appleIntelligence=$AI, bundleId=$EXPECTED_BUNDLE_ID, version=$VERSION ($BUILD), parts=$COUNT, size=$SIZE, privacyManifests=ok"
{
  echo "## $KIND verification"
  echo
  echo "| Part | Bundle ID | Version (build) | Platform | Architectures | Minimum OS |"
  echo "|---|---|---|---|---|---|"
  printf '%s' "$ROWS"
  echo
  echo "Device builds, not simulator. One privacy manifest in each part, no tracking and no collected data. No network"
  echo "frameworks and no debug-only code. ITSAppUsesNonExemptEncryption = false. Size: $SIZE."
} >> "$SUMMARY"
