#!/bin/bash
# Installs the Apple Distribution certificate and the App Store provisioning profiles for one signed
# release build: one profile for each of the five signed parts (tools/ci_products.py). Used only by
# the sign-and-upload job of .github/workflows/testflight.yml, which runs in the protected
# 'app-store' environment. Maintainer setup: docs/APPLE_SETUP_REQUIRED.md and docs/RELEASE_SIGNING.md.
#
# Reads from the environment (mapped from secrets and variables in the step's env: only):
#   APPLE_DIST_P12_BASE64, APPLE_DIST_P12_PASSWORD, APPLE_TEAM_ID, EXPECTED_BUNDLE_ID, RUNNER_TEMP, and
#   APPSTORE_PROFILE_BASE64 (app), APPSTORE_PROFILE_WIDGETS_BASE64, APPSTORE_PROFILE_SHARE_BASE64,
#   APPSTORE_PROFILE_WATCH_BASE64, APPSTORE_PROFILE_WATCH_WIDGETS_BASE64
# Writes SIGNING_KEYCHAIN, PROFILE_UUIDS and the profile names TALLYSEAM_PROFILE_APP, _WIDGETS, _SHARE,
# _WATCH and _WATCH_WIDGETS (the build settings in project.yml) to $GITHUB_ENV for the later steps.
#
# Secret values are never printed. Every file goes into $RUNNER_TEMP/signing, readable only by this
# user, and tools/ci_signing_cleanup.sh removes it all at the end of the job.
set -euo pipefail
set +x
umask 077

fail() { echo "::error title=Signing setup::$1 See docs/APPLE_SETUP_REQUIRED.md."; exit 1; }

TOOLS="$(cd "$(dirname "$0")" && pwd)"
: "${EXPECTED_BUNDLE_ID:?set EXPECTED_BUNDLE_ID}"
PRODUCTS=$(python3 "$TOOLS/ci_products.py" table)
for NAME in APPLE_DIST_P12_BASE64 APPLE_DIST_P12_PASSWORD $(printf '%s\n' "$PRODUCTS" | cut -f6) APPLE_TEAM_ID \
            RUNNER_TEMP GITHUB_ENV; do
  [ -n "${!NAME:-}" ] || fail "$NAME is not set."
done
echo "$APPLE_TEAM_ID" | grep -qE '^[A-Z0-9]{10}$' || fail "APPLE_TEAM_ID must be the 10-character Team ID."

SIGNING_DIR="$RUNNER_TEMP/signing"
KEYCHAIN="$SIGNING_DIR/tallyseam-signing.keychain-db"
rm -rf "$SIGNING_DIR"
mkdir -p "$SIGNING_DIR"

# ---- Certificate: a temporary keychain with a random password ----
KEYCHAIN_PASSWORD=$(openssl rand -base64 32)
echo "::add-mask::$KEYCHAIN_PASSWORD"

# Save the current keychain search list so the cleanup script can restore it.
security list-keychains -d user | sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//' \
  > "$SIGNING_DIR/original-keychains.txt"

security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
# Lock again after 6 hours; never lock on sleep.
security set-keychain-settings -lut 21600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"

printf '%s' "$APPLE_DIST_P12_BASE64" | tr -d ' \r\n\t' | base64 --decode > "$SIGNING_DIR/dist.p12" \
  || fail "APPLE_DIST_P12_BASE64 is not valid base64."
# Only codesign and security may use the private key (narrower than allowing every app with -A).
security import "$SIGNING_DIR/dist.p12" -k "$KEYCHAIN" -f pkcs12 -P "$APPLE_DIST_P12_PASSWORD" \
  -T /usr/bin/codesign -T /usr/bin/security >/dev/null \
  || fail "Could not import the certificate. Check APPLE_DIST_P12_BASE64 and APPLE_DIST_P12_PASSWORD."
rm -f "$SIGNING_DIR/dist.p12"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null

# Put the temporary keychain first in the search list, keeping the existing ones after it.
EXISTING=()
while IFS= read -r LINE; do
  [ -n "$LINE" ] && EXISTING+=("$LINE")
done < "$SIGNING_DIR/original-keychains.txt"
security list-keychains -d user -s "$KEYCHAIN" ${EXISTING[@]+"${EXISTING[@]}"}

