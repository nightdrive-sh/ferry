#!/usr/bin/env bash
# Installs Ferry on this Linux computer for you (not system-wide), or updates it, and starts it:
#
#   curl --proto '=https' --tlsv1.2 -fsSL https://nightdrive.sh/ferry/install | bash
#
# That address serves a short script of nightdrive.sh's own, which downloads the Ferry release Nightdrive pinned (this
# script and its tarball) and runs this script with --from that tarball only if both match the sha256 it was built
# with; options after `bash -s --` are passed on. Ferry then keeps itself up to date (below). Run straight from GitHub,
# this script downloads the latest release itself:
#   curl --proto '=https' --tlsv1.2 -fsSL https://github.com/nightdrive-sh/ferry/releases/latest/download/install.sh | bash
#
# What it does, in order:
#   1. Installs what Ferry uses with the distribution's package manager (apt, dnf or pacman, through sudo), only what
#      is missing: Python and its cryptography module (notifications), openssl (the release's signature), wl-clipboard and xclip (the clipboard on Wayland
#      and X11), notify-send, xprintidle (idle time on X11), qrencode (Add Device's QR code), xdg-utils, gdbus and
#      xdg-user-dirs; on a computer with a desktop also GTK 4 and its Python bindings, for Ferry's window.
#   2. Downloads Ferry's latest release from GitHub (with --beta, the latest pre-release too) with its SHA256SUMS and
#      their signature, SHA256SUMS.sig, installs it only if the signature is Ferry's release key's (RELEASE_KEY, below)
#      and the tarball's sha256 is the one SHA256SUMS gives, into ~/.local/lib/ferry, and links the ferry command into
#      ~/.local/bin.
#   3. If Tailscale is installed, lets you publish Ferry on your tailnet without sudo: sudo tailscale set --operator=$USER
#   4. Runs `ferry enable`: Ferry's systemd user service (ferry.service) starts now and with every login, and
#      tailscale serve publishes it at https://<this computer>.<tailnet>.ts.net/ferry/ for your devices only. Ferry is
#      put in your desktop's apps, "Send with Ferry" in the file managers' menus (GNOME Files has it under Scripts),
#      and its tray icon starts with your desktop where it has a tray. A Ferry from Nightdrive's plugin is replaced, and its box, phones and notifications come
#      along.
#
# Options:
#   --beta          the latest release, pre-releases included
#   --from PATH     a release's ferry-linux.tar.gz, or a checkout's linux/ folder, instead of downloading (whoever
#                   passes it has checked it: Ferry's update and nightdrive.sh's script have)
#   --no-packages   skip step 1
#   --no-tray       no tray icon at login (a desktop with its own Ferry menu, like Nightdrive's top bar); it stays off
#                   across updates, and `ferry tray on` brings it back
#   --managed-by NAME
#                   NAME updates Ferry here (Nightdrive installs the release it pinned), so Ferry doesn't offer its own
#                   update; it is written to ~/.config/ferry/managed, and removing that file lets Ferry update itself
#
# For testing a release that isn't on GitHub: FERRY_DOWNLOAD_URL (https, http or file) downloads the tarball from
# there instead, and only with FERRY_DOWNLOAD_SHA256, the tarball's sha256, which it must match. Only the address of a
# release of Ferry's own on GitHub needs none (Ferry 1.0.0 beta 1's update gives just that): its signature is checked,
# as in step 2.
#
# Ferry's update (the button in its window, or `ferry update`) downloads the newer release's install.sh and tarball,
# checks both against the release's SHA256SUMS and its signature, and runs this script with --from that tarball. Without a
# terminal to ask for your password, it asks with the desktop's own dialog (pkexec), and only if a package is missing.
#
# To remove Ferry: ferry disable, then rm -r ~/.local/lib/ferry ~/.local/bin/ferry ~/.config/systemd/user/ferry.service
# ~/.local/share/applications/sh.nightdrive.Ferry.desktop ~/.config/autostart/sh.nightdrive.Ferry.desktop
# ~/.local/share/icons/hicolor/*/apps/sh.nightdrive.Ferry.png "$HOME/.local/share/nautilus/scripts/Send with Ferry"
# ~/.local/share/kio/servicemenus/sh.nightdrive.Ferry.desktop ~/.local/share/nemo/actions/ferry.nemo_action
# (its state, with the box, is ~/.local/share/ferry).
set -euo pipefail

