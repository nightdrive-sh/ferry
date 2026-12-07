# Releasing

How a release is made. Branches (`dev`, `main` at a release) and when a build may be run are in `AGENTS.md`; the Mac's
Sparkle key and appcast are in `docs/mac-releases.md`.

- `linux/release.sh [--beta N]` makes a GitHub Release's Linux files in `linux/build/` (`ferry-linux.tar.gz`,
  `install.sh`, their `SHA256SUMS` and its signature `SHA256SUMS.sig`, all four uploaded); the version is `VERSION` in
  `linux/ferry/config.py`, with `-beta.N` added in the tarball for a pre-release. It signs with the Linux release key
  (below), so it runs on the release Mac, and needs OpenSSL 3 there (`brew install openssl@3`: macOS's own `openssl`
  is LibreSSL, which can't sign with Ed25519).
- Every platform has the same version (1.0.0), and a release is tagged `v<version>` or `v<version>-beta.N` with the
  Mac `.dmg` and the Linux files as its GitHub Release's assets.
- `ios/build.sh` uploads to TestFlight and spends a build number (`tools/build-number.sh`: a base
  above every number spent before the public history, plus the commit count). Run it only when asked.
  `ios/build.sh --archive-only` checks the archive without signing or uploading; `--export-only` signs and checks the
  ipa without uploading. It signs with the API key and the team's distribution keychain (`tools/signing-check.sh`,
  `tools/profiles.py`, copies of nightdrive-companion's), not Xcode's Apple account, so it works over ssh.
- `macos/build.sh --release` makes `macos/build/Ferry-<version>-<build number>.dmg`: Developer ID signed (hardened
  runtime, secure timestamp), the app and the `.dmg` notarized and stapled, and checked with Gatekeeper, also as a
  quarantined download, and its Share extension (`FerryShare.appex`) signed, hardened and sandboxed. It needs the
  team's Developer ID Application certificate and `ios/.env`'s App Store Connect API key, and it publishes nothing: the `.dmg` is handed out by Jari. `--dry-run` stops before anything goes to Apple.
  The `.dmg`'s window (background in `macos/dmg/`, rendered from its SVG) is laid out by Finder during the build, so a
  Finder window flashes up, the terminal needs Automation access to Finder, and no other "Ferry" disk may be mounted.
- **Before 1.0 of the Mac app:** Ferry checked with the App Store version of Tailscale, still to be done (a Mac VM's
  App Store wouldn't sign in). The betas go out without it, and until it is done the README and the release notes name
  only the versions that were tried. Done in phase 4 on a clean Mac: Sparkle's update, the standalone and open-source
  Tailscale, and Open at Login on by default and opening Ferry at login.
- App Store identity: "Ferry: Device Mailbox", bundle ID `fi.feature.ferry`, App Group `group.fi.feature.ferry`, team
  279G2UNHPN.

## The Linux release key

What lets a Linux install trust a release: `linux/release.sh` signs each release's `SHA256SUMS` with it
(`SHA256SUMS.sig`, a raw Ed25519 signature made with `openssl pkeyutl -sign -rawin`), and `linux/install.sh` (with
openssl) and `ferry update` (`linux/ferry/updates.py`, with Python's cryptography) install a downloaded release only
when that signature is the key's and the files match the sums. So someone who can change the GitHub repo's releases
but doesn't have the key can't get anything installed. Nightdrive's `plugins/ferry/install.sh` and nightdrive.sh's
build, which read the release's `SHA256SUMS`, are to check it the same way (in their own repos).

Its public half is `RELEASE_KEY` in `linux/install.sh` and in `linux/ferry/updates.py` (the base64 between a PEM's
`-----BEGIN PUBLIC KEY-----` lines); `release.sh` stops when the two differ, or when the keychain's key isn't theirs.
Its private half is never in the repo: it is in the login keychain of the Mac that makes releases, as a password item
of service `ferry-linux-release` and account `ferry`, holding the private key PEM's base64 line, and a copy is in the
password manager (a secure note named "Ferry Linux release key"). `release.sh` reads it from the keychain without
writing it to disk.

`linux/tests/keys/release-test.key` is a test key: CI's release build and the tests sign with it
(`FERRY_SIGNING_KEY=<PEM file> linux/release.sh`, which says when the key isn't the pinned one), and what it signs no
install accepts.

**It was made** on 2026-12-07 with the commands below, and its line is in the password manager.

**Making it**, once, on the release Mac:

```sh
key=$(/opt/homebrew/opt/openssl@3/bin/openssl genpkey -algorithm ed25519)
security add-generic-password -s ferry-linux-release -a ferry -l "Ferry Linux release key" \
  -w "$(printf '%s\n' "$key" | sed '/^-----/d')"
printf '%s\n' "$key" | /opt/homebrew/opt/openssl@3/bin/openssl pkey -pubout | sed '/^-----/d'   # the public half
unset key
```

Put the printed public half in `RELEASE_KEY` in both files, commit it, and check with
`linux/release.sh --beta 0` that it signs (`linux/build` is replaced; remove it afterwards).

**Keep a copy outside the Mac.** Without the key, no Linux install can update again (each would refuse every new
release) until its user installs by hand with a new `install.sh`. Put the keychain item's line in the password manager's
note:

```sh
security find-generic-password -s ferry-linux-release -a ferry -w   # copy the line into the note
```

**On another Mac** that makes releases, add it from that note with the `security add-generic-password` line above,
the note's line as `-w`.

**If it leaks**, someone who can also change the GitHub repo's releases can get a release installed. Move to a new key
(**rotating** it, which is the same for any other reason):

1. Export the old key into a file: `security find-generic-password -s ferry-linux-release -a ferry -w`, between
   `-----BEGIN PRIVATE KEY-----` and `-----END PRIVATE KEY-----` lines, in `old.pem`.
2. Delete the old item (`security delete-generic-password -s ferry-linux-release -a ferry`), make the new key as
   above, put its public half in `RELEASE_KEY` and commit it.
3. Make that one release signed with the old key, which the installs out there still pin:
   `FERRY_SIGNING_KEY=old.pem linux/release.sh` (it notes that the key isn't the pinned one: here that is right).
   Installs that update to it trust only the new key from then on; the next release is signed from the keychain again.
4. `rm -P old.pem`, and replace the password manager's note with the new line. Nightdrive's pin and nightdrive.sh's
   build take the new public half in the same release.
