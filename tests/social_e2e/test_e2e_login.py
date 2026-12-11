"""E2E: `honeyclip post login/accounts/logout` against a mock Google OAuth server."""

import os
import queue
import subprocess
import threading
import unittest
import urllib.error
import urllib.request
from urllib.parse import urlparse, parse_qs

from social_e2e.mocks import (SocialTestBase, MockGoogleOAuth, CLIENT_ID,
                              form)

OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def http_get(url):
    try:
        with OPENER.open(url, timeout=15) as r:
            return r.status
    except urllib.error.HTTPError as e:
        return e.code


class LoginProc:
    """Popen wrapper that collects stdout lines and waits for the authorize URL."""

    def __init__(self, test, args, stdin=subprocess.DEVNULL):
        self.lines = []
        self.q = queue.Queue()
        self.p = subprocess.Popen([test.binary, *args], env=test.env,
                                  stdin=stdin, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, text=True,
                                  encoding="utf-8", errors="replace")
        self.err = []
        threading.Thread(target=self._pump, daemon=True).start()
        threading.Thread(target=lambda: self.err.append(self.p.stderr.read()),
                         daemon=True).start()
        test.addCleanup(self.kill)

    def _pump(self):
        for line in self.p.stdout:
            line = line.rstrip("\r\n")
            self.lines.append(line)
            self.q.put(line)

    def wait_url(self, timeout=20):
        while True:
            line = self.q.get(timeout=timeout)
            if line.startswith("http"):
                return line

    def finish(self, timeout=20):
        code = self.p.wait(timeout=timeout)
        for t in threading.enumerate():
            if t is not threading.current_thread() and t.daemon:
                t.join(timeout=2)
        return code

    def output(self, skip_url=False):
        lines = [l for l in self.lines if not (skip_url and l.startswith("http"))]
        return "\n".join(lines) + "\n" + "".join(self.err)

    def kill(self):
        if self.p.poll() is None:
            self.p.kill()
            self.p.wait()


class LoginTests(SocialTestBase):
    def setUp(self):
        super().setUp()
        self.oauth = MockGoogleOAuth()
        self.addCleanup(self.oauth.close)
        self.env["HONEYCLIP_YOUTUBE_AUTH_URL"] = self.oauth.url

    def _login_loopback(self):
        lp = LoginProc(self, ["post", "login", "youtube", "--no-browser"])
        url = lp.wait_url()
        q = parse_qs(urlparse(url).query)
        redirect = q["redirect_uri"][0]
        state = q["state"][0]
        return lp, url, redirect, state

    def test_login_loopback_saves_token_and_rejects_wrong_state(self):
        lp, url, redirect, state = self._login_loopback()
        self.assertTrue(redirect.startswith("http://127.0.0.1:"))
        self.assertEqual(parse_qs(urlparse(url).query)["client_id"][0], CLIENT_ID)
        # T-24-01: a callback with the wrong state is refused and login continues
        self.assertEqual(http_get(f"{redirect}?code=bad&state=WRONG"), 400)
        self.assertIsNone(lp.p.poll())
        self.assertFalse(self.tokens_path().exists())
        self.assertEqual(self.oauth.token_posts(), [])
        # the real callback completes it
        self.assertEqual(http_get(f"{redirect}?code=C1&state={state}"), 200)
        self.assertEqual(lp.finish(), 0, lp.output())
        text = self.tokens_path().read_text(encoding="utf-8")
        self.assertIn("AT-1", text)
        self.assertIn("RT-1", text)
        out = lp.output()
        self.assertIn("Logged in", out)
        self.assert_no_secrets(out)
        self.assertNotIn("C1", lp.output(skip_url=True))
        self.assertNotIn("code_verifier", out)
        posts = self.oauth.token_posts()
        self.assertEqual(len(posts), 1)
        f = form(posts[0]["body"])
        self.assertEqual(f["grant_type"], "authorization_code")
        self.assertEqual(f["code"], "C1")
        self.assertEqual(f["client_id"], CLIENT_ID)
        self.assertIn("code_verifier", f)

    def test_login_paste_with_named_account(self):
        lp = LoginProc(self, ["post", "login", "youtube", "--no-browser",
                              "--paste", "--account", "brand"],
                       stdin=subprocess.PIPE)
        url = lp.wait_url()
        q = parse_qs(urlparse(url).query)
        pasted = f"{q['redirect_uri'][0]}?code=C2&state={q['state'][0]}"
        lp.p.stdin.write(pasted + "\n")
        lp.p.stdin.flush()
        lp.p.stdin.close()
        self.assertEqual(lp.finish(), 0, lp.output())
        text = self.tokens_path().read_text(encoding="utf-8")
        self.assertIn("brand", text)
        self.assertIn("RT-1", text)
        self.assert_no_secrets(lp.output())
        self.assertNotIn("C2", lp.output(skip_url=True))

    def test_accounts_and_logout_revokes(self):
        lp, url, redirect, state = self._login_loopback()
        self.assertEqual(http_get(f"{redirect}?code=C1&state={state}"), 200)
        self.assertEqual(lp.finish(), 0, lp.output())

        r = self.run_hc("post", "accounts")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("youtube", r.stdout)
        self.assertIn("default", r.stdout)
        self.assert_no_secrets(r.stdout + r.stderr)

        r = self.run_hc("post", "logout", "youtube")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assert_no_secrets(r.stdout + r.stderr)
        self.assertEqual(len(self.oauth.revokes()), 1)
        self.assertIn("RT-1", form(self.oauth.revokes()[0]["body"]).get("token", ""))
        if self.tokens_path().exists():
            self.assertNotIn("RT-1", self.tokens_path().read_text(encoding="utf-8"))
        r = self.run_hc("post", "accounts")
        self.assertIn("No accounts", r.stdout)

    @unittest.skipIf(os.name == "nt", "POSIX file modes only")
    def test_tokens_file_mode_0600(self):
        lp, url, redirect, state = self._login_loopback()
        self.assertEqual(http_get(f"{redirect}?code=C1&state={state}"), 200)
        self.assertEqual(lp.finish(), 0, lp.output())
        self.assertEqual(self.tokens_path().stat().st_mode & 0o777, 0o600)


if __name__ == "__main__":
    unittest.main()
