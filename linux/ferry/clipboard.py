"""Send Clipboard from the command line, the tray and a desktop's own menu (Nightdrive's runs `ferry send-clipboard`):
what is on the clipboard, sent as Ferry's window and the Mac app send it. Files copied in a file manager go as files,
an image (a screenshot) as an image file, which another computer puts on its own clipboard, and a text as a text,
which goes onto that computer's clipboard. The clipboard's tools are desktop.py's: wl-clipboard, else xclip."""
import os
import shutil
import tempfile
import time
import urllib.parse

from . import computers, desktop

# The image types sent as they are, best first, with the extension that names their file (the type the other end
# takes comes from it). A GTK app offers its image in many types it converts to; PNG is the one every app offers.
IMAGES = {"image/png": ".png", "image/jpeg": ".jpg", "image/webp": ".webp", "image/gif": ".gif"}
# A plain text, under Wayland's names and X11's
PLAIN = ("text/plain", "UTF8_STRING", "STRING", "TEXT")
NOTHING = "Nothing on the clipboard"


def types(**kw):
    """The types the clipboard offers, in its order; [] when it is empty or there is no desktop."""
    out = desktop.clip_run({"wayland": ["wl-paste", "--list-types"],
                            "x11": ["xclip", "-selection", "clipboard", "-t", "TARGETS", "-out"]}, out=True, **kw)
    return [t.strip() for t in (out or b"").decode(errors="replace").splitlines() if t.strip()]


def read(kind, **kw):
    """The clipboard's content in one type, as bytes; b"" without it."""
    return desktop.clip_run({"wayland": ["wl-paste", "--no-newline", "--type", kind],
                             "x11": ["xclip", "-selection", "clipboard", "-t", kind, "-out"]}, out=True, **kw) or b""


def image_type(offered):
    """The image type to send from the types offered, or "". As on the Mac (ClipboardPick), an image wins over a text
    only when it comes first: LibreOffice and others put a picture of the copied cells beside their text, while a
    browser's Copy Image puts the image before its HTML. With no plain text, an image always wins (a screenshot)."""
    found = [t for t in IMAGES if t in offered]
    if not found:
        return ""
    plain = [i for i, t in enumerate(offered) if t.split(";")[0] in PLAIN]
    first_image = min(offered.index(t) for t in found)
    return found[0] if not plain or first_image < plain[0] else ""


def copied_files(uri_list):
    """The local files a file manager's copy names (text/uri-list), the ones still there."""
    out = []
    for line in uri_list.decode(errors="replace").splitlines():
        u = urllib.parse.urlparse(line.strip())
        if u.scheme == "file" and u.netloc in ("", "localhost"):
            path = urllib.parse.unquote(u.path)
            if os.path.exists(path):
                out.append(path)
    return out


def outgoing(**kw):
    """What Send Clipboard sends: ("files", paths), ("image", data, type), ("text", text), or None when nothing on the
    clipboard can be sent."""
    offered = types(**kw)
    if "text/uri-list" in offered:   # a browser's copied link is a uri-list too: only local files count
        paths = copied_files(read("text/uri-list", **kw))
        if paths:
            return "files", paths
    kind = image_type(offered)
    if kind:
        data = read(kind, **kw)
        if data:
            return "image", data, kind
    text = desktop.paste_text(**kw)
    return ("text", text) if text.strip() else None


def image_name(kind, now=None):
    """The file an image from the clipboard is sent as, named as Ferry's window names it."""
    return time.strftime("Clipboard %Y-%m-%d %H.%M.%S", time.localtime(now)) + IMAGES[kind]


def send(dev, out):
    """Sends outgoing()'s out to dev (computers.send's answer). An image is written to a file of its own for the send,
    which the box or the outbox links or copies, so it goes once sent."""
    if out[0] == "files":
        return computers.send(dev, files=out[1])
    if out[0] == "text":
        return computers.send(dev, text=out[1], clip=True)
    d = tempfile.mkdtemp(prefix="ferry-")
    try:
        path = os.path.join(d, image_name(out[2]))
        with open(path, "wb") as f:
            f.write(out[1])
        return computers.send(dev, files=[path], clip=True)
    finally:
        shutil.rmtree(d, ignore_errors=True)