REPO=nightdrive-sh/ferry
ASSET=ferry-linux.tar.gz
LIB=$HOME/.local/lib/ferry
BIN=$HOME/.local/bin
# The public half of Ferry's release key (an Ed25519 key's SubjectPublicKeyInfo, base64): linux/release.sh signs each
# release's SHA256SUMS with its private half. ferry/updates.py pins the same key, and release.sh checks they agree.
RELEASE_KEY=MCowBQYDK2VwAyEAYT1xzgtMmr5MqCTXrcXGjtVau/Btkf4rFi0GBWtG1LQ=

# What comes from GitHub comes only over HTTPS with TLS 1.2 or newer, also after a redirect (GitHub's downloads are
# redirects to its storage, and --proto holds for those too): curl would otherwise follow one to plain http
CURL=(curl --proto '=https' --tlsv1.2)

say() { printf '\033[1m%s\033[0m\n' "$*"; }
fail() { printf 'Ferry: %s\n' "$*" >&2; exit 1; }

# sudo where it can ask for the password (a terminal, even under curl | bash), else the desktop's dialog: Ferry's
# update button runs this script without a terminal
as_root() {
  if sudo -n true 2>/dev/null || ( : </dev/tty ) 2>/dev/null; then
    sudo "$@"
  elif command -v pkexec >/dev/null; then
    pkexec "$@"
  else
    fail "this needs root, and there's no terminal or pkexec to ask with: run it in a terminal"
  fi
}

# A desktop to show Ferry's window on: a computer without one (a server) gets the server only, without GTK
has_desktop() {
  compgen -G "/usr/share/wayland-sessions/*.desktop" >/dev/null || compgen -G "/usr/share/xsessions/*.desktop" >/dev/null
}

# The packages of $@ that aren't installed, for the package manager $1
missing_packages() {
  local manager=$1 p
  shift
  for p in "$@"; do
    case $manager in
      apt) [[ $(dpkg-query -W -f='${Status}' "$p" 2>/dev/null) == *"ok installed" ]] || echo "$p" ;;
      dnf) rpm -q --whatprovides "$p" >/dev/null 2>&1 || echo "$p" ;;
      pacman) pacman -T "$p" >/dev/null || echo "$p" ;;
    esac
  done
}

package_manager() {
  local id=""
  # shellcheck disable=SC1091
  [[ -r /etc/os-release ]] && id=$(. /etc/os-release; echo " ${ID:-} ${ID_LIKE:-} ")
  case $id in
    *" debian "*|*" ubuntu "*) echo apt ;;
    *" fedora "*|*" rhel "*) echo dnf ;;
    *" arch "*) echo pacman ;;
    *) for m in apt-get dnf pacman; do command -v $m >/dev/null && { echo "${m%-get}"; return; }; done ;;
  esac
}

install_packages() {
  local manager missing pkgs app
  manager=$(package_manager)
  case $manager in
    apt)
      pkgs="python3 python3-cryptography wl-clipboard xclip xprintidle libnotify-bin qrencode xdg-utils libglib2.0-bin
        xdg-user-dirs curl ca-certificates openssl"
      app="python3-gi gir1.2-gtk-4.0 librsvg2-common" ;;
    dnf)
      # No xprintidle: Fedora hasn't packaged it, and its GNOME and KDE have no X11 session any more
      pkgs="python3 python3-cryptography wl-clipboard xclip libnotify qrencode xdg-utils glib2 xdg-user-dirs curl openssl"
      app="python3-gobject gtk4 librsvg2" ;;
    pacman)
      pkgs="python python-cryptography wl-clipboard xclip xprintidle libnotify qrencode xdg-utils glib2 xdg-user-dirs curl openssl"
      app="python-gobject gtk4 librsvg" ;;
    *)
      fail "no apt, dnf or pacman here. Install Python 3 with cryptography, wl-clipboard, xclip, xprintidle, notify-send,
