#!/bin/bash
# Checks the signature of every signed part of an archived TallySeam.app: Apple Distribution, the right
# team, its own provisioning profile, exactly the App Groups in Entitlements/, and no debugging.
# Used by .github/workflows/testflight.yml after tools/ci_verify_app.sh, before anything is uploaded.
#
# Usage: bash tools/ci_verify_signature.sh <path to TallySeam.app>
# Needs EXPECTED_BUNDLE_ID, APPLE_TEAM_ID and RUNNER_TEMP in the environment. Runs on macOS only (codesign).
set -euo pipefail

APP="${1:?usage: ci_verify_signature.sh <path to .app>}"
APP="${APP%/}"
: "${EXPECTED_BUNDLE_ID:?set EXPECTED_BUNDLE_ID}" "${APPLE_TEAM_ID:?set APPLE_TEAM_ID}" "${RUNNER_TEMP:?set RUNNER_TEMP}"
TOOLS="$(cd "$(dirname "$0")" && pwd)"
PRODUCTS=$(python3 "$TOOLS/ci_products.py" table)
# Removed with the rest by tools/ci_signing_cleanup.sh.
WORK="$RUNNER_TEMP/release/entitlements"
mkdir -p "$WORK"
FAIL=0
COUNT=0
error() { echo "::error title=Signature::$1"; FAIL=1; }

while IFS=$'\t' read -r KEY TARGET PLACE _BUNDLE _PLATFORM _SECRET _SETTING; do
  COUNT=$((COUNT + 1))
  DIR="$APP"
  [ "$PLACE" = "." ] || DIR="$APP/$PLACE"
  codesign --verify --strict --verbose=2 "$DIR" || { error "$TARGET: the signature is not valid"; continue; }
  INFO=$(codesign -d --verbose=2 "$DIR" 2>&1)
  echo "$INFO" | grep -q "^Authority=Apple Distribution:" || error "$TARGET is not signed with an Apple Distribution certificate"
  echo "$INFO" | grep -qx "TeamIdentifier=$APPLE_TEAM_ID" || error "$TARGET is not signed for team $APPLE_TEAM_ID"
  test -f "$DIR/embedded.mobileprovision" || error "$TARGET has no embedded.mobileprovision"
  codesign -d --entitlements - --xml "$DIR" > "$WORK/$KEY.plist" 2>/dev/null \
    || { error "$TARGET: its entitlements could not be read"; continue; }
  python3 "$TOOLS/ci_products.py" entitlements "$KEY" "$WORK/$KEY.plist" || FAIL=1
done <<< "$PRODUCTS"
[ "$FAIL" = 0 ] || exit 1
echo "::notice title=Signatures verified::$COUNT parts: Apple Distribution, team $APPLE_TEAM_ID, the App Groups in Entitlements/, no get-task-allow"
