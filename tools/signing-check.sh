#!/usr/bin/env bash
# tools/signing-check.sh — ios/build.sh's first step on the Mac (#4406): can this Mac sign and upload a TestFlight build?
# Checks before the archive's minutes and says what is wrong in one line (the Build button shows the last line):
# the App Store Connect API key, then the team's distribution keychain (made once per Mac by nightdrive-companion's
# tools/signing-setup.sh), which it unlocks and puts in the keychain search list, so the export finds its identity with
# the login keychain locked and no Apple account in Xcode. A copy of nightdrive-companion's, which uses the same keychain.
set -euo pipefail
cd "$(dirname "$0")/.."

KEYCHAIN=$HOME/Library/Keychains/team-distribution.keychain-db
SIGNING_ENV=$HOME/.appstoreconnect/signing.env
fail() { echo "ERROR: $1" >&2; exit 1; }

ENV_FILE="$PWD/ios/.env"
env_value() { [ -f "$1" ] && sed -n "s/^$2=//p" "$1" | tr -d '"' | head -1; }
: "${ASC_KEY_ID:=$(env_value "$ENV_FILE" ASC_KEY_ID)}"
: "${ASC_ISSUER_ID:=$(env_value "$ENV_FILE" ASC_ISSUER_ID)}"
[ -n "$ASC_KEY_ID" ] && [ -n "$ASC_ISSUER_ID" ] ||
  fail "the App Store Connect API key's ids are missing: put ASC_KEY_ID and ASC_ISSUER_ID in the Mac's $ENV_FILE"
[ -f "$HOME/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8" ] ||
  fail "the App Store Connect API key is missing on the Mac: ~/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8"

[ -f "$KEYCHAIN" ] && [ -f "$SIGNING_ENV" ] ||
  fail "no distribution keychain on the Mac: run nightdrive-companion's tools/mac.sh tools/signing-setup.sh once"
PASSWORD=$(env_value "$SIGNING_ENV" SIGNING_KEYCHAIN_PASSWORD)
security unlock-keychain -p "$PASSWORD" "$KEYCHAIN" 2>/dev/null ||
  fail "the distribution keychain won't unlock: its password in ~/.appstoreconnect/signing.env is wrong"
# The export looks for identities in the search list only: add the keychain to it once, keeping what is there
if ! security list-keychains -d user | grep -q "team-distribution.keychain-db"; then
  # shellcheck disable=SC2046  # the list's paths are quoted by security itself
  eval security list-keychains -d user -s $(security list-keychains -d user | tr '\n' ' ') "\"$KEYCHAIN\""
fi
security find-identity -v -p codesigning "$KEYCHAIN" | grep -q "Apple Distribution: .*(279G2UNHPN)" ||
  fail "the distribution keychain has no valid Apple Distribution identity: revoked or expired? Remove $KEYCHAIN and run nightdrive-companion's tools/signing-setup.sh"
echo "==> signing: the API key $ASC_KEY_ID and the distribution keychain"