qrencode, xdg-utils, gdbus and openssl 3 (and for the window PyGObject with GTK 4) yourself, then run this again with --no-packages" ;;
  esac
  has_desktop || app=""
  # shellcheck disable=SC2086
  missing=$(missing_packages "$manager" $pkgs $app | xargs)
  [[ -n $missing ]] || return 0
  say "Installing what Ferry uses ($manager): $missing"
  case $manager in
    apt)
      # Ubuntu's unattended upgrades hold the lock for a while after a computer starts: wait for them, as apt does
      # when asked (it says "Waiting for cache lock"), rather than stop
      as_root apt-get -o DPkg::Lock::Timeout=600 update -qq </dev/null
      # shellcheck disable=SC2086
      as_root env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=600 install -y -qq \
        --no-install-recommends $missing </dev/null ;;
    dnf)
      # shellcheck disable=SC2086
      as_root dnf install -y -q $missing </dev/null ;;
    pacman)
      # Only what's missing: on Arch, upgrading one installed package without the rest (pacman -S curl on a system a
      # little behind) can break the others
      # shellcheck disable=SC2086
      as_root pacman -S --noconfirm $missing </dev/null \
        || fail "pacman couldn't install them: update the system first (sudo pacman -Syu), then run this again" ;;
  esac
}

# The download address of the latest release's tarball. GitHub's "latest" skips pre-releases, so with --beta it is
# the newest release that has the tarball, whatever it is.
release_url() {
  local beta=$1
  if (( ! beta )); then
    echo "https://github.com/$REPO/releases/latest/download/$ASSET"
  else
    "${CURL[@]}" -fsSL "https://api.github.com/repos/$REPO/releases?per_page=20" | python3 -c '
import json, sys
for r in json.load(sys.stdin):
    for a in r.get("assets", []):
        if not r.get("draft") and a.get("name") == sys.argv[1]:
            print(a["browser_download_url"])
            sys.exit()
sys.exit("no release has " + sys.argv[1])' "$ASSET"
  fi
}

# Whether $1 is exactly the address GitHub gives the tarball of a release of Ferry's (its tag v1.2.3 or v1.2.3-beta.4).
# The whole address is matched, so nothing that another server, repository or file could hide in fits: no user or port,
# no .. or %2e in the tag, no query.
is_release_url() {
  local base=https://github.com/$REPO/releases/download tag='v[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?'
  [[ $1 =~ ^"$base"/$tag/"$ASSET"$ ]]
}

# That the release in the folder $1 is one Ferry made: its SHA256SUMS signed with the release key (SHA256SUMS.sig),
# and its tarball the one SHA256SUMS names. Each refusal is one line, and nothing is installed.
verify_release() {
  local dir=$1 want
  [[ -s $dir/SHA256SUMS.sig ]] || fail "the release has no signature (SHA256SUMS.sig): not installed"
  command -v openssl >/dev/null || fail "checking the release's signature needs openssl: install it, then run this again"
  [[ $(openssl version 2>/dev/null) == "OpenSSL "[3-9]* ]] \
    || fail "checking the release's signature needs OpenSSL 3 or newer (this is $(openssl version 2>/dev/null))"
  printf -- '-----BEGIN PUBLIC KEY-----\n%s\n-----END PUBLIC KEY-----\n' "$RELEASE_KEY" >"$dir/release-key.pem"
  openssl pkeyutl -verify -rawin -pubin -inkey "$dir/release-key.pem" -in "$dir/SHA256SUMS" \
      -sigfile "$dir/SHA256SUMS.sig" >/dev/null 2>&1 \
    || fail "the release's signature (SHA256SUMS.sig) isn't Ferry's: not installed"
  want=$(awk -v n="$ASSET" '$2 == n || $2 == "*" n { print tolower($1); exit }' "$dir/SHA256SUMS")
  [[ $want =~ ^[0-9a-f]{64}$ ]] || fail "the release's SHA256SUMS has no $ASSET: not installed"
  [[ $(sha256sum "$dir/$ASSET" | cut -d' ' -f1) == "$want" ]] \
    || fail "$ASSET isn't the file the release's signed SHA256SUMS names (its sha256 differs): not installed"
}

