# Testing on other machines

Real desktops and a clean Mac, for what the unit tests' fakes and the simulator can't show. How the machines are
reached is in `docs/superpowers/internal.md`. A real iPhone has its own checklist, `docs/testing-on-device.md`.

- **The Linux app in a VM** (Parallels: "Ubuntu 26.04 ARM64" GNOME, "Ferry KDE"; the Mac's home is
  `/media/psf/Home` there, so `install.sh --from /media/psf/Home/Projects/ferry/linux`): `prlctl exec` as the desktop
  user with the session's `XDG_RUNTIME_DIR`, `DBUS_SESSION_BUS_ADDRESS` and `WAYLAND_DISPLAY`, pictures with
  `prlctl capture`. Nothing clicks there, so `ferry app --show=add|devices|device-list|more|compose|tiles|clipboard|update|setup|type=TEXT`
  opens that page or menu, or does that. `prlctl exec` fails ("Invalid argument") on some quoting: pass a script.
  Start the window with `systemd-run --user … ~/.local/bin/ferry app` (the user manager's PATH has no `~/.local/bin`):
  started straight from `prlctl exec` it is outside the desktop's session, and pkexec finds no password dialog for it.
  A VM switched to its snapshot keeps the snapshot's clock, and apt then refuses the archive as "not valid yet": set
  the time first. `ferry app --show=…` acts 1.5 s after it returns, so a picture taken at once shows the page before.
  By hand: GNOME shows a notification's buttons only once it is expanded (the arrow in its header); Ubuntu's
  AppIndicator opens the tray's menu on a click and the window on a double click; GNOME Files' Scripts give no
  activation token, so the window they open comes with GNOME's "Ferry is ready".
  A release to update from can be served without a web server: `FERRY_DOWNLOAD_URL` (with `FERRY_DOWNLOAD_SHA256`,
  the tarball's, which install.sh insists on) and `FERRY_RELEASES` take `file:///media/psf/Home/…` addresses. A GNOME
  polkit dialog doesn't show in `prlctl capture`, and KDE's pictures catch frames half drawn (black): take KDE's with
  `spectacle -b -n -f -o FILE` inside the session. GDM 50 starts no
  X11 session: for KDE on X11, stop gdm and `startx /usr/bin/startplasma-x11 -- :1 vt3` (with
  `/etc/X11/Xwrapper.config` saying `allowed_users=anybody`, `needs_root_rights=yes`). "Nightdrive Test" (Hyprland, no
  Parallels Tools) is reached over SSH (`internal.md`), behind Nightdrive's lock screen. A machine name new to the
  tailnet waits about half a minute for its certificate on the first request (`keep_warm()` asks it at once).
  Without a desktop, GTK 4.14 (Ubuntu 24.04's) runs under Broadway in an OrbStack machine (`gtk4-broadwayd`).
- `linux/tests/containers.sh [ubuntu] [debian] [fedora] [arch]`: the install script in fresh OrbStack machines
  (`ferry-test-<distro>`, deleted afterwards unless `--keep`): a Nightdrive computer's Ferry is set up, Ferry is
  installed with `curl … | bash` from a release `linux/release.sh` made and this Mac serves, and `tests/in-container.sh`
  checks the service, `api/items` with curl, the moved state and an update. `tests/fake-tailscale` stands in for
  Tailscale there. A few minutes per distribution.
- **The Mac app on a clean Mac** (Parallels "macOS", user `ferry`, over SSH as `internal.md` says; snapshot
  `clean` never ran Ferry or Tailscale, `clean-vnc` is the same with Screen Sharing on): a release build with
  `--local-feed http://127.0.0.1:8484`, its folder served on this Mac and `ssh -R 8484:127.0.0.1:8484` into the VM, so
  Safari downloads it with a real quarantine and Sparkle updates from it. Clicks over VNC (vncdotool, the VM user's
  password) work in ordinary windows, but security dialogs (Gatekeeper, VPN configurations) and the menu bar ignore
  them, and none arrive while the VM's window is open in Parallels. Keys from `prlctl send-key-event` are real: `-s`
  takes PC scancodes, `-k` XFree86 keycodes (arrows 98/100/102/104, ⌘ 115); Gatekeeper's Open is Return, and
  Control-F8, arrows and space open Ferry's popover. The login window doesn't type `-` from either layout's key.
