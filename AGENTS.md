# Agent notes

Ferry is a mailbox between your devices over Tailscale. This repo holds its apps, its protocol (README) and both of its
servers: the Linux one (`linux/ferry/`, run by `linux/bin/ferry`), which came from Nightdrive's Ferry plugin, and the
Mac app's (`FerryKit/Sources/FerryServer`), written against `docs/protocol.md`. Nightdrive (`nightdrive-sh/nightdrive`, its own
repo and AGENTS.md) keeps its top bar menu for Ferry; its plugin still has its own copy of the server until it
installs Ferry from here.

**Where things are:** `docs/map.md`, what each directory holds and how its parts fit (FerryKit, FerryServer, the Mac,
iPhone and Linux apps, adding a phone, the relay, the mock computers). Read the part you are working in.
- `docs/protocol.md` is the contract between the apps and the computers. A change to either server's API updates it in
  the same piece of work, and the apps are built against it, not against `linux/ferry/`'s code.
- **Designs and plans are not in this repo.** `docs/superpowers/` is a private git repo of its own inside the working
  tree (ignored here; meant for `nightdrive-sh/ferry-design` on GitHub): `specs/`, `plans/`, `design/`, `app-store/`,
  and `internal.md`, what this file leaves out because it isn't public (where the relay runs and how it is deployed,
  how the test machines are reached, how the build number's base was chosen). Where it is checked out, read it: Phase
  1's spec says what the product is and why, so read it before changing behaviour. Commit there with
  `git -C docs/superpowers`; nothing in it may be quoted into this repo's files.

**Build and test**
- `xcode-select` points to the Command Line Tools: prefix `xcodebuild`, `xcrun` and `swift` with
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` (the scripts do it themselves).
- `cd FerryKit && swift test`: the unit tests (Swift Testing), FerryKit's and FerryServer's. FerryKit work is test-first.
- `macos/build.sh --debug [-- <launch arguments>]`: builds the Mac app and runs it (quitting one already running). Its
  debug arguments: `-openPopover YES`, `-appearance dark|light`, `-setupState missing|off|notPublished|problem|stopped|starting|failed`,
  `-notifications denied|notDetermined`, `-showDropTiles YES`, `-showInDock YES`, `-openWindow YES`,
  `-dockMenu NAME` (logs the Dock menu and chooses NAME in it), `-snapshot FILE` (Ferry's window drawn into a PNG,
  which needs no Screen Recording). `macos/shot.sh <out.png>` takes a picture of the popover
  (the terminal needs Screen Recording). Debug builds are signed with the team's Apple Development certificate, not
  ad hoc, so a permission given once (Downloads, notifications) holds across rebuilds. On launch the app publishes
  itself with `tailscale serve --bg --https=443 --set-path=/ferry http://127.0.0.1:47270/<key>`, which stays on after
  it quits (to ask the server by hand, put the key from `serve-key` in front of the path); `tailscale serve
  --https=443 --set-path=/ferry off` takes it off.
- `cd linux && python3 -m unittest discover -s tests`: the Linux server's tests (stdlib unittest). On the Mac, with
  `uv run --no-project --with cryptography` in front, for the push tests. Desktop parts are tested against fakes (a
  pretend Wayland compositor, recorded commands); real desktops are for the Parallels VMs.
- **Real desktops and a clean Mac** (the Parallels VMs, OrbStack machines, `linux/tests/containers.sh` for the install
  script in fresh distributions): `docs/testing-machines.md`.
- CI (`.github/workflows/ci.yml`, on every push and pull request): `.github/ci/linux.sh` in Fedora (bash -n and
  shellcheck on every shell script, a parse of every Python file, the Linux tests, a release build checked against its
  SHA256SUMS; run it locally the same way), the relay's phpunit, and `swift test` on a macOS runner. A shellcheck
  warning fails it: fix it, or `# shellcheck disable=SCxxxx` with the reason.
- `ios/uitest.sh`: builds the app, starts the mock and runs the UI tests, then prints what reached the fake computers
  and the simulator's clipboard. Tests for computers that don't answer run only with
  `ios/uitest.sh --down Nightdrive` (DownTests) and `--down MacBook,Nightdrive` (OfflineTests).
  `FERRY_SIM=<id>` runs them in another simulator, such as an iPad's: every test passes on both.
- **The simulator** is picked by id, not by name: the SDK is newer than the installed runtime, so `name=` finds no
  "latest" OS.
- **Debug launch arguments** used by the tests: `-reset`, `-mock`, `-seedClipboard TEXT`, `-seedClipboardImage`, `-seedClipboardPhoto jpeg|heic`,
  `-seedMachines`, `-pasteHelpSeen YES`, and `-shareText TEXT` / `-shareImage`, which show the share view over the app. The test runner must not write the clipboard itself: the app's read would stop
  at iOS's Paste prompt, which blocks its main thread.
- **Screenshots:** `xcrun simctl io <id> screenshot`. Don't drive the Simulator window: XCUITest runs headless, and the
  user may be working on this Mac.
- `docs/testing-on-device.md` is the checklist for a real iPhone: add a line when a change needs one.

**Branches and releases**
- Work happens in `dev`, and `main` is an earlier point of it (`git merge --ff-only dev` at a release). Check the branch
  before committing. The remote is `nightdrive-sh/ferry` on GitHub; pushing is the user's decision.
- `ios/build.sh` uploads to TestFlight and spends a build number: run it only when asked (`--archive-only` and
  `--export-only` upload nothing). `macos/build.sh --release` publishes nothing; the `.dmg` is handed out by Jari.
- **Releasing** (versions, tags, `linux/release.sh`, the signed builds and where their archives are kept, what is
  checked before 1.0 of the Mac app, the App Store identity): `docs/releasing.md`.

**Conventions**
- English comments that explain why. Commit messages are English sentences saying what the user gets, e.g. "Ferry for
  iOS: the machine list remembers computers that sleep".
- Colours come only from `Theme` (the asset catalog's colour sets, light and dark). Text is in the system font with
  Dynamic Type, content (names, times, texts, file names) as well as chrome; JetBrains Mono (`Font.mono`, `Font.code`)
  only for what is shown exactly as is: a one-time code, an address, a key.
- Copy is English, and setup texts say "a computer running Ferry", not Nightdrive: Ferry is meant for anyone on
  Tailscale.
- Tailscale is the security layer: nothing may expose a computer to the internet or let another tailnet user in.
- FerryKit has no UIKit, so a Mac app can use it and `swift test` runs it. In `linux/ferry/` a module reaches another's
  names through it (`config.STATE`), never `from … import`, so a test patches the name where it is defined. The Linux
  app only draws and runs things off the main loop; what it shows and does is the server's.
- A new file in `ios/Ferry/` needs no project edit (synchronized groups); a new target does.
