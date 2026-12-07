#!/usr/bin/env bash
# Makes the Linux files of a GitHub Release in linux/build:
#   ferry-linux.tar.gz   ferry/ with bin/ and ferry/ (the command and the server), app/ (the window), web/ (the
#                        fonts in it, not linked) and systemd/
#   install.sh           the install script, which downloads the tarball
#   SHA256SUMS           the sha256 of both, in sha256sum's format
#   SHA256SUMS.sig       SHA256SUMS's Ed25519 signature (64 bytes), made with Ferry's release key, whose public half
#                        install.sh and ferry/updates.py pin (RELEASE_KEY): they install nothing it doesn't vouch for
# Their names carry no version, so https://github.com/nightdrive-sh/ferry/releases/latest/download/<name> always finds
# the latest. The version is ferry/config.py's VERSION.
#
#   linux/release.sh [--beta N]
#   --beta N   the release is v<VERSION>-beta.N, a pre-release: the tarball's ferry/config.py says that version, so the install
#              follows pre-releases until it updates to the full release (as the Mac's build.sh --beta does)
#
# The release key's private half is in the release Mac's login keychain (a password item of service
# ferry-linux-release, account ferry: the PEM's base64 line), and a copy in the password manager: docs/releasing.md.
# FERRY_SIGNING_KEY=<PEM file> signs with that key instead (CI and the tests, with tests/keys/release-test.key): a
# release signed with a key install.sh doesn't pin is only for testing, and it says so.
# It needs OpenSSL 3 (macOS's own openssl is LibreSSL, which can't: brew install openssl@3).
set -euo pipefail
# (a relative FERRY_SIGNING_KEY is the caller's, from before the cd)
[[ -z ${FERRY_SIGNING_KEY:-} || $FERRY_SIGNING_KEY == /* ]] || FERRY_SIGNING_KEY=$PWD/$FERRY_SIGNING_KEY
cd "$(dirname "$0")"

beta=""
case "${1:-}" in
  --beta) [[ ${2:-} =~ ^[0-9]+$ ]] || { echo "usage: linux/release.sh [--beta N]" >&2; exit 1; }; beta=$2 ;;
  "") ;;
  *) echo "usage: linux/release.sh [--beta N]" >&2; exit 1 ;;
esac

# The public key install.sh and ferry/updates.py pin: both the same, or a release would pass one and not the other
pinned=$(sed -n 's/^RELEASE_KEY=\(.*\)$/\1/p' install.sh)
[[ -n $pinned && $(sed -n 's/^RELEASE_KEY = "\(.*\)"$/\1/p' ferry/updates.py) == "$pinned" ]] \
  || { echo "install.sh's and ferry/updates.py's RELEASE_KEY should be the same public key" >&2; exit 1; }
test_key=$(sed '/^-----/d' tests/keys/release-test.pub)

# An OpenSSL that signs with Ed25519 (3.0 or newer: pkeyutl -rawin)
openssl=""
for o in "${OPENSSL:-}" openssl /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl; do
  [[ -n $o ]] && command -v "$o" >/dev/null && [[ $("$o" version 2>/dev/null) == "OpenSSL "[3-9]* ]] && { openssl=$o; break; }
done
[[ -n $openssl ]] || { echo "Signing the release needs OpenSSL 3 (on the Mac: brew install openssl@3)" >&2; exit 1; }

# The release key, as a PEM file's path: FERRY_SIGNING_KEY's, or the keychain's line, which never touches the disk
if [[ -n ${FERRY_SIGNING_KEY:-} ]]; then
  [[ -r $FERRY_SIGNING_KEY ]] || { echo "FERRY_SIGNING_KEY: no such file: $FERRY_SIGNING_KEY" >&2; exit 1; }
  key_pem=$(cat "$FERRY_SIGNING_KEY")
else
  [[ $pinned != "$test_key" ]] \
    || { echo "install.sh still pins the test key: make the release key first (docs/releasing.md › Linux release key)" >&2; exit 1; }
  command -v security >/dev/null \
    || { echo "The release key is in the release Mac's keychain: on another computer, FERRY_SIGNING_KEY=<PEM file>" >&2; exit 1; }
  line=$(security find-generic-password -s ferry-linux-release -a ferry -w 2>/dev/null) \
    || { echo "No release key in the keychain (service ferry-linux-release, account ferry): docs/releasing.md" >&2; exit 1; }
  key_pem=$(printf -- '-----BEGIN PRIVATE KEY-----\n%s\n-----END PRIVATE KEY-----\n' "$line")
fi
key_public=$(printf '%s\n' "$key_pem" | "$openssl" pkey -pubout 2>/dev/null | sed '/^-----/d') \
  || { echo "The release key isn't an Ed25519 private key in PEM" >&2; exit 1; }
if [[ $key_public == "$test_key" ]]; then
  echo "Note: signed with the test key: for testing, not for a release" >&2
elif [[ $key_public != "$pinned" ]]; then
  if [[ -n ${FERRY_SIGNING_KEY:-} ]]; then
    echo "Note: signed with a key install.sh doesn't pin ($FERRY_SIGNING_KEY): for testing, not for a release" >&2
  else
    echo "The keychain's release key isn't the one install.sh and ferry/updates.py pin (RELEASE_KEY)" >&2; exit 1
  fi
fi

# $1's signature into $1.sig, checked with the key's public half before it counts
sign() {
  "$openssl" pkeyutl -sign -rawin -inkey <(printf '%s\n' "$key_pem") -in "$1" -out "$1.sig"
  "$openssl" pkeyutl -verify -rawin -pubin -inkey <(printf -- '-----BEGIN PUBLIC KEY-----\n%s\n-----END PUBLIC KEY-----\n' "$key_public") \
    -in "$1" -sigfile "$1.sig" >/dev/null || { echo "$1.sig doesn't verify" >&2; exit 1; }
}

version=$(sed -n 's/^VERSION = "\(.*\)"$/\1/p' ferry/config.py)
[[ -n $version ]] || { echo "No VERSION in ferry/config.py" >&2; exit 1; }
[[ $version != *-* ]] || { echo "ferry/config.py's VERSION ($version) should be a plain version: --beta N adds the suffix" >&2; exit 1; }
rm -rf build
mkdir -p build/ferry
cp -RL bin ferry app web systemd build/ferry/
if [[ -n $beta ]]; then
  version="$version-beta.$beta"
  sed -i.orig "s/^VERSION = \".*\"$/VERSION = \"$version\"/" build/ferry/ferry/config.py && rm build/ferry/ferry/config.py.orig
fi
find build -name __pycache__ -prune -exec rm -rf {} +
# No macOS metadata (._ files, extended attributes) for GNU tar to trip over
# Files owned by root (0) whoever builds it: bsdtar (the Mac's) says so with --uid, GNU tar (Linux, CI) with --owner
if tar --version | grep -q GNU; then owner=(--owner=0 --group=0 --numeric-owner); else owner=(--uid 0 --gid 0); fi
COPYFILE_DISABLE=1 tar --no-xattrs "${owner[@]}" -czf build/ferry-linux.tar.gz -C build ferry
rm -rf build/ferry
cp install.sh build/install.sh
# SHA256SUMS goes up with the other two, so anyone can check a download by hand (`sha256sum -c SHA256SUMS
# --ignore-missing`) and a tool that pins a release (Nightdrive) has the sums from the release itself, not only from
# GitHub's API. It is sha256sum's own format, made with shasum on the Mac, which has no sha256sum.
if command -v sha256sum >/dev/null; then sum=(sha256sum); else sum=(shasum -a 256); fi
(cd build && "${sum[@]}" ferry-linux.tar.gz install.sh > SHA256SUMS)
sign build/SHA256SUMS
echo "Ferry for Linux $version: linux/build/ferry-linux.tar.gz, install.sh, SHA256SUMS and SHA256SUMS.sig (tag v$version${beta:+, a pre-release})"
cat build/SHA256SUMS
