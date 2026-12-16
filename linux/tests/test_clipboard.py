"""Send Clipboard from the command line and a desktop's menu (`ferry send-clipboard`): a text as a text, an image (a
screenshot) as an image file, files copied in a file manager as files. Run from linux/:

    python3 -m unittest discover -s tests -p test_clipboard.py
"""
import os
import subprocess
import tempfile
import time
import unittest
from unittest import mock

from load import clipboard, computers

PNG = b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"
WAYLAND = {"WAYLAND_DISPLAY": "wayland-0", "DISPLAY": ":0"}   # a Wayland desktop with XWayland
X11 = {"DISPLAY": ":0"}


def have(*tools):
    return lambda name: f"/usr/bin/{name}" if name in tools else None


class Clipboard:
    """wl-paste and xclip over a clipboard holding {type: bytes} in that order; only the tools in `works` answer."""

    def __init__(self, held, works=("wl-paste", "xclip")):
        self.held, self.works, self.calls = held, works, []

    def __call__(self, cmd, input=None, **kw):
        self.calls.append(cmd)
        if cmd[0] not in self.works:
            return subprocess.CompletedProcess(cmd, 1, b"")
        if "--list-types" in cmd or "TARGETS" in cmd:
            names = list(self.held) if cmd[0] == "wl-paste" else ["TIMESTAMP", "TARGETS"] + list(self.held)
            return subprocess.CompletedProcess(cmd, 0 if self.held else 1, "\n".join(names).encode() + b"\n")
        kind = cmd[cmd.index("--type" if cmd[0] == "wl-paste" else "-t") + 1] if ("--type" in cmd or "-t" in cmd) \
            else "text"
        if kind == "text":   # wl-paste's own pick of a text type, and xclip's without -t
            kind = next((t for t in self.held if t.startswith("text/plain") or t == "UTF8_STRING"), "")
        if kind not in self.held:
            return subprocess.CompletedProcess(cmd, 1, b"")
        return subprocess.CompletedProcess(cmd, 0, self.held[kind])


def outgoing(held, env=WAYLAND, **kw):
    return clipboard.outgoing(env=env, run=Clipboard(held, **kw), have=have("wl-paste", "wl-copy", "xclip"))


class What(unittest.TestCase):
    def test_a_screenshot_is_an_image(self):   # grim | wl-copy: the clipboard has only image/png
        self.assertEqual(outgoing({"image/png": PNG}), ("image", PNG, "image/png"))

    def test_a_text_stays_text(self):
        self.assertEqual(outgoing({"text/plain;charset=utf-8": "Grüße".encode(), "UTF8_STRING": b"x"}),
                         ("text", "Grüße"))

    def test_png_before_the_types_an_app_converts_to(self):   # a GTK app offers its image as bmp, tiff, jpeg…
        held = {"image/bmp": b"BM", "image/jpeg": b"\xff\xd8", "image/png": PNG}
        self.assertEqual(outgoing(held)[2], "image/png")

    def test_a_jpeg_alone_goes_as_a_jpeg(self):
        self.assertEqual(outgoing({"image/jpeg": b"\xff\xd8"}), ("image", b"\xff\xd8", "image/jpeg"))

    def test_copy_image_in_a_browser_is_the_image(self):   # its HTML (an <img> tag) comes after it, or before
        self.assertEqual(outgoing({"image/png": PNG, "text/html": b"<img src=x>"})[0], "image")
        self.assertEqual(outgoing({"text/html": b"<img src=x>", "image/png": PNG})[0], "image")

    def test_a_picture_beside_copied_cells_isnt_sent_for_them(self):   # LibreOffice: the text first, then a picture
        held = {"application/x-openoffice-embed-source-xml": b"", "text/plain;charset=utf-8": b"12\t34",
                "image/png": PNG}
        self.assertEqual(outgoing(held), ("text", "12\t34"))

    def test_an_image_offered_before_its_text(self):   # as on the Mac: one that leads with an image is an image
        self.assertEqual(outgoing({"image/png": PNG, "text/plain": b"photo.png"})[0], "image")

    def test_on_x11(self):   # xclip's TARGETS has its own names first
        self.assertEqual(outgoing({"image/png": PNG}, env=X11), ("image", PNG, "image/png"))
        self.assertEqual(outgoing({"UTF8_STRING": b"code", "image/png": PNG}, env=X11), ("text", "code"))

    def test_gnomes_clipboard_through_xwayland(self):   # Mutter doesn't serve wl-paste: xclip does
        self.assertEqual(outgoing({"image/png": PNG}, works=("xclip",)), ("image", PNG, "image/png"))

    def test_nothing(self):
        self.assertIsNone(outgoing({}))
        self.assertIsNone(outgoing({"text/plain": b"  \n"}))
        self.assertIsNone(clipboard.outgoing(env={}, run=Clipboard({"image/png": PNG}), have=have("wl-paste")))

    def test_files_copied_in_a_file_manager(self):
        with tempfile.TemporaryDirectory() as d:
            a, b = os.path.join(d, "a photo.jpg"), os.path.join(d, "notes.txt")
            for p in (a, b):
                open(p, "w").close()
            uris = f"file://{a.replace(' ', '%20')}\r\nfile://{b}\r\nfile:///gone.txt\r\n".encode()
            held = {"x-special/gnome-copied-files": b"copy\n", "text/uri-list": uris, "text/plain": b"a photo.jpg"}
            self.assertEqual(outgoing(held), ("files", [a, b]))

    def test_a_copied_link_is_text(self):   # a browser's link is a uri-list too, of no local file
        held = {"text/uri-list": b"https://example.com/\r\n", "text/plain": b"https://example.com/"}
        self.assertEqual(outgoing(held), ("text", "https://example.com/"))


class Send(unittest.TestCase):
    """The image goes as a file named as Ferry's window names it, marked clip so another computer puts it on its own
    clipboard; the file made for the send doesn't stay behind."""

    def setUp(self):
        self.sent = []

        def send(dev, files=None, text=None, clip=False):
            self.sent.append((files and [(os.path.basename(p), self.read(p)) for p in files], text, clip))
            self.paths = files
            return "sent", "it"
        p = mock.patch.object(computers, "send", send)
        p.start()
        self.addCleanup(p.stop)
        self.dev = {"id": "studio", "name": "Studio", "kind": "computer"}

    @staticmethod
    def read(path):
        with open(path, "rb") as f:
            return f.read()

    def test_an_image(self):
        clipboard.send(self.dev, ("image", PNG, "image/png"))
        [(files, text, clip)] = self.sent
        self.assertRegex(files[0][0], r"^Clipboard \d{4}-\d\d-\d\d \d\d\.\d\d\.\d\d\.png$")
        self.assertEqual((files[0][1], text, clip), (PNG, None, True))
        self.assertFalse(os.path.exists(os.path.dirname(self.paths[0])))

    def test_a_jpeg_is_named_one(self):   # the type the other end takes comes from the name
        self.assertTrue(clipboard.image_name("image/jpeg", time.time()).endswith(".jpg"))

    def test_a_text_goes_onto_the_other_clipboard(self):
        clipboard.send(self.dev, ("text", "801566"))
        self.assertEqual(self.sent, [(None, "801566", True)])

    def test_copied_files_go_as_files(self):   # as from the window: into the box, not onto a clipboard
        with tempfile.NamedTemporaryFile() as f:
            clipboard.send(self.dev, ("files", [f.name]))
            self.assertEqual(self.sent[0][1:], (None, False))


if __name__ == "__main__":
    unittest.main()