IDENTITIES=$(security find-identity -v -p codesigning "$KEYCHAIN")
COUNT=$(printf '%s\n' "$IDENTITIES" | grep -c "\"Apple Distribution: .*($APPLE_TEAM_ID)\"" || true)
[ "$COUNT" = 1 ] \
  || fail "Expected exactly one valid Apple Distribution identity for team $APPLE_TEAM_ID in the .p12, found $COUNT. The .p12 must hold one Apple Distribution certificate with its private key (and the Apple WWDR intermediate)."
echo "Apple Distribution identity for team $APPLE_TEAM_ID installed in a temporary keychain."

# The profiles must be made for this certificate (its SHA-1 fingerprint is not a secret).
SIGNING_CERT_SHA1=$(printf '%s\n' "$IDENTITIES" | grep "\"Apple Distribution: .*($APPLE_TEAM_ID)\"" \
  | grep -oE '[0-9A-F]{40}' | head -1)
export SIGNING_CERT_SHA1

# ---- Provisioning profiles: one for each signed part ----
# Every profile is checked before any is installed, so one run names everything that has to be fixed:
# bundle ID, team, App Store type, certificate, expiry and the App Groups in Entitlements/.
FAILED=0
UUIDS=""
NAMES=""
: > "$SIGNING_DIR/profile-settings.txt"
while IFS=$'\t' read -r KEY TARGET _PATH _BUNDLE _PLATFORM SECRET SETTING; do
  PROFILE="$SIGNING_DIR/$KEY.mobileprovision"
  if ! printf '%s' "${!SECRET}" | tr -d ' \r\n\t' | base64 --decode > "$PROFILE" 2>/dev/null; then
    echo "::error title=Provisioning profile::$SECRET is not valid base64. See docs/APPLE_SETUP_REQUIRED.md."
    FAILED=1; continue
  fi
  if ! security cms -D -i "$PROFILE" -o "$SIGNING_DIR/$KEY.plist" 2>/dev/null; then
    echo "::error title=Provisioning profile::$SECRET is not a provisioning profile. See docs/APPLE_SETUP_REQUIRED.md."
    FAILED=1; continue
  fi
  LINE=$(python3 "$TOOLS/ci_products.py" profile "$KEY" "$SIGNING_DIR/$KEY.plist") || { FAILED=1; continue; }
  IFS=$'\t' read -r PROFILE_UUID PROFILE_NAME EXPIRY <<< "$LINE"
  mv "$PROFILE" "$SIGNING_DIR/$PROFILE_UUID.mobileprovision"
  UUIDS="$UUIDS $PROFILE_UUID"
  NAMES="$NAMES$PROFILE_NAME"$'\n'
  echo "$SETTING=$PROFILE_NAME" >> "$SIGNING_DIR/profile-settings.txt"
  echo "$TARGET: provisioning profile '$PROFILE_NAME' ($PROFILE_UUID) is right; expires $EXPIRY."
done <<< "$PRODUCTS"
[ "$FAILED" = 0 ] || exit 1
# Xcode finds a profile by its name, so each needs its own.
REPEATED=$(printf '%s' "$NAMES" | sort | uniq -d)
[ -z "$REPEATED" ] || fail "Two provisioning profiles have the same name ('$REPEATED'). Give each its own name."

# Install where Xcode looks: the current location and the older one.
: > "$SIGNING_DIR/installed-profiles.txt"
for DIR in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" "$HOME/Library/MobileDevice/Provisioning Profiles"; do
  mkdir -p "$DIR"
  for PROFILE_UUID in $UUIDS; do
    echo "$DIR/$PROFILE_UUID.mobileprovision" >> "$SIGNING_DIR/installed-profiles.txt"
    cp "$SIGNING_DIR/$PROFILE_UUID.mobileprovision" "$DIR/$PROFILE_UUID.mobileprovision"
  done
done
echo "$(printf '%s\n' $UUIDS | wc -l | tr -d ' ') provisioning profiles installed."

{
  echo "SIGNING_KEYCHAIN=$KEYCHAIN"
  echo "PROFILE_UUIDS=${UUIDS# }"
  cat "$SIGNING_DIR/profile-settings.txt"
} >> "$GITHUB_ENV"
