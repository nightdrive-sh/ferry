"""What install.sh downloads and trusts when it is given an address (FERRY_DOWNLOAD_URL): Ferry 1.0.0 beta 1's update
runs the newer release's install.sh with the tarball's address and no sha256. Ferry's own release address is then
checked as any release is, with the signature; any other address needs the sha256. curl is a fake that serves a
folder as one release and writes down what it was asked; the release key is the test key. Run from linux/:

    python3 -m unittest discover -s tests -p test_download.py
"""
import hashlib
import os
import pathlib
import shutil
import subprocess
import tarfile
import tempfile
import unittest

from load import LINUX
from test_release import TEST_KEY, TEST_PUBLIC, openssl_3

RELEASE = "https://github.com/nightdrive-sh/ferry/releases/download/v1.0.0-beta.4/"
TARBALL = RELEASE + "ferry-linux.tar.gz"
NEEDS_SHA256 = "Ferry: FERRY_DOWNLOAD_URL needs FERRY_DOWNLOAD_SHA256, the tarball's sha256"

# Any address's last part is served from $SERVED, so that a look-alike address would install if install.sh let it
FAKE_CURL = """#!/bin/bash
printf '%s\\n' "$*" >>"$ASKED"
while (( $# )); do
  case $1 in -o) out=$2; shift ;; --proto) shift ;; -*) ;; *) url=$1 ;; esac
  shift
done
name=${url%%\\?*}
cp "$SERVED/${name##*/}" "$out" 2>/dev/null || exit 22
"""


