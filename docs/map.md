# Where things are

A map of the repo for agents and contributors: what each directory holds and how its parts fit. The rules every
session needs are in `AGENTS.md`; this is read when work reaches a part.

- `FerryKit/`: everything that isn't UI (models, HTTPBackend, machine list and target rule, labels, FerryModel). No
  UIKit in it, so a Mac app can use it and `swift test` runs it on the Mac.
- `FerryKit/Sources/FerryServer/`: the computer's side of the protocol, which the Mac app runs. HTTP on 127.0.0.1:47270
  (its own small HTTP/1.1 over `NWListener`, no dependency), answering only at the secret path `tailscale serve` is
  pointed at (`LocalKey`, `serve-key` in its state: macOS won't say whose a local connection is), the box, Tailscale,
  Web Push, the other computers. The system's parts are behind `FerrySystem`, `TailscaleCLI` and `Outbound`, so
  `swift test` drives it with fakes, and `ClientServerTests` runs the iPhone app's `HTTPBackend` against it.
  `TailscaleCommand` (macOS only) is the real `tailscale`, run from fixed paths, since an app opened at login has no
  shell PATH.
- `macos/`: the Mac app (macOS 26, bundle ID `fi.feature.ferry.mac`, no sandbox: it runs `tailscale serve`). An
  `NSStatusItem` with an `NSPopover` of SwiftUI, not `MenuBarExtra`: files are dropped on the icon, a dot on it says
  something arrived, and the popover says when it opens. `MenuModel` refreshes only while the popover is open; closed,
  its count of what is unseen follows `FerryServer.arrivals`. `macos/Ferry.xcodeproj` is hand-written like the iOS one, and uses
  `ios/Shared/Theme.swift`, `Colors.xcassets` and the fonts in place. Its state is `~/Library/Application Support/Ferry/`.
  Settings › Show in Dock (off by default; `DockIcon`) gives it a Dock icon too, for when the menu bar hides the
  icon: LSUIElement stays YES and the activation policy changes at run time. The Dock icon opens the popover's view in
  a window (`FerryWindow`; the model has one open view at a time, the window or the popover), files dropped on it come
  through `application(_:open:)` (Info.plist's document types, `public.item` ranked None) and wait in the window for a
  tile click (`FilesWaiting`), and its menu sends the clipboard to the device chosen.
- `macos/FerryShare/`: the Mac's Share extension, target `FerryShare` (`fi.feature.ferry.mac.share`, embedded in the
  app's PlugIns): Share › Ferry in Finder, Photos, Safari and a text selection's menu shows a tile per device, and a
  click sends there. An extension must be sandboxed and the server is the app's, so the extension sends nothing
  itself: it copies the share into the App Group's container (`279G2UNHPN.fi.feature.ferry`, team-prefixed, so
  Developer ID needs no provisioning profile; the app has it too, `macos/Ferry.entitlements`) and asks the app over a
  Mach port named in the group (FerryKit's `MacShare`, `MacSharePort`). The app's `ShareService` answers through
  `MacShareDesk` (only files in the share folder, one send at a time) and sends with `MenuModel.send`, so the popover
  shows it and a sleeping computer gets it from the outbox; the extension's `MacShareModel` asks how it goes. A build
  in a new place is registered with `pluginkit -a` (`build.sh --debug` does it) and turned on in Share › Edit
  Extensions…; it logs what it reached under `fi.feature.ferry.mac.share`.
- `ios/`: the iPhone app (SwiftUI, iOS 26), also native on the iPad (device families 1 and 2: an iPhone-only app ran
  there in a portrait window, turned 90° in landscape), where it turns with the device and keeps its column at most
  `FerryApp.columnWidth` wide; the iPhone stays portrait. Its notification extension (`FerryNotifications/`), its share extension
  (`FerryShare/`) and its UI tests. `ios/Shared/` is built into both the app and the share extension: the theme
  (`Theme`, colour sets, fonts) and the share view, so the UI tests can show that view in the app. `ios/Ferry.xcodeproj` is hand-written with
  file-system-synchronized groups: a new file in `ios/Ferry/` needs no project edit, a new target does.
- **Adding a phone:** Add Device's QR code (Mac, Linux) is a link to `https://nightdrive.sh/ferry/add` with the
  computer's base URL in its fragment (`SetupAddress.link`, `add_link` in `linux/ferry/cli.py`). The iPhone app claims it
  as a universal link (`applinks:nightdrive.sh`; the `apple-app-site-association` is the website repo's,
  `nightdrive-sh/nightdrive-website`) and handles it in `FerryApp.opened`. The UI tests hand it to the app with
  `XCUIApplication.open`. iOS reads that file through Apple's CDN, which may answer 404 for a while after a change and
  then iOS opens the link in Safari: to try `simctl openurl` with the real link at once, build for the simulator with
  `CODE_SIGN_ENTITLEMENTS` pointing to a copy saying `applinks:nightdrive.sh?mode=developer` (read from the site itself).
- `linux/`: the Linux server, also the `ferry` command: the Python package `ferry/` (a module per part: `config`,
  `desktop`, `notices`, `idle`, `tailnet`, `store`, `push`, `forget`, `computers`, `server`, `peers`, `api`, `updates`,
  `install`, `terminal`, `cli`), which `bin/ferry` runs from beside it, with no dependency beyond python3-cryptography
  (Web Push). A module reaches another's names through it (`config.STATE`, `notices.notify`), never `from … import`,
  so a test patches a name in the module that defines it (`tests/load.py`'s `owner()`). It runs the desktop's tools
  (wl-clipboard, xclip, notify-send, xprintidle, gdbus, xdg-open). Notifications go over its own session bus connection with PyGObject's Gio where it has it (`Notifications`;
  GNOME tells only the connection that sent a notification which button was pressed, and Ubuntu 26.04's AppArmor
  profile keeps notify-send from asking for buttons at all), else through notify-send. `web/` is the page it serves to phones without the app (a PWA; `web/fonts` links to `ios/Shared/Fonts`).
  `systemd/ferry.service` is the user service, started with the session rather than the desktop, so `desktop_env()`
  finds the desktop's variables (from `systemctl --user show-environment`, else the Wayland and X11 sockets) when a tool
  needs them. Idle time comes from the compositor (ext-idle-notify, its own small Wayland client), Mutter's D-Bus
  IdleMonitor, `xprintidle` or logind, in that order. State is `~/.local/share/ferry`; `migrate()` moves Nightdrive's
  plugin's (`~/.local/share/nightdrive/ferry`) there once and turns off `nightdrive-ferry.service`. `install.sh`
  installs a release (or `--from linux`) into `~/.local/lib/ferry` and runs `ferry enable`. A desktop's own menu reads
  `ferry list --json` and hears of changes through `~/.config/ferry/hook`.
- `linux/app/`: the Linux app, the Mac popover's content as a GTK 4 window (`ferry app`, PyGObject, no libadwaita), in
  Ferry's own colours and the desktop's font (JetBrains Mono only for codes, addresses and commands). `ferry_app.py` (the app), `window.py` (with `pages.py` and `actions.py` as its
  mixins), `widgets.py` and `tray.py` import the `ferry` package's modules and only draw and run things off the main
  loop: what it shows and does (setup steps `setup_step()`, sending `deliver()`, updates
  `check_update()`) is the server's, so `ferry list --json` says the same. `look.py` is what needs no GTK (the palette
  from `ios/Shared/Colors.xcassets`, the style sheet, Lucide icons, the words), tested on the Mac. The tray icon is a
  StatusNotifierItem with a dbusmenu, over Gio's D-Bus (GTK 4 has no tray), registered where a
  StatusNotifierWatcher runs (KDE, Ubuntu's GNOME, Waybar…); the login item (`app --background`) quits where none
  does. `ferry enable` installs the app entry (`sh.nightdrive.Ferry`), its icons, "Send with Ferry" in GNOME Files'
  Scripts, Dolphin's and Nemo's menus, and the tray's autostart unless `ferry tray off` (Nightdrive, whose top bar has
  Ferry's menu; `install.sh --no-tray`). The `.desktop` names only `application/octet-stream`: naming types from the
  user's own folder would make Ferry their default app. Updates: `ferry update` runs the newer release's own
  `install.sh` (GitHub's releases API, `FERRY_RELEASES` to test against a local one); a pre-release install follows
  pre-releases. Both it and `install.sh` install only a release whose `SHA256SUMS` carries the release key's signature
  (`SHA256SUMS.sig`, the key pinned as `RELEASE_KEY` in both; `docs/releasing.md`), and whose files match those sums.
- `relay/`: the push relay at `https://push.nightdrive.sh` (plain PHP and SQLite), which holds Apple's push key and
  passes on the notifications it can't read. Its API is in `relay/README.md`, its tests: `cd relay && vendor/bin/phpunit`.
  The app moves a computer's subscription by itself when its address is at another relay (`PushPlanner`).
- `tools/mock-ferry.py`: fake computers (MacBook :47271, Nightdrive :47272, and Studio :47273, which answers only
  40 s after its first request, as a computer just set up does), because the simulator can't run
  Tailscale.