# Ferry's files from a checkout's linux/, a tarball or the release, into the folder $2
fetch() {
  local from=$1 dest=$2 beta=$3 url
  mkdir "$dest/ferry"
  if [[ -d $from ]]; then
    say "Installing Ferry from $from"
    cp -RL "$from/bin" "$from/ferry" "$from/web" "$from/systemd" "$from/app" "$dest/ferry/"
  else
    if [[ -n $from ]]; then
      [[ -f $from ]] || fail "no such file: $from"
      cp "$from" "$dest/$ASSET"
    elif [[ -n ${FERRY_DOWNLOAD_URL:-} ]] \
        && { [[ -n ${FERRY_DOWNLOAD_SHA256:-} ]] || ! is_release_url "$FERRY_DOWNLOAD_URL"; }; then
      # A test release, served from wherever (a Mac's http server, a VM's shared folder): only the sha256 it is given
      # vouches for it, so there is none without one
      [[ ${FERRY_DOWNLOAD_SHA256:-} =~ ^[0-9a-fA-F]{64}$ ]] \
        || fail "FERRY_DOWNLOAD_URL needs FERRY_DOWNLOAD_SHA256, the tarball's sha256"
      say "Downloading Ferry: $FERRY_DOWNLOAD_URL"
      curl --proto '=https,http,file' -fL --progress-bar -o "$dest/$ASSET" "$FERRY_DOWNLOAD_URL" \
        || fail "couldn't download $FERRY_DOWNLOAD_URL"
      [[ $(sha256sum "$dest/$ASSET" | cut -d' ' -f1) == "${FERRY_DOWNLOAD_SHA256,,}" ]] \
        || fail "$FERRY_DOWNLOAD_URL isn't the file FERRY_DOWNLOAD_SHA256 names (its sha256 differs): not installed"
    else
      # The release Ferry 1.0.0 beta 1's update found (it gives its address and no sha256), or the latest: both are
      # trusted only for their signature
      url=${FERRY_DOWNLOAD_URL:-}
      [[ -n $url ]] || url=$(release_url "$beta") || fail "couldn't find a release of Ferry"
      say "Downloading Ferry: $url"
      "${CURL[@]}" -fL --progress-bar -o "$dest/$ASSET" "$url" || fail "couldn't download $url"
      # The sums and their signature from the same release, beside the tarball. A release without a signature has
      # none to download, which verify_release refuses as such.
      "${CURL[@]}" -fsSL -o "$dest/SHA256SUMS" "${url%/*}/SHA256SUMS" || fail "couldn't download the release's SHA256SUMS"
      "${CURL[@]}" -fsSL -o "$dest/SHA256SUMS.sig" "${url%/*}/SHA256SUMS.sig" || rm -f "$dest/SHA256SUMS.sig"
      verify_release "$dest"
    fi
    tar -xzf "$dest/$ASSET" -C "$dest" 2>/dev/null || fail "$ASSET isn't a Ferry release"
  fi
  [[ -f $dest/ferry/bin/ferry && -d $dest/ferry/web && -f $dest/ferry/systemd/ferry.service ]] \
    || fail "that isn't a Ferry release (bin/ferry, web/ and systemd/ferry.service)"
  find "$dest/ferry" -name __pycache__ -prune -exec rm -rf {} +
  chmod +x "$dest/ferry/bin/ferry"
}