@unittest.skipUnless(openssl_3() and shutil.which("sha256sum"), "needs OpenSSL 3 and sha256sum")
class Download(unittest.TestCase):
    def setUp(self):
        self.tmp = pathlib.Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        self.served = self.tmp / "served"
        for d in ("served", "bin", "tree/bin", "tree/web", "tree/systemd"):
            (self.tmp / d).mkdir(parents=True)
        curl = self.tmp / "bin" / "curl"
        curl.write_text(FAKE_CURL)
        curl.chmod(0o755)
        (self.tmp / "tree/bin/ferry").write_text("the new Ferry")
        (self.tmp / "tree/systemd/ferry.service").write_text("")
        self.pack(self.served / "ferry-linux.tar.gz")
        self.write_sums()
        self.sign()

    def pack(self, path):
        with tarfile.open(path, "w:gz") as t:
            t.add(self.tmp / "tree", "ferry")

    def sha256(self):
        return hashlib.sha256((self.served / "ferry-linux.tar.gz").read_bytes()).hexdigest()

    def write_sums(self):
        (self.served / "SHA256SUMS").write_text(f"{self.sha256()}  ferry-linux.tar.gz\n")

    def sign(self, key=TEST_KEY):
        subprocess.run(["openssl", "pkeyutl", "-sign", "-rawin", "-inkey", key, "-in", self.served / "SHA256SUMS",
                        "-out", self.served / "SHA256SUMS.sig"], check=True, capture_output=True)

    def tamper(self):
        (self.tmp / "tree/bin/ferry").write_text("someone else's Ferry")
        self.pack(self.served / "ferry-linux.tar.gz")

    def fetch(self, url, sha256=None):
        """install.sh's fetch with that address: (whether Ferry's files came, its error). self.asked: curl's calls."""
        script = pathlib.Path(LINUX, "install.sh").read_text()
        script = "\n".join(f"RELEASE_KEY={TEST_PUBLIC}" if l.startswith("RELEASE_KEY=") else l
                           for l in script.splitlines() if l != 'main "$@"')
        dest, asked = pathlib.Path(tempfile.mkdtemp(dir=self.tmp)), self.tmp / "asked"
        asked.write_text("")
        env = {k: v for k, v in os.environ.items() if not k.startswith("FERRY_")}
        env.update(PATH=f"{self.tmp / 'bin'}:{env['PATH']}", SERVED=str(self.served), ASKED=str(asked),
                   FERRY_DOWNLOAD_URL=url)
        if sha256 is not None:
            env["FERRY_DOWNLOAD_SHA256"] = sha256
        r = subprocess.run(["bash", "-c", script + '\nfetch "" "$1" 1', "fetch", str(dest)], capture_output=True,
                           text=True, env=env)
        self.asked = asked.read_text().splitlines()
        installed = (dest / "ferry/bin/ferry").exists()
        self.assertEqual(installed, r.returncode == 0, r.stderr)
        return installed, r.stderr.strip()

    # Beta 1's update: the release's own address, no sha256
    def test_ferry_s_own_release_is_installed_with_its_signature(self):
        self.assertEqual(self.fetch(TARBALL), (True, ""))
        self.assertEqual([a.split()[-1] for a in self.asked],
                         [TARBALL, RELEASE + "SHA256SUMS", RELEASE + "SHA256SUMS.sig"])
        for a in self.asked:   # as strictly as a release it finds itself: HTTPS only, also after a redirect
            self.assertTrue(a.startswith("--proto =https --tlsv1.2 "), a)

    def test_a_full_release_s_address_too(self):
        self.assertEqual(self.fetch(TARBALL.replace("v1.0.0-beta.4", "v1.10.0")), (True, ""))

    def test_an_empty_sha256_is_none(self):
        self.assertEqual(self.fetch(TARBALL, ""), (True, ""))
        self.assertEqual(len(self.asked), 3)

    def test_an_unsigned_release_is_refused(self):
        (self.served / "SHA256SUMS.sig").unlink()
        self.assertEqual(self.fetch(TARBALL),
                         (False, "Ferry: the release has no signature (SHA256SUMS.sig): not installed"))

    def test_a_release_without_sums_is_refused(self):
        (self.served / "SHA256SUMS").unlink()
        self.assertEqual(self.fetch(TARBALL), (False, "Ferry: couldn't download the release's SHA256SUMS"))

    def test_a_tampered_tarball_is_refused(self):
        self.tamper()
        installed, said = self.fetch(TARBALL)
        self.assertFalse(installed)
        self.assertIn("isn't the file the release's signed SHA256SUMS names", said)

    def test_a_tampered_tarball_with_sums_of_its_own_is_refused(self):
        self.tamper()
        self.write_sums()
        refused = (False, "Ferry: the release's signature (SHA256SUMS.sig) isn't Ferry's: not installed")
        self.assertEqual(self.fetch(TARBALL), refused)
        other = self.tmp / "other.key"
        subprocess.run(["openssl", "genpkey", "-algorithm", "ed25519", "-out", other], check=True, capture_output=True)
        self.sign(other)
        self.assertEqual(self.fetch(TARBALL), refused)

    # Any other address: only with the sha256, and nothing is even downloaded without one
    def test_an_address_that_only_looks_like_ferry_s_needs_the_sha256(self):
        for url in (
                "http://github.com/nightdrive-sh/ferry/releases/download/v1.0.0/ferry-linux.tar.gz",
                "file:///github.com/nightdrive-sh/ferry/releases/download/v1.0.0/ferry-linux.tar.gz",
                "https://example.com/ferry-linux.tar.gz",
                # another host
                TARBALL.replace("github.com", "github.com.example.com"),
                TARBALL.replace("github.com", "githubXcom"),
                TARBALL.replace("github.com", "www.github.com"),
                TARBALL.replace("github.com", "github.com:8443"),
                TARBALL.replace("github.com", "github.com@example.com"),
                TARBALL.replace("github.com", "user@github.com"),
                "https://example.com/" + TARBALL,
                "https://example.com/?" + TARBALL,
                # another repository
                TARBALL.replace("nightdrive-sh", "someone"),
                TARBALL.replace("/ferry/", "/ferry2/"),
                # a path out of the release
                TARBALL.replace("v1.0.0-beta.4", ".."),
                TARBALL.replace("v1.0.0-beta.4", "../../../../someone/ferry/releases/download/v1.0.0"),
                TARBALL.replace("v1.0.0-beta.4", "v1.0.0/../../../../../someone/ferry/releases/download/v1.0.0"),
                TARBALL.replace("v1.0.0-beta.4", "%2e%2e"),
                TARBALL.replace("v1.0.0-beta.4", "v1.0.0%2f.."),
                TARBALL.replace("v1.0.0-beta.4", "v1.0.0\\.."),
                # a tag that isn't a release's
                TARBALL.replace("v1.0.0-beta.4", ""),
                TARBALL.replace("v1.0.0-beta.4", "v{1.0.0,1.0.1}"),
                TARBALL.replace("v1.0.0-beta.4", "nightly"),
                # something after it, or around it
                TARBALL + "?x=1",
                TARBALL + "#x",
                TARBALL + "/",
                TARBALL + "/../ferry-linux.tar.gz",
                TARBALL + "\n",
                TARBALL + "\nhttps://example.com/ferry-linux.tar.gz",
                "https://example.com/ferry-linux.tar.gz\n" + TARBALL,
                " " + TARBALL,
                TARBALL + " ",
                # another file
                RELEASE + "ferry-linuxXtar.gz",
                RELEASE + "install.sh"):
            with self.subTest(url=url):
                self.assertEqual(self.fetch(url), (False, NEEDS_SHA256))
                self.assertEqual(self.asked, [])

    def test_a_sha256_that_isn_t_one_is_refused_for_ferry_s_address_too(self):
        self.assertEqual(self.fetch(TARBALL, "abc"), (False, NEEDS_SHA256))
        self.assertEqual(self.asked, [])

    def test_another_address_installs_with_its_sha256(self):
        self.assertEqual(self.fetch("http://mac.local/ferry-linux.tar.gz", self.sha256()), (True, ""))
        self.assertEqual(len(self.asked), 1)
        installed, said = self.fetch("http://mac.local/ferry-linux.tar.gz", "0" * 64)
        self.assertFalse(installed)
        self.assertIn("isn't the file FERRY_DOWNLOAD_SHA256 names", said)


if __name__ == "__main__":
    unittest.main()
