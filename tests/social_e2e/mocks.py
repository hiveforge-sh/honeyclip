"""Shared harness for the Phase 24 social posting end-to-end tests.

Local mock servers (Google OAuth, YouTube resumable upload) and an isolated
environment for the real honeyclip binary. Nothing here touches the real
network, real keys, the real config directory or a browser: the binary is
pointed at loopback mocks through HONEYCLIP_*_URL, and every config/data
location is redirected into a per-test temp directory.
"""

import http.server
import json
import os
import re
import shutil
import subprocess
import tempfile
import threading
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
CLIP = ROOT / "resources" / "testsrc.mp4"

CLIENT_ID = "e2e-client-id.apps.test"
CLIENT_SECRET = "e2e-CLIENT-SECRET-value"
TOKEN_ENV = "tok-e2e-SECRET"
CHUNK_ALIGN = 256 * 1024


def find_binary() -> str:
    for c in (ROOT / "honeyclip", ROOT / "honeyclip.exe",
              ROOT / "build" / "honeyclip", ROOT / "build" / "honeyclip.exe"):
        if c.exists():
            return str(c)
    raise FileNotFoundError("honeyclip binary not found; run `nimble make` first")


class Recorder:
    """Base for localhost mock servers; subclasses define handle()."""

    def __init__(self):
        self.requests = []  # dicts: method, path, headers (lower-cased), body
        self.server = self.make_server()
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def make_server(self):
        outer = self
        base = self.handle

        class Handler(http.server.BaseHTTPRequestHandler):
            def _do(self):
                n = int(self.headers.get("Content-Length") or 0)
                body = self.rfile.read(n) if n else b""
                outer.requests.append({
                    "method": self.command,
                    "path": self.path,
                    "headers": {k.lower(): v for k, v in self.headers.items()},
                    "body": body,
                })
                base(self)

            do_GET = _do
            do_POST = _do
            do_PUT = _do

            def log_message(self, *a):
                pass

        class Quiet(http.server.ThreadingHTTPServer):
            daemon_threads = True

            def handle_error(self, request, client_address):
                pass

        return Quiet(("127.0.0.1", 0), Handler)

    @staticmethod
    def reply(h, code, body=b"", ctype="application/json", headers=None):
        if isinstance(body, str):
            body = body.encode()
        h.send_response(code)
        h.send_header("Content-Type", ctype)
        h.send_header("Content-Length", str(len(body)))
        h.send_header("Connection", "close")
        for k, v in (headers or {}).items():
            h.send_header(k, v)
        h.end_headers()
        h.wfile.write(body)

    @property
    def url(self):
        return f"http://127.0.0.1:{self.port}"

    def close(self):
        self.server.shutdown()
        self.server.server_close()


def form(body: bytes) -> dict:
    from urllib.parse import parse_qs
    return {k: v[0] for k, v in parse_qs(body.decode()).items()}


class MockGoogleOAuth(Recorder):
    def __init__(self):
        self.fail_with = False
        self.issued = 0
        super().__init__()

    def handle(self, h):
        path = h.path.split("?")[0]
        n = int(h.headers.get("Content-Length") or 0)
        body = self.requests[-1]["body"] if self.requests else b""
        if h.command == "POST" and path == "/token":
            if self.fail_with:
                self.reply(h, 400, json.dumps({"error": "invalid_grant"}))
                return
            f = form(body)
            self.issued += 1
            out = {"access_token": f"AT-{self.issued}", "expires_in": 3600,
                   "token_type": "Bearer"}
            if f.get("grant_type") == "authorization_code":
                out["refresh_token"] = "RT-1"
            self.reply(h, 200, json.dumps(out))
        elif h.command == "POST" and path == "/revoke":
            self.reply(h, 200, "{}")
        else:
            self.reply(h, 404, "{}")

    def token_posts(self):
        return [r for r in self.requests
                if r["method"] == "POST" and r["path"].split("?")[0] == "/token"]

    def revokes(self):
        return [r for r in self.requests
                if r["method"] == "POST" and r["path"].split("?")[0] == "/revoke"]


