# Releasing

How a release is made. Branches (`dev`, `main` at a release) and when a build may be run are in `AGENTS.md`; the Mac's
Sparkle key and appcast are in `docs/mac-releases.md`.

- `linux/release.sh [--beta N]` makes a GitHub Release's Linux files in `linux/build/` (`ferry-linux.tar.gz`,
  `install.sh`, their `SHA256SUMS` and its signature `SHA256SUMS.sig`, all four uploaded); the version is `VERSION` in
  `linux/ferry/config.py`, with `-beta.N` added in the tarball for a pre-release. It signs with the Linux release key
  (below), so it runs on the release Mac, and needs OpenSSL 3 there (`brew install openssl@3`: macOS's own `openssl`
  is LibreSSL, which can't sign with Ed25519). It runs on Linux too, with the key's line copied from the password
  manager (beta 5 was made so); the key goes from the clipboard to the script without touching the disk. Clear the
  clipboard, and its history, afterwards:

  ```sh
  FERRY_SIGNING_KEY=<(printf -- '-----BEGIN PRIVATE KEY-----\n%s\n-----END PRIVATE KEY-----\n' "$(wl-paste -n)") \
    linux/release.sh --beta N
  ```

  With a key that isn't the pinned one it only notes so and goes on: no such note may show for a release.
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
- **The archives of the builds that went out** are on the release Mac in `~/Library/Developer/Xcode/Archives/<day>/`,
  as `Ferry-iOS-<version>-<build>.xcarchive` and `Ferry-macOS-<version>-<build>.xcarchive`. Their dSYMs are what makes
  a build's crash reports readable, and Xcode's Organizer lists them. `ios/build.sh` puts one there after an upload and
  `macos/build.sh --release` after a release (`tools/keep-archive.sh`), also from a scratch copy of the repo, and
  nothing there is replaced; `--archive-only`, `--export-only`, `--dry-run` and `--local-feed` builds aren't kept. If
  the copy fails, the build still counts, and a WARNING at its end gives the command that keeps the archive: run it
  before the next build or before removing the scratch copy. `build/Ferry.xcarchive` is only the latest build's.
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
printf '%s\n' "$key" | /opt/homebrew/opt/openssl@3/bin/openssl pkey -pubout | sed '/^-----/d'
unset key
```

Put the printed public half in `RELEASE_KEY` in both files, commit it, and check with
`linux/release.sh --beta 0` that it signs (`linux/build` is replaced; remove it afterwards).

**Keep a copy outside the Mac.** Without the key, no Linux install can update again (each would refuse every new
release) until its user installs by hand with a new `install.sh`. Copy the keychain item's line into the password
manager's note:

```sh
security find-generic-password -s ferry-linux-release -a ferry -w
```

**On another Mac** that makes releases, add it from that note with the `security add-generic-password` line above,
the note's line as `-w`.

**If it leaks**, someone who can also change the GitHub repo's releases can get a release installed. Move to a new key
(**rotating** it, which is the same for any other reason). An install checks one signature with the one key it pins, so
it takes two releases: the **moving release**, signed with the old key, whose Ferry pins the new one, and the
**next release**, signed with the new key. The moving release's own `install.sh` still pins the old key: it checks the
release it came with, so with the new one a fresh install, and an update from beta 1 (which runs that script), would
refuse it.

1. Export the old key into a file outside the checkout: `security find-generic-password -s ferry-linux-release -a ferry
   -w`, between `-----BEGIN PRIVATE KEY-----` and `-----END PRIVATE KEY-----` lines, in `~/old.pem`.
2. Delete the old item (`security delete-generic-password -s ferry-linux-release -a ferry`), make the new key as
   above, put its public half in `RELEASE_KEY` in both files, commit it, and check that `linux/release.sh --beta 0`
   signs: installs that take the moving release trust only this key. Add its line to the password manager, and keep the
   old one there until step 5.
3. Make the moving release, from the checkout's root (`linux/release.sh --beta N` for a pre-release; it notes that the
   key isn't the pinned one, which is right here). After `release.sh`, the old key is put back in this `install.sh` only,
   and the sums are made and signed again:

   ```sh
   openssl=/opt/homebrew/opt/openssl@3/bin/openssl
   FERRY_SIGNING_KEY=~/old.pem linux/release.sh
   cd linux/build
   old=$($openssl pkey -in ~/old.pem -pubout | sed '/^-----/d')
   sed "s|^RELEASE_KEY=.*|RELEASE_KEY=$old|" ../install.sh > install.sh
   shasum -a 256 ferry-linux.tar.gz install.sh > SHA256SUMS
   $openssl pkeyutl -sign -rawin -inkey ~/old.pem -in SHA256SUMS -out SHA256SUMS.sig
   $openssl pkeyutl -verify -rawin -inkey ~/old.pem -in SHA256SUMS -sigfile SHA256SUMS.sig
   grep '^RELEASE_KEY=' install.sh
   tar -xzOf ferry-linux.tar.gz ferry/ferry/updates.py | grep '^RELEASE_KEY = '
   cd ../..
   ```

   The last three commands before `cd` are the check: they say "Signature Verified Successfully", the old public half
   and the new one.

   Once a full release is out, the moving release and the next one are both full releases, not betas: an install of a
   full release never sees a beta, so it would miss the move, and `--beta` with the latest full release's `install.sh`
   would refuse a beta signed with the new key.
4. **Wait before the next release with Linux files.** `ferry update` goes straight to the newest release, so an
   old-key install that hasn't taken the moving release by then refuses every later one ("has a signature that isn't
   Ferry's") and stays on the version it has. Nothing tells how many are left: give it a month, also after a leak, and
   first have Nightdrive pin the moving release and nightdrive.sh serve it (`/ferry/install` follows the pin of
   Nightdrive's latest release), or a fresh install from there would be such an install too. A release for the Mac only
   can go out meanwhile (installs skip one without Linux files), but not as GitHub's latest, where `install.sh` is
   looked for.
5. The next release is made as usual, signed from the keychain, with `install.sh` as it is in the repo. Its notes say
   what to do on a computer that refuses it: run the install line again, which keeps the box and the settings. Then
   `rm -P ~/old.pem` and delete the old line from the password manager.

Nightdrive (its `plugins/ferry/install.sh`) and nightdrive.sh install by the pinned sha256, so each step works there
whatever the key. Once they check the signature too, their key is the one that signed the release they pin: still the
old one with the moving release, the new one from the next release on.

| Install | The moving release is out | The next release is out |
|---|---|---|
| Fresh, with that release's `install.sh` | installs | installs |
| Old key (from beta 4 on) | updates, and trusts the new key | updates if it took the moving release; else refuses until the install line is run again |
| Beta 1 to 3 (no signature check of their own) | updates | updates, also straight to it |
| Nightdrive's | updates with Nightdrive's pin | updates with Nightdrive's pin |
