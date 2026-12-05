#!/bin/sh
# Installs a pinned XcodeGen release and checks its SHA-256 before use, instead of taking
# whatever version Homebrew has that day. To update: change both values below, taking the
# digest GitHub shows for xcodegen.zip on https://github.com/yonaskolb/XcodeGen/releases.
set -eu
VERSION="2.49.0"
SHA256="ae5598b33a19ad1e23e775d6648f97375c3529c970905f489358a21055b65e53"

DEST="${RUNNER_TEMP:-/tmp}/xcodegen-$VERSION"
mkdir -p "$DEST"
curl -fsSL --retry 3 -o "$DEST/xcodegen.zip" \
  "https://github.com/yonaskolb/XcodeGen/releases/download/$VERSION/xcodegen.zip"
echo "$SHA256  $DEST/xcodegen.zip" | shasum -a 256 -c -
unzip -q -o "$DEST/xcodegen.zip" -d "$DEST"
BIN="$DEST/xcodegen/bin"
test -x "$BIN/xcodegen"
"$BIN/xcodegen" --version
if [ -n "${GITHUB_PATH:-}" ]; then echo "$BIN" >> "$GITHUB_PATH"; fi
