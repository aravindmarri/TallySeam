#!/bin/bash
# Checks that a built TallySeam.app is a real iPhone device build that is ready for the App Store.
# Used by .github/workflows/ios-build.yml (unsigned IPA) and .github/workflows/testflight.yml
# (signed release archive), so both builds get exactly the same checks.
#
# Usage: bash tools/ci_verify_app.sh <path to TallySeam.app> [path to the .ipa that contains it]
# Needs EXPECTED_BUNDLE_ID in the environment. Runs on macOS only (plutil, lipo, vtool, otool).
set -euo pipefail

APP="${1:?usage: ci_verify_app.sh <path to .app> [ipa]}"
IPA="${2:-}"
: "${EXPECTED_BUNDLE_ID:?set EXPECTED_BUNDLE_ID}"
SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/null}"
PLIST="$APP/Info.plist"
BIN="$APP/TallySeam"

test -f "$BIN" || { echo "::error::$BIN missing"; exit 1; }
test -f "$PLIST" || { echo "::error::$PLIST missing"; exit 1; }

# ---- Device build, bundle ID, architecture, linked frameworks ----
BUNDLE_ID=$(plutil -extract CFBundleIdentifier raw "$PLIST")
PLATFORM=$(plutil -extract DTPlatformName raw "$PLIST")
SUPPORTED=$(plutil -extract CFBundleSupportedPlatforms.0 raw "$PLIST")
VERSION=$(plutil -extract CFBundleShortVersionString raw "$PLIST")
BUILD=$(plutil -extract CFBundleVersion raw "$PLIST")
MIN_OS=$(plutil -extract MinimumOSVersion raw "$PLIST")
ARCHS=$(lipo -archs "$BIN")
BUILD_PLATFORM=$(vtool -show-build "$BIN" | awk '/platform/ {print $2; exit}')
LINKED=$(otool -L "$BIN" | tail -n +2 | awk '{print $1}')
echo "$LINKED"
FAIL=0
[ "$BUNDLE_ID" = "$EXPECTED_BUNDLE_ID" ] || { echo "::error::Bundle ID $BUNDLE_ID, expected $EXPECTED_BUNDLE_ID"; FAIL=1; }
[ "$PLATFORM" = "iphoneos" ] || { echo "::error::DTPlatformName is $PLATFORM, expected iphoneos (device)"; FAIL=1; }
[ "$SUPPORTED" = "iPhoneOS" ] || { echo "::error::CFBundleSupportedPlatforms is $SUPPORTED"; FAIL=1; }
[ "$BUILD_PLATFORM" = "IOS" ] || { echo "::error::Mach-O build platform is $BUILD_PLATFORM, expected IOS (not the simulator)"; FAIL=1; }
echo "$ARCHS" | grep -qw arm64 || { echo "::error::Binary architectures are '$ARCHS', expected arm64"; FAIL=1; }
echo "$ARCHS" | grep -qw x86_64 && { echo "::error::Binary contains x86_64 (simulator slice)"; FAIL=1; }
if echo "$LINKED" | grep -E '/(Network|CloudKit|WebKit)\.framework/'; then
  echo "::error::App links a networking or cloud framework"; FAIL=1
fi
if [ -d "$APP/Frameworks" ] && [ -n "$(ls -A "$APP/Frameworks")" ]; then
  echo "::error::App bundles third-party frameworks: $(ls "$APP/Frameworks" | xargs)"; FAIL=1
fi
[ "$FAIL" = 0 ] || exit 1

# ---- Name, icon and Apple Intelligence (FoundationModels must be weak-linked) ----
DISPLAY=$(plutil -extract CFBundleDisplayName raw "$PLIST")
ICON=$(plutil -extract CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName raw "$PLIST" 2>/dev/null || echo none)
[ "$ICON" = "AppIcon" ] && [ -f "$APP/Assets.car" ] || { echo "::error::App icon missing (icon name '$ICON')"; exit 1; }
[ "$DISPLAY" = "TallySeam" ] || { echo "::error::Display name is $DISPLAY, expected TallySeam"; exit 1; }
if echo "$LINKED" | grep -q '/FoundationModels.framework/'; then
  otool -l "$BIN" | grep -B3 FoundationModels.framework | grep -q LC_LOAD_WEAK_DYLIB \
    || { echo "::error::FoundationModels must be weak-linked so the app runs on iOS before 26"; exit 1; }
  AI="weak-linked"
else
  AI="not included"
fi

