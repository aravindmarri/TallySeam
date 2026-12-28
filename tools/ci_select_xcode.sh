#!/bin/sh
# Selects the pinned Xcode so every job builds with the same toolchain. A newer Xcode on the
# runner image is never picked up by surprise. codeql.yml pins an older one, because CodeQL's
# Swift analysis supports only Xcode 26 or earlier. To update: change XCODE_VERSION in the workflows.
set -eu
: "${XCODE_VERSION:?set XCODE_VERSION}"
X="/Applications/Xcode_${XCODE_VERSION}.app"
if [ ! -d "$X" ]; then
  echo "::error::Xcode $XCODE_VERSION is not installed on this runner. Installed:"
  ls -d /Applications/Xcode_*.app || true
  exit 1
fi
sudo xcode-select -s "$X/Contents/Developer"
xcodebuild -version
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
if [ -d "$SDK/System/Library/Frameworks/FoundationModels.framework" ]; then
  echo "::notice title=Apple Intelligence::FoundationModels is in the iOS SDK ($(xcodebuild -version | head -1)); the on-device model can be used"
else
  echo "::warning title=Apple Intelligence::FoundationModels is not in this SDK ($(xcodebuild -version | head -1)); the app is built without Apple Intelligence"
fi
