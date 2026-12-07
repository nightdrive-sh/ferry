"""The release's signature: linux/release.sh signs SHA256SUMS (SHA256SUMS.sig), and install.sh installs a downloaded
release only when that signature is the release key's and the tarball is the one the sums name. Signed with the test
key (tests/keys/release-test.key), install.sh pinning it in a copy. Run from linux/:

    python3 -m unittest discover -s tests -p test_release.py
"""
import os
import pathlib
import re
import shutil
import subprocess
import tempfile
import unittest

from load import LINUX

KEYS = os.path.join(LINUX, "tests", "keys")
TEST_KEY = os.path.join(KEYS, "release-test.key")
TEST_PUBLIC = "".join(l for l in pathlib.Path(KEYS, "release-test.pub").read_text().splitlines()
                      if not l.startswith("-----"))


def openssl_3():
    try:
        return subprocess.run(["openssl", "version"], capture_output=True, text=True).stdout.startswith("OpenSSL 3")
    except OSError:
        return False


@unittest.skipUnless(openssl_3() and shutil.which("sha256sum"), "needs OpenSSL 3 and sha256sum")
class Release(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # release.sh replaces its folder's build/: it runs in a copy of linux/, not in the checkout
        cls.tmp = tempfile.TemporaryDirectory()
        cls.linux = pathlib.Path(cls.tmp.name, "linux")
        cls.linux.mkdir()
        for name in ("bin", "ferry", "app", "web", "systemd"):
            shutil.copytree(os.path.join(LINUX, name), cls.linux / name, symlinks=False,
                            ignore=shutil.ignore_patterns("__pycache__"))
        for name in ("install.sh", "release.sh"):
            shutil.copy2(os.path.join(LINUX, name), cls.linux / name)
        shutil.copytree(KEYS, cls.linux / "tests" / "keys")
        cls.made = cls.release(FERRY_SIGNING_KEY=TEST_KEY)
        cls.build = cls.linux / "build"

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    @classmethod
    def release(cls, **env):
        return subprocess.run(["bash", str(cls.linux / "release.sh")], capture_output=True, text=True,
                              env={**os.environ, **env})

    def setUp(self):
        # A downloaded release: what install.sh's fetch puts in its folder before verify_release
        self.dir = pathlib.Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.dir)
        for name in ("ferry-linux.tar.gz", "SHA256SUMS", "SHA256SUMS.sig"):
            shutil.copy(self.build / name, self.dir / name)

    def verify(self, key=TEST_PUBLIC):
        """install.sh's verify_release on self.dir, pinning key: (exit code, what it said)."""
        script = (self.linux / "install.sh").read_text()
        script = "\n".join(f"RELEASE_KEY={key}" if l.startswith("RELEASE_KEY=") else l
                           for l in script.splitlines() if l != 'main "$@"')
        r = subprocess.run(["bash", "-c", script + '\nverify_release "$1"', "verify", str(self.dir)],
                           capture_output=True, text=True)
        return r.returncode, r.stderr.strip()

    def test_release_sh_writes_the_signature_beside_the_sums(self):
        self.assertEqual(self.made.returncode, 0, self.made.stderr)
        self.assertEqual((self.build / "SHA256SUMS.sig").stat().st_size, 64)   # a raw Ed25519 signature
        r = subprocess.run(["openssl", "pkeyutl", "-verify", "-rawin", "-pubin", "-inkey",
                            os.path.join(KEYS, "release-test.pub"), "-in", str(self.build / "SHA256SUMS"),
                            "-sigfile", str(self.build / "SHA256SUMS.sig")], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_a_good_signature_installs(self):
        self.assertEqual(self.verify(), (0, ""))

    def test_a_missing_signature_is_refused_in_one_line(self):
        (self.dir / "SHA256SUMS.sig").unlink()
        self.assertEqual(self.verify(), (1, "Ferry: the release has no signature (SHA256SUMS.sig): not installed"))

    def test_tampered_sums_are_refused(self):
        # Someone who can replace the release's files can write sums for a tarball of their own, not sign them
        (self.dir / "ferry-linux.tar.gz").write_bytes(b"another tarball")
        sums = subprocess.run(["sha256sum", "ferry-linux.tar.gz"], cwd=self.dir, capture_output=True,
                              text=True).stdout
        (self.dir / "SHA256SUMS").write_text(sums)
        self.assertEqual(self.verify(),
                         (1, "Ferry: the release's signature (SHA256SUMS.sig) isn't Ferry's: not installed"))

    def test_a_tampered_signature_is_refused(self):
        sig = (self.dir / "SHA256SUMS.sig").read_bytes()
        (self.dir / "SHA256SUMS.sig").write_bytes(bytes([sig[0] ^ 1]) + sig[1:])
        self.assertEqual(self.verify()[0], 1)
        self.assertIn("isn't Ferry's", self.verify()[1])

    def test_another_key_s_signature_is_refused(self):
        other = subprocess.run("openssl genpkey -algorithm ed25519 | openssl pkey -pubout", shell=True,
                               capture_output=True, text=True).stdout
        key = "".join(l for l in other.splitlines() if not l.startswith("-----"))
        self.assertEqual(self.verify(key)[0], 1)

    def test_a_tarball_the_signed_sums_don_t_name_is_refused(self):
        (self.dir / "ferry-linux.tar.gz").write_bytes(b"another tarball")
        self.assertEqual(self.verify(), (1, "Ferry: ferry-linux.tar.gz isn't the file the release's signed SHA256SUMS"
                                            " names (its sha256 differs): not installed"))

    def test_release_sh_says_when_it_signs_with_a_key_install_sh_doesn_t_pin(self):
        script = self.linux / "install.sh"
        updates = self.linux / "ferry" / "updates.py"
        saved = script.read_text(), updates.read_text()
        other = "MCowBQYDK2VwAyEA" + "A" * 43 + "="
        try:
            # (whatever key the checkout pins: the test key until the real one, the real one since)
            script.write_text(re.sub(r"(?m)^RELEASE_KEY=.*$", f"RELEASE_KEY={other}", saved[0]))
            updates.write_text(re.sub(r'(?m)^RELEASE_KEY = ".*"$', f'RELEASE_KEY = "{other}"', saved[1]))
            r = self.release(FERRY_SIGNING_KEY=TEST_KEY)
            self.assertEqual(r.returncode, 0, r.stderr)
            self.assertIn("for testing, not for a release", r.stderr)   # (the test key, or any unpinned one)
            # ...and stops when the two pins disagree
            updates.write_text(saved[1])
            r = self.release(FERRY_SIGNING_KEY=TEST_KEY)
            self.assertNotEqual(r.returncode, 0)
            self.assertIn("should be the same public key", r.stderr)
        finally:
            script.write_text(saved[0])
            updates.write_text(saved[1])
            self.__class__.made = self.release(FERRY_SIGNING_KEY=TEST_KEY)

    def test_release_sh_won_t_make_a_release_with_the_test_key_pinned(self):
        if (self.linux / "install.sh").read_text().count(f"RELEASE_KEY={TEST_PUBLIC}\n") == 0:
            self.skipTest("install.sh pins the real key")
        r = self.release(FERRY_SIGNING_KEY="")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("still pins the test key", r.stderr)


if __name__ == "__main__":
    unittest.main()
