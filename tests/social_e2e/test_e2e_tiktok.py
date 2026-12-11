"""E2E: TikTok Direct Post (creator_info, init, chunk PUT, status polling) on the
real binary against a loopback mock."""

import json
import unittest

from social_e2e.mocks import (SocialTestBase, Recorder, MockYoutube, CLIP,
                              TOKEN_ENV)


class MockTiktok(Recorder):
    def __init__(self):
        self.privacy_options = ["SELF_ONLY"]  # unaudited app
        self.init_error = None                # error.code returned by init (HTTP 200)
        self.statuses = ["PROCESSING_UPLOAD", "PUBLISH_COMPLETE"]
        self.polls = 0
        self.init_body = None
        super().__init__()

    def handle(self, h):
        path = h.path.split("?")[0]
        req = self.requests[-1]
        if h.command == "POST" and path == "/v2/post/publish/creator_info/query/":
            self.reply(h, 200, json.dumps({
                "data": {"privacy_level_options": self.privacy_options,
                         "max_video_post_duration_sec": 600,
                         "comment_disabled": False, "duet_disabled": False,
                         "stitch_disabled": False},
                "error": {"code": "ok", "message": ""}}))
        elif h.command == "POST" and path == "/v2/post/publish/video/init/":
            try:
                self.init_body = json.loads(req["body"].decode())
            except ValueError:
                self.init_body = None
            if self.init_error:
                self.reply(h, 200, json.dumps(
                    {"error": {"code": self.init_error, "message": "x"}}))
                return
            self.reply(h, 200, json.dumps({
                "data": {"publish_id": "pub-e2e",
                         "upload_url": f"{self.url}/upload/1"},
                "error": {"code": "ok", "message": ""}}))
        elif h.command == "PUT" and path == "/upload/1":
            self.reply(h, 201, b"{}")
        elif h.command == "POST" and path == "/v2/post/publish/status/fetch/":
            i = min(self.polls, len(self.statuses) - 1)
            self.polls += 1
            st = self.statuses[i]
            data = {"status": st}
            if st == "PUBLISH_COMPLETE":
                data["publicaly_available_post_id"] = ["7777"]
            self.reply(h, 200, json.dumps(
                {"data": data, "error": {"code": "ok", "message": ""}}))
        else:
            self.reply(h, 404, "{}")

    def puts(self):
        return [r for r in self.requests if r["method"] == "PUT"]

    def inits(self):
        return [r for r in self.requests
                if r["path"].startswith("/v2/post/publish/video/init/")]


class TiktokBase(SocialTestBase):
    def setUp(self):
        super().setUp()
        self.tt = MockTiktok()
        self.addCleanup(self.tt.close)
        self.env["HONEYCLIP_TIKTOK_URL"] = self.tt.url
        self.env["HONEYCLIP_TIKTOK_TOKEN"] = TOKEN_ENV

    def text(self, r):
        return r.stdout + r.stderr


class TiktokE2ETests(TiktokBase):
    def test_post_runs_full_flow(self):
        r = self.run_hc("post", CLIP, "--to", "tiktok", "--title", "Hi",
                        "--tags", "fun", "--yes")
        self.assertEqual(r.returncode, 0, self.text(r))
        b = self.tt.init_body
        self.assertIn("Hi", b["post_info"]["title"])
        self.assertIn("#fun", b["post_info"]["title"])
        self.assertEqual(b["post_info"]["privacy_level"], "SELF_ONLY")
        self.assertEqual(b["source_info"]["source"], "FILE_UPLOAD")
        self.assertEqual(b["source_info"]["total_chunk_count"], 1)
        size = CLIP.stat().st_size
        self.assertEqual(b["source_info"]["chunk_size"], size)
        puts = self.tt.puts()
        self.assertEqual(len(puts), 1)
        self.assertEqual(puts[0]["headers"]["content-range"],
                         f"bytes 0-{size - 1}/{size}")
        self.assertEqual(len(puts[0]["body"]), size)
        self.assertGreaterEqual(self.tt.polls, 1)
        self.assertIn("TikTok", r.stdout)
        self.assertIn("posted", r.stdout)
        self.assert_no_secrets(self.text(r))

    def test_public_on_unaudited_app_is_forced_private(self):
        r = self.run_hc("post", CLIP, "--to", "tiktok", "--privacy", "public",
                        "--yes")
        self.assertEqual(r.returncode, 0, self.text(r))
        self.assertEqual(self.tt.init_body["post_info"]["privacy_level"],
                         "SELF_ONLY")
        out = self.text(r)
        self.assertIn("not audited", out)
        self.assertIn("SELF_ONLY", out)
        self.assert_no_secrets(out)

    def test_daily_limit_error_in_200_body(self):
        self.tt.init_error = "spam_risk_too_many_posts"
        r = self.run_hc("post", CLIP, "--to", "tiktok", "--yes")
        self.assertEqual(r.returncode, 1, self.text(r))
        self.assertIn("daily post limit", self.text(r))
        self.assertEqual(self.tt.puts(), [])
        self.assert_no_secrets(self.text(r))

    def test_one_platform_failing_does_not_stop_the_other(self):
        yt = MockYoutube()
        self.addCleanup(yt.close)
        self.env["HONEYCLIP_YOUTUBE_URL"] = yt.url
        self.env["HONEYCLIP_YOUTUBE_TOKEN"] = TOKEN_ENV
        self.tt.init_error = "spam_risk_too_many_posts"
        r = self.run_hc("post", CLIP, "--to", "youtube,tiktok", "--yes")
        out = self.text(r)
        self.assertEqual(r.returncode, 1, out)
        self.assertIn("https://youtu.be/vid-e2e", out)
        self.assertIn("daily post limit", out)
        self.assertIn("failed", out)
        self.assertEqual(len(yt.initiates()), 1)
        self.assertEqual(self.tt.puts(), [])
        self.assert_no_secrets(out)


if __name__ == "__main__":
    unittest.main()