class MockYoutube(Recorder):
    def __init__(self):
        self.force_private = False
        self.fail_once_503 = False
        self.received = 0
        self.total = None
        self.requested_privacy = "private"
        self.misaligned = []   # non-final chunks that were not 256 KiB aligned
        self.range_puts = []   # (start, end, total) of data chunks
        self.status_queries = 0
        self.initiate_body = None
        super().__init__()

    def handle(self, h):
        path = h.path.split("?")[0]
        req = self.requests[-1]
        if h.command == "POST" and path == "/upload/youtube/v3/videos":
            try:
                self.initiate_body = json.loads(req["body"].decode())
                self.requested_privacy = self.initiate_body.get(
                    "status", {}).get("privacyStatus", "private")
            except ValueError:
                self.initiate_body = None
            self.received = 0
            self.reply(h, 200, b"", headers={
                "Location": f"http://127.0.0.1:{self.port}/session/1"})
        elif h.command == "PUT" and path.startswith("/session/"):
            cr = req["headers"].get("content-range", "")
            m_q = re.fullmatch(r"bytes \*/(\d+)", cr)
            m_d = re.fullmatch(r"bytes (\d+)-(\d+)/(\d+)", cr)
            if m_q:
                self.status_queries += 1
                self.total = int(m_q.group(1))
                self._progress(h)
            elif m_d:
                start, end, total = (int(x) for x in m_d.groups())
                if self.fail_once_503:
                    self.fail_once_503 = False
                    self.reply(h, 503, "{}")
                    return
                length = end - start + 1
                if end + 1 < total and length % CHUNK_ALIGN != 0:
                    self.misaligned.append((start, end, total))
                self.range_puts.append((start, end, total))
                self.total = total
                if start == self.received:
                    self.received = end + 1
                self._progress(h)
            else:
                self.reply(h, 400, "{}")
        else:
            self.reply(h, 404, "{}")

    def _progress(self, h):
        if self.total is not None and self.received >= self.total:
            privacy = "private" if self.force_private else self.requested_privacy
            self.reply(h, 201, json.dumps(
                {"id": "vid-e2e", "status": {"privacyStatus": privacy}}))
        elif self.received > 0:
            self.reply(h, 308, b"", headers={"Range": f"bytes=0-{self.received - 1}"})
        else:
            self.reply(h, 308, b"")

    def initiates(self):
        return [r for r in self.requests
                if r["method"] == "POST"
                and r["path"].startswith("/upload/youtube/v3/videos")]


class SocialTestBase(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.binary = find_binary()

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="hc_social_e2e_"))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.cfg = self.tmp / "cfg"
        self.cfg.mkdir()
        self.post_dir = self.tmp / "post"
        e = os.environ.copy()
        for k in list(e):
            if k.startswith(("HONEYCLIP_YOUTUBE_", "HONEYCLIP_TIKTOK_",
                             "HONEYCLIP_INSTAGRAM_", "HONEYCLIP_ELEVENLABS")):
                e.pop(k)
        e.pop("ELEVENLABS_API_KEY", None)
        for k in ("APPDATA", "XDG_CONFIG_HOME", "HOME", "USERPROFILE",
                  "LOCALAPPDATA", "XDG_DATA_HOME"):
            e[k] = str(self.cfg)
        e["HONEYCLIP_POST_DIR"] = str(self.post_dir)
        e["HONEYCLIP_RETRY_SCALE"] = "0"
        e["HONEYCLIP_NO_BROWSER"] = "1"
        e["HONEYCLIP_YOUTUBE_CLIENT_ID"] = CLIENT_ID
        e["HONEYCLIP_YOUTUBE_CLIENT_SECRET"] = CLIENT_SECRET
        # honeyclip.exe needs pcre64.dll from the Nim toolchain on PATH (Windows)
        nimbin = Path.home() / ".choosenim" / "toolchains"
        if nimbin.exists():
            for d in nimbin.glob("nim-*/bin"):
                e["PATH"] = str(d) + os.pathsep + e.get("PATH", "")
        self.env = e

    # -- helpers -------------------------------------------------------------

    def run_hc(self, *args, input=None, timeout=60, env=None):
        """Run the binary with stdin not a TTY; returns CompletedProcess."""
        return subprocess.run([self.binary, *map(str, args)],
                              env=env or self.env,
                              input=input, stdin=None if input is not None else subprocess.DEVNULL,
                              capture_output=True, encoding="utf-8",
                              errors="replace", timeout=timeout)

    def tokens_path(self) -> Path:
        return self.cfg / "honeyclip" / "social-tokens.json"

    def post_path(self, name) -> Path:
        return self.post_dir / name

    def assert_no_secrets(self, text, extra=()):
        for s in (CLIENT_SECRET, "RT-1", "AT-1", "AT-2", TOKEN_ENV, *extra):
            self.assertNotIn(s, text, f"secret {s!r} leaked into output")

    def make_clip(self, name="big.mp4", extra_bytes=600 * 1024):
        """A readable mp4 padded with trailing zero bytes to the wanted size."""
        p = self.tmp / name
        p.write_bytes(CLIP.read_bytes() + b"\0" * extra_bytes)
        return p