# All in functions, so that bash has read the whole script before it runs any of it (curl … | bash)
main() {
  local beta=0 from="" packages=1 tray=1 managed="" tmp version
  while (( $# )); do
    case $1 in
      --beta) beta=1 ;;
      --from) from=${2:?--from needs a path}; shift ;;
      --no-packages) packages=0 ;;
      --no-tray) tray=0 ;;
      --managed-by) managed=${2:?--managed-by needs a name}; shift ;;
      -h|--help) sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
      *) echo "Unknown option: $1 (see --help)" >&2; exit 2 ;;
    esac
    shift
  done

  (( EUID != 0 )) || fail "run this as yourself, not as root: Ferry is installed for one user, and asks sudo for what needs it"
  command -v systemctl >/dev/null || fail "Ferry runs as a systemd user service, and this system has no systemd"

  # 1. Packages
  (( ! packages )) || install_packages

  # 2. Ferry. The new copy goes in whole, then replaces the old one, so a failed copy leaves the old one working.
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064   # expanded now on purpose: tmp is main's own, gone when the trap runs
  trap "rm -rf '$tmp'" EXIT
  fetch "$from" "$tmp" "$beta"
  version=$(python3 "$tmp/ferry/bin/ferry" version) || fail "this Ferry doesn't run here (python3 bin/ferry version)"
  mkdir -p "$(dirname "$LIB")" "$BIN"
  rm -rf "$LIB.new" "$LIB.old"
  cp -R "$tmp/ferry" "$LIB.new"
  [[ ! -e $LIB ]] || mv "$LIB" "$LIB.old"
  mv "$LIB.new" "$LIB"
  rm -rf "$LIB.old"
  ln -sfn "$LIB/bin/ferry" "$BIN/ferry"   # also over Nightdrive's plugin's ferry
  say "Ferry $version is in $LIB"

  # 3. Tailscale's permission, unless this user has it already (an update)
  if command -v tailscale >/dev/null \
      && ! tailscale debug prefs 2>/dev/null | grep -q "\"OperatorUser\": \"$USER\""; then
    say "Letting $USER publish Ferry on the tailnet: sudo tailscale set --operator=$USER"
    as_root tailscale set --operator="$USER" </dev/null \
      || echo "That didn't work. Once Tailscale is running, run it yourself, then: ferry enable" >&2
  fi
  (( tray )) || "$LIB/bin/ferry" tray off
  # Before `ferry enable` starts anything: a window opened now doesn't offer an update its owner would go round
  if [[ -n $managed ]]; then
    mkdir -p "${XDG_CONFIG_HOME:-$HOME/.config}/ferry"
    printf '%s\n' "$managed" >"${XDG_CONFIG_HOME:-$HOME/.config}/ferry/managed"
  fi

  # 4. The service
  systemctl --user show-environment >/dev/null 2>&1 \
    || fail "no systemd user session to run Ferry in. Log in to this computer (or: sudo loginctl enable-linger $USER), then run this again"
  say "Starting Ferry"
  echo
  if "$LIB/bin/ferry" enable </dev/null; then
    echo
    # An update (or a move from Nightdrive's plugin) already has its phones: asking to add one again would mislead
    phones=$("$LIB/bin/ferry" list --json 2>/dev/null | python3 -c 'import json, sys; print(json.load(sys.stdin).get("push") or 0)' 2>/dev/null) || phones=0
    if (( ${phones:-0} > 0 )); then
      say "Ferry is on, and in your apps."
    else
      say "Ferry is on, and in your apps. Add your phone: Add Device in Ferry's window, or ferry qr in a terminal."
    fi
  elif ! command -v tailscale >/dev/null; then
    echo
    say "Ferry is running. Your devices reach it over Tailscale, which isn't installed:"
    echo "  1. Install Tailscale: https://tailscale.com/download/linux"
    echo "  2. Log in: sudo tailscale up"
    echo "  3. Turn on HTTPS certificates for your tailnet: https://login.tailscale.com/admin/dns"
    echo "  4. Run: sudo tailscale set --operator=\$USER, then: ferry enable"
  else
    echo
    say "Ferry is running, but not on your tailnet yet: see above, then run: ferry enable"
  fi
  case ":$PATH:" in
    *":$BIN:"*) ;;
    *) echo "Note: $BIN isn't in your PATH, so the ferry command needs its full path ($BIN/ferry) until you add it." ;;
  esac
}

main "$@"
