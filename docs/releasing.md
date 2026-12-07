# Releasing

How a release is made. Branches (`dev`, `main` at a release) and when a build may be run are in `AGENTS.md`; the Mac's
Sparkle key and appcast are in `docs/mac-releases.md`.

- `linux/release.sh [--beta N]` makes a GitHub Release's Linux files in `linux/build/` (`ferry-linux.tar.gz`,
  `install.sh` and their `SHA256SUMS`, all three uploaded); the version is `VERSION` in `linux/ferry/config.py`, with
  `-beta.N` added in the tarball for a pre-release.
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
- **Before a Mac build goes to anyone but Jari:** the App Store version of Tailscale checked (a Mac VM's App Store
  wouldn't sign in). Done in phase 4 on a clean Mac: Sparkle's update, the standalone and open-source Tailscale, and
  Open at Login on by default and opening Ferry at login.
- App Store identity: "Ferry: Device Mailbox", bundle ID `fi.feature.ferry`, App Group `group.fi.feature.ferry`, team
  279G2UNHPN.
