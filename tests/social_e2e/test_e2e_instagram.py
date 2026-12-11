"""E2E: Instagram Reels (Graph + rupload) on the real binary against one
loopback mock serving both endpoints."""

import json
import re
import unittest

from social_e2e.mocks import SocialTestBase, Recorder, CLIP, TOKEN_ENV
from social_e2e.test_e2e_post_flow import find_ffmpeg
import subprocess


class MockGraph(Recorder):
    def __init__(self):
        self.quota_used = 0
        self.quota_total = 50
        self.statuses = ["IN_PROGRESS", "FINISHED"]
        self.polls = 0
        self.container_body = None
        super().__init__()

    def handle(self, h):
        path = h.path.split("?")[0]
        req = self.requests[-1]
        m = h.command
        if m == "GET" and path == "/v23.0/me/accounts":
            self.reply(h, 200, json.dumps({"data": [
                {"id": "page1", "instagram_business_account": {"id": "ig1"}}]}))
        elif m == "GET" and path == "/v23.0/ig1/content_publishing_limit":
            self.reply(h, 200, json.dumps({"data": [
                {"quota_usage": self.quota_used,
                 "config": {"quota_total": self.quota_total}}]}))
        elif m == "POST" and path == "/v23.0/ig1/media":
            self.container_body = json.loads(req["body"].decode() or "{}")
            self.reply(h, 200, json.dumps({
                "id": "c1",
                "uri": f"{self.url}/ig-api-upload/v23.0/c1"}))
        elif m == "POST" and path == "/ig-api-upload/v23.0/c1":
            self.reply(h, 200, json.dumps({"success": True}))
        elif m == "GET" and path == "/v23.0/c1":
            i = min(self.polls, len(self.statuses) - 1)
            self.polls += 1
            self.reply(h, 200, json.dumps(
                {"id": "c1", "status_code": self.statuses[i],
                 "status": "Error: bad" if self.statuses[i] == "ERROR" else ""}))
        elif m == "POST" and path == "/v23.0/ig1/media_publish":
            self.reply(h, 200, json.dumps({"id": "m-e2e"}))
        elif m == "GET" and path == "/v23.0/m-e2e":
            self.reply(h, 200, json.dumps(
                {"permalink": "https://www.instagram.com/reel/e2e/"}))
        else:
            self.reply(h, 404, "{}")

    def uploads(self):
        return [r for r in self.requests if r["path"].startswith("/ig-api-upload/")]

    def containers(self):
        return [r for r in self.requests
                if r["method"] == "POST" and r["path"].endswith("/ig1/media")]

    def publishes(self):
        return [r for r in self.requests if r["path"].endswith("/media_publish")]


class InstagramE2ETests(SocialTestBase):
    def setUp(self):
        super().setUp()
        self.ig = MockGraph()
        self.addCleanup(self.ig.close)
        self.env["HONEYCLIP_INSTAGRAM_URL"] = self.ig.url
        self.env["HONEYCLIP_INSTAGRAM_UPLOAD_URL"] = self.ig.url
        self.env["HONEYCLIP_INSTAGRAM_TOKEN"] = TOKEN_ENV

    def text(self, r):
        return r.stdout + r.stderr

    def long_clip(self):
        ff = find_ffmpeg()
        if not ff:
            self.skipTest("no ffmpeg available to generate a 4 s vertical clip")
        out = self.tmp / "reel.mp4"
        r = subprocess.run(
            [ff, "-y", "-v", "error", "-f", "lavfi", "-i",
             "testsrc=size=720x1280:rate=30", "-f", "lavfi", "-i",
             "sine=frequency=440", "-t", "4", "-c:v", "libx264", "-pix_fmt",
             "yuv420p", "-c:a", "aac", "-movflags", "+faststart", str(out)],
            capture_output=True)
        if r.returncode != 0 or not out.exists():
            self.skipTest("ffmpeg could not generate the test clip")
        return out

    def test_default_privacy_skips_instagram(self):
        clip = self.long_clip()
        r = self.run_hc("post", clip, "--to", "instagram", "--yes")
        self.assertEqual(r.returncode, 0, self.text(r))
        self.assertIn("--privacy public", self.text(r))
        self.assertEqual(self.ig.requests, [])

    def test_publishes_reel(self):
        clip = self.long_clip()
        r = self.run_hc("post", clip, "--to", "instagram", "--privacy",
                        "public", "--title", "Reel", "--tags", "x", "--yes")
        out = self.text(r)
        self.assertEqual(r.returncode, 0, out)
        b = self.ig.container_body
        self.assertEqual(b["media_type"], "REELS")
        self.assertEqual(b["upload_type"], "resumable")
        self.assertIn("#x", b["caption"])
        ups = self.ig.uploads()
        self.assertEqual(len(ups), 1)
        size = clip.stat().st_size
        h = ups[0]["headers"]
        self.assertEqual(h["authorization"], "OAuth " + TOKEN_ENV)
        self.assertEqual(h["offset"], "0")
        self.assertEqual(h["file_size"], str(size))
        self.assertEqual(len(ups[0]["body"]), size)
        self.assertEqual(len(self.ig.publishes()), 1)
        self.assertIn("https://www.instagram.com/reel/e2e/", out)
        self.assertIn("always public", out)
        for q in self.ig.requests:
            self.assertNotIn("access_token=", q["path"])
        self.assert_no_secrets(out)

    def test_quota_reached_creates_no_container(self):
        clip = self.long_clip()
        self.ig.quota_used = 50
        r = self.run_hc("post", clip, "--to", "instagram", "--privacy",
                        "public", "--yes")
        self.assertEqual(r.returncode, 1, self.text(r))
        self.assertEqual(self.ig.containers(), [])
        self.assert_no_secrets(self.text(r))

    def test_processing_error_fails_with_status(self):
        clip = self.long_clip()
        self.ig.statuses = ["ERROR"]
        r = self.run_hc("post", clip, "--to", "instagram", "--privacy",
                        "public", "--yes")
        self.assertEqual(r.returncode, 1, self.text(r))
        self.assertIn("failed to process", self.text(r))
        self.assertIn("Error: bad", self.text(r))
        self.assertEqual(self.ig.publishes(), [])
        self.assert_no_secrets(self.text(r))


if __name__ == "__main__":
    unittest.main()
