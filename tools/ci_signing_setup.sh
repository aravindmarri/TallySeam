#!/bin/bash
# Installs the Apple Distribution certificate and the App Store provisioning profile for one signed
# release build. Used only by the sign-and-upload job of .github/workflows/testflight.yml, which
# runs in the protected 'app-store' environment. Maintainer setup: docs/RELEASE_SIGNING.md.
#
# Reads from the environment (mapped from secrets and variables in the step's env: only):
#   APPLE_DIST_P12_BASE64, APPLE_DIST_P12_PASSWORD, APPSTORE_PROFILE_BASE64, APPLE_TEAM_ID,
#   EXPECTED_BUNDLE_ID, RUNNER_TEMP
# Writes SIGNING_KEYCHAIN, PROFILE_NAME and PROFILE_UUID to $GITHUB_ENV for the later steps.
#
# Secret values are never printed. Every file goes into $RUNNER_TEMP/signing, readable only by this
# user, and tools/ci_signing_cleanup.sh removes it all at the end of the job.
set -euo pipefail
set +x
umask 077

fail() { echo "::error title=Signing setup::$1 See docs/RELEASE_SIGNING.md."; exit 1; }

for NAME in APPLE_DIST_P12_BASE64 APPLE_DIST_P12_PASSWORD APPSTORE_PROFILE_BASE64 APPLE_TEAM_ID \
            EXPECTED_BUNDLE_ID RUNNER_TEMP GITHUB_ENV; do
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

# ---- Provisioning profile ----
PROFILE="$SIGNING_DIR/profile.mobileprovision"
PROFILE_PLIST="$SIGNING_DIR/profile.plist"
printf '%s' "$APPSTORE_PROFILE_BASE64" | tr -d ' \r\n\t' | base64 --decode > "$PROFILE" \
  || fail "APPSTORE_PROFILE_BASE64 is not valid base64."
security cms -D -i "$PROFILE" -o "$PROFILE_PLIST" 2>/dev/null \
  || fail "APPSTORE_PROFILE_BASE64 is not a provisioning profile."

PROFILE_UUID=$(plutil -extract UUID raw "$PROFILE_PLIST")
PROFILE_NAME=$(plutil -extract Name raw "$PROFILE_PLIST")
EXPIRY=$(plutil -extract ExpirationDate raw "$PROFILE_PLIST" 2>/dev/null || echo "unknown date")
APP_IDENTIFIER=$(plutil -extract Entitlements.application-identifier raw "$PROFILE_PLIST")
PROFILE_TEAM=$(plutil -extract TeamIdentifier.0 raw "$PROFILE_PLIST")

echo "$PROFILE_UUID" | grep -qE '^[0-9A-Fa-f-]{36}$' || fail "The profile UUID '$PROFILE_UUID' is not valid."
# The name goes into build settings and GITHUB_ENV, so allow only plain characters.
echo "$PROFILE_NAME" | grep -qE '^[A-Za-z0-9 ._-]+$' \
  || fail "Use a profile name with only letters, digits, spaces, dots, hyphens and underscores."
[ "$PROFILE_TEAM" = "$APPLE_TEAM_ID" ] || fail "The profile belongs to team $PROFILE_TEAM, not $APPLE_TEAM_ID."
[ "$APP_IDENTIFIER" = "$APPLE_TEAM_ID.$EXPECTED_BUNDLE_ID" ] \
  || fail "The profile is for '$APP_IDENTIFIER', expected '$APPLE_TEAM_ID.$EXPECTED_BUNDLE_ID'."
# An App Store profile lists no devices and is not for debugging.
if plutil -extract ProvisionedDevices xml1 -o - "$PROFILE_PLIST" >/dev/null 2>&1 \
  || plutil -extract ProvisionsAllDevices xml1 -o - "$PROFILE_PLIST" >/dev/null 2>&1; then
  fail "The profile lists devices; use an App Store Connect distribution profile."
fi
DEBUGGABLE=$(plutil -extract Entitlements.get-task-allow raw "$PROFILE_PLIST" 2>/dev/null || echo false)
[ "$DEBUGGABLE" = "false" ] || fail "The profile allows debugging (get-task-allow); use a distribution profile."

DAYS_LEFT=$(PROFILE_PLIST="$PROFILE_PLIST" python3 -c '
import datetime, os, plistlib
with open(os.environ["PROFILE_PLIST"], "rb") as f:
    expiry = plistlib.load(f)["ExpirationDate"]
if expiry.tzinfo is None:
    expiry = expiry.replace(tzinfo=datetime.timezone.utc)
print((expiry - datetime.datetime.now(datetime.timezone.utc)).days)')
[ "$DAYS_LEFT" -ge 0 ] || fail "The provisioning profile expired on $EXPIRY. Renew it."
if [ "$DAYS_LEFT" -lt 30 ]; then
  echo "::warning title=Profile expires soon::The provisioning profile expires on $EXPIRY ($DAYS_LEFT days). Renew it."
fi

# Install where Xcode looks: the current location and the older one.
: > "$SIGNING_DIR/installed-profiles.txt"
for DIR in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" "$HOME/Library/MobileDevice/Provisioning Profiles"; do
  mkdir -p "$DIR"
  cp "$PROFILE" "$DIR/$PROFILE_UUID.mobileprovision"
  echo "$DIR/$PROFILE_UUID.mobileprovision" >> "$SIGNING_DIR/installed-profiles.txt"
done
echo "Provisioning profile '$PROFILE_NAME' ($PROFILE_UUID) installed; expires $EXPIRY."

{
  echo "SIGNING_KEYCHAIN=$KEYCHAIN"
  echo "PROFILE_NAME=$PROFILE_NAME"
  echo "PROFILE_UUID=$PROFILE_UUID"
} >> "$GITHUB_ENV"