# ---- Privacy manifest: exactly one, in the app root, valid, no tracking ----
MANIFEST="$APP/PrivacyInfo.xcprivacy"
COUNT=$(find "$APP" -name '*.xcprivacy' | wc -l | tr -d ' ')
[ "$COUNT" = 1 ] && [ -f "$MANIFEST" ] \
  || { echo "::error::Expected exactly one privacy manifest, at $MANIFEST; found $COUNT .xcprivacy file(s)"; FAIL=1; }
if [ -f "$MANIFEST" ]; then
  plutil -lint "$MANIFEST" >/dev/null || { echo "::error::PrivacyInfo.xcprivacy is not a valid property list"; FAIL=1; }
  TRACKING=$(plutil -extract NSPrivacyTracking raw "$MANIFEST" 2>/dev/null || echo missing)
  [ "$TRACKING" = "false" ] || { echo "::error::NSPrivacyTracking is '$TRACKING', expected false"; FAIL=1; }
fi

# ---- Info.plist keys App Review needs ----
for KEY in NSCameraUsageDescription NSFaceIDUsageDescription NSMicrophoneUsageDescription NSSpeechRecognitionUsageDescription; do
  VALUE=$(plutil -extract "$KEY" raw "$PLIST" 2>/dev/null || true)
  [ -n "$VALUE" ] || { echo "::error::Info.plist has no $KEY"; FAIL=1; }
done
plutil -extract UILaunchScreen xml1 -o - "$PLIST" >/dev/null 2>&1 || { echo "::error::Info.plist has no UILaunchScreen"; FAIL=1; }
# The static launch screen is the brand colour the launch animation starts on (TallySeam/Info.plist,
# merged with the generated keys), and that colour must be in the compiled asset catalog.
LAUNCH_COLOR=$(plutil -extract UILaunchScreen.UIColorName raw "$PLIST" 2>/dev/null || echo missing)
[ "$LAUNCH_COLOR" = "LaunchBackground" ] || { echo "::error::UILaunchScreen.UIColorName is '$LAUNCH_COLOR', expected LaunchBackground"; FAIL=1; }
xcrun assetutil --info "$APP/Assets.car" 2>/dev/null | grep -q '"LaunchBackground"' \
  || { echo "::error::Assets.car has no LaunchBackground colour"; FAIL=1; }
plutil -extract UIApplicationSceneManifest xml1 -o - "$PLIST" >/dev/null 2>&1 || { echo "::error::Info.plist has no UIApplicationSceneManifest"; FAIL=1; }
ENCRYPTION=$(plutil -extract ITSAppUsesNonExemptEncryption raw "$PLIST" 2>/dev/null || echo missing)
[ "$ENCRYPTION" = "false" ] || { echo "::error::ITSAppUsesNonExemptEncryption is '$ENCRYPTION', expected false"; FAIL=1; }
CAPABILITIES=$(plutil -extract UIRequiredDeviceCapabilities xml1 -o - "$PLIST" 2>/dev/null || true)
echo "$CAPABILITIES" | grep -qE '<string>arm64</string>|<key>arm64</key>' \
  || { echo "::error::UIRequiredDeviceCapabilities does not contain arm64"; FAIL=1; }

# ---- Debug-only code must not be in a release build ----
# The diagnostic test actions and the screenshot demo launch argument exist only in DEBUG builds.
if strings -a "$BIN" | grep -E -e "Simulate service failure|Add synthetic crash report|--tallyseam-screenshots"; then
  echo "::error::Debug-only code (diagnostic actions or the screenshot demo argument) is in the release binary"; FAIL=1
fi
[ "$FAIL" = 0 ] || exit 1

# ---- Report ----
if [ -n "$IPA" ]; then
  KIND="IPA"
  SIZE="$(stat -f%z "$IPA") bytes"
else
  KIND="App"
  SIZE="$(du -sk "$APP" | awk '{print $1}') KB (app folder)"
fi
echo "::notice title=$KIND verified::name=$DISPLAY, icon=$ICON, appleIntelligence=$AI, bundleId=$BUNDLE_ID, version=$VERSION ($BUILD), platform=$PLATFORM/$BUILD_PLATFORM, archs=$ARCHS, minOS=$MIN_OS, size=$SIZE, privacyManifest=ok"
{
  echo "## $KIND verification"
  echo
  echo "| Check | Value |"
  echo "|---|---|"
  echo "| Bundle ID | \`$BUNDLE_ID\` |"
  echo "| Version (build) | $VERSION ($BUILD) |"
  echo "| Platform | $PLATFORM / $BUILD_PLATFORM (device, not simulator) |"
  echo "| Architectures | $ARCHS |"
  echo "| Minimum iOS | $MIN_OS |"
  echo "| Size | $SIZE |"
  echo "| Privacy manifest | present, no tracking |"
  echo "| Export compliance | ITSAppUsesNonExemptEncryption = false |"
} >> "$SUMMARY"
