"""E2E (Windows): the built honeyclip.exe runs `post` with a stripped PATH,
using only the OpenSSL 3 DLLs and cacert.pem that `nimble make` puts beside
it (CR-01), and local-only verbs never need TLS (WR-10).

The exe is copied with its runtime DLLs into a temp folder and run with PATH
reduced to the Windows folder, so DLLs or a cacert.pem that happen to be on
the developer's PATH (or OpenSSL 1.1 DLLs in System32) cannot mask a gap.
No network is used: the TLS check points TikTok at a closed loopback port.
"""

import os
import shutil
import subprocess
import sys
import unittest
from pathlib import Path

from social_e2e.mocks import ROOT, SocialTestBase, find_binary

RUNTIME_DLLS = ("libgcc_s_seh-1.dll", "libwinpthread-1.dll", "libstdc++-6.dll",
                "libgomp-1.dll", "libdl.dll")
BUNDLED = ("libssl-3-x64.dll", "libcrypto-3-x64.dll", "cacert.pem")


@unittest.skipUnless(sys.platform == "win32", "Windows packaging check")
class StrippedPathTests(SocialTestBase):
    def setUp(self):
        super().setUp()
        exe = Path(find_binary())
        if exe.suffix.lower() != ".exe":
            self.skipTest("no honeyclip.exe")
        src = exe.parent
        missing = [n for n in BUNDLED + RUNTIME_DLLS if not (src / n).exists()]
        pcre = next(iter(sorted((Path.home() / ".choosenim" / "toolchains")
                                .glob("nim-*/bin/pcre64.dll"))), None)
        if missing or pcre is None:
            self.skipTest("run nimble make first (missing: %s)"
                          % ", ".join(missing or ["pcre64.dll"]))
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        for n in (exe.name,) + BUNDLED + RUNTIME_DLLS:
            shutil.copy(src / n, self.bin / n)
        shutil.copy(pcre, self.bin / "pcre64.dll")
        e = dict(self.env)
        windir = os.environ.get("SystemRoot", r"C:\Windows")
        e["PATH"] = windir
        e["SystemRoot"] = windir
        for k in ("SSL_CERT_FILE", "SSL_CERT_DIR"):
            e.pop(k, None)
        self.stripped = e

    def run_bin(self, *args):
        return subprocess.run([str(self.bin / "honeyclip.exe"), *args],
                              env=self.stripped, stdin=subprocess.DEVNULL,
                              capture_output=True, encoding="utf-8",
                              errors="replace", timeout=60)

    def test_binary_names_only_openssl3(self):
        data = (self.bin / "honeyclip.exe").read_bytes()
        self.assertIn(b"libssl-3-x64.dll", data)
        self.assertNotIn(b"libssl-1_1-x64", data)

    def test_local_verbs_run_with_bundled_files(self):
        for args in (("post", "list"), ("post", "accounts")):
            r = self.run_bin(*args)
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_local_verbs_need_no_tls(self):
        (self.bin / "cacert.pem").unlink()
        r = self.run_bin("post", "list")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        r = self.run_bin("post", "queue", "cancel", "abcd")
        self.assertEqual(r.returncode, 1)
        self.assertIn("no queued post", r.stdout + r.stderr)

    def test_missing_ca_bundle_gives_a_hint(self):
        (self.bin / "cacert.pem").unlink()
        clip = self.make_clip("tls.mp4", 0)
        e = self.stripped
        e["HONEYCLIP_TIKTOK_TOKEN"] = "tok-e2e-SECRET"
        e["HONEYCLIP_TIKTOK_URL"] = "https://127.0.0.1:9"
        r = self.run_bin("post", str(clip), "--to", "tiktok", "--yes")
        out = r.stdout + r.stderr
        self.assertEqual(r.returncode, 1, out)
        self.assertIn("cacert.pem", out)
        self.assertNotIn("tok-e2e-SECRET", out)


if __name__ == "__main__":
    unittest.main()
