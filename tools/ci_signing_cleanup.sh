#!/bin/bash
# Removes everything tools/ci_signing_setup.sh and the release steps created: the temporary
# keychain, the installed provisioning profiles, the API key, the export options, the signed
# archive and the export folder. Runs as the last step of the sign-and-upload job in
# .github/workflows/testflight.yml with `if: always()`, so it also runs after a failure.
# GitHub-hosted runners are destroyed after each job; this is a second line of defence.
# Keeps going when something is already gone, and never prints secret values.
set -uo pipefail
set +x

: "${RUNNER_TEMP:?set RUNNER_TEMP}"
SIGNING_DIR="$RUNNER_TEMP/signing"
KEYCHAIN="$SIGNING_DIR/tallyseam-signing.keychain-db"

# Restore the keychain search list saved by the setup script.
if [ -f "$SIGNING_DIR/original-keychains.txt" ]; then
  ORIGINAL=()
  while IFS= read -r LINE; do
    [ -n "$LINE" ] && ORIGINAL+=("$LINE")
  done < "$SIGNING_DIR/original-keychains.txt"
  security list-keychains -d user -s ${ORIGINAL[@]+"${ORIGINAL[@]}"} || true
fi

if [ -e "$KEYCHAIN" ]; then
  security delete-keychain "$KEYCHAIN" || true
fi

# Remove the installed provisioning profiles from both places Xcode looks.
if [ -f "$SIGNING_DIR/installed-profiles.txt" ]; then
  while IFS= read -r PROFILE_PATH; do
    [ -n "$PROFILE_PATH" ] && rm -f "$PROFILE_PATH"
  done < "$SIGNING_DIR/installed-profiles.txt"
fi
# The same by UUID, in case the list is gone. PROFILE_UUIDS comes from the setup script.
for PROFILE_UUID in ${PROFILE_UUIDS:-}; do
  rm -f "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles/$PROFILE_UUID.mobileprovision" \
        "$HOME/Library/MobileDevice/Provisioning Profiles/$PROFILE_UUID.mobileprovision"
done

rm -rf "$SIGNING_DIR" "$RUNNER_TEMP/export" "$RUNNER_TEMP/release"
echo "Signing files removed."
