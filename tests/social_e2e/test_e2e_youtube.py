"""E2E: `honeyclip post --to youtube` against a mock YouTube resumable server."""

import json
import unittest
from datetime import datetime, timedelta, timezone

from social_e2e.mocks import (SocialTestBase, MockYoutube, CLIP, TOKEN_ENV,
                              CHUNK_ALIGN)


class YoutubeTests(SocialTestBase):
    def setUp(self):
        super().setUp()
        self.yt = MockYoutube()
        self.addCleanup(self.yt.close)
        self.env["HONEYCLIP_YOUTUBE_URL"] = self.yt.url
        self.env["HONEYCLIP_YOUTUBE_TOKEN"] = TOKEN_ENV

    def post(self, *args, clip=CLIP):
        return self.run_hc("post", clip, "--to", "youtube", *args)

    def body_of(self, r):
        return r.stdout + r.stderr

    def assert_clean(self, r):
        self.assertNotIn(TOKEN_ENV, self.body_of(r))
        self.assertNotIn("Authorization", self.body_of(r))
        self.assertNotIn("Traceback", self.body_of(r))

    def test_upload_metadata_link_and_private_default(self):
        r = self.post("--title", "E2E ${VIDEO_TITLE}", "--tags", "a,b", "--yes")
        self.assertEqual(r.returncode, 0, self.body_of(r))
        self.assertIn("https://youtu.be/vid-e2e", r.stdout)
        self.assert_clean(r)
        inits = self.yt.initiates()
        self.assertEqual(len(inits), 1)
        body = self.yt.initiate_body
        self.assertEqual(body["snippet"]["title"], "E2E testsrc")
        self.assertEqual(body["snippet"]["tags"], ["a", "b"])
        self.assertEqual(body["status"]["privacyStatus"], "private")
        self.assertNotIn("publishAt", body["status"])
        for req in self.yt.requests:
            self.assertEqual(req["headers"].get("authorization"), f"Bearer {TOKEN_ENV}")
        # the log records the post
        log = self.post_path("post-log.json").read_text(encoding="utf-8")
        self.assertIn("vid-e2e", log)
        self.assertNotIn(TOKEN_ENV, log)

    def test_retry_resumes_through_status_query(self):
        clip = self.make_clip("small.mp4", 600 * 1024)
        self.yt.fail_once_503 = True
        r = self.post("--yes", clip=clip)
        self.assertEqual(r.returncode, 0, self.body_of(r))
        self.assertIn("https://youtu.be/vid-e2e", r.stdout)
        self.assertGreaterEqual(self.yt.status_queries, 1)
        self.assert_clean(r)

    def test_chunks_are_aligned_and_308_resumes(self):
        # larger than the 8 MiB default chunk: needs a 308 between chunks
        clip = self.make_clip("big.mp4", 9 * 1024 * 1024)
        r = self.post("--yes", clip=clip)
        self.assertEqual(r.returncode, 0, self.body_of(r))
        self.assertGreaterEqual(len(self.yt.range_puts), 2, self.yt.range_puts)
        self.assertEqual(self.yt.misaligned, [])
        for start, end, total in self.yt.range_puts[:-1]:
            self.assertEqual((end - start + 1) % CHUNK_ALIGN, 0)
        self.assertEqual(self.yt.range_puts[-1][1] + 1, self.yt.range_puts[-1][2])
        self.assertIn("https://youtu.be/vid-e2e", r.stdout)

    def test_template_and_cli_precedence(self):
        tmpl = self.tmp / "t.toml"
        tmpl.write_text(
            '[post]\n'
            'title = "Tmpl ${VIDEO_TITLE}"\n'
            'tags = ["t1", "t2"]\n'
            'privacy = "private"\n'
            '\n'
            '[post.youtube]\n'
            'description = "yt desc"\n', encoding="utf-8")
        r = self.post("--template", tmpl, "--privacy", "unlisted", "--yes")
        self.assertEqual(r.returncode, 0, self.body_of(r))
        body = self.yt.initiate_body
        self.assertEqual(body["snippet"]["title"], "Tmpl testsrc")
        self.assertEqual(body["snippet"]["description"], "yt desc")
        self.assertEqual(body["snippet"]["tags"], ["t1", "t2"])
        self.assertEqual(body["status"]["privacyStatus"], "unlisted")

    def _at(self):
        t = (datetime.now() + timedelta(days=2)).replace(second=0, microsecond=0)
        text = t.strftime("%Y-%m-%d %H:%M")
        utc = t.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        return text, utc

    def _no_youtube_records(self):
        for name in ("post-queue.json", "post-log.json"):
            p = self.post_path(name)
            if p.exists():
                self.assertNotIn("youtube", p.read_text(encoding="utf-8").lower())

    def test_scheduled_without_public_is_skipped_with_zero_requests(self):
        text, _ = self._at()
        r = self.post("--at", text, "--yes")
        self.assertEqual(r.returncode, 0, self.body_of(r))
        self.assertIn("SKIPPED", r.stdout)
        self.assertIn("--privacy public", r.stdout)
        self.assertEqual(self.yt.requests, [])
        self._no_youtube_records()

    def test_scheduled_public_sends_private_with_publish_at_utc(self):
        text, utc = self._at()
        r = self.post("--at", text, "--privacy", "public", "--yes")
        self.assertEqual(r.returncode, 0, self.body_of(r))
        status = self.yt.initiate_body["status"]
        self.assertEqual(status["privacyStatus"], "private")
        self.assertEqual(status["publishAt"], utc)
        self.assertTrue(status["publishAt"].endswith("Z"))
        self.assertIn("becomes public at", r.stdout)
        self.assertIn(utc, r.stdout)
        queue = self.post_path("post-queue.json")
        if queue.exists():
            self.assertNotIn("youtube", queue.read_text(encoding="utf-8").lower())

    def test_forced_private_notice(self):
        self.yt.force_private = True
        r = self.post("--privacy", "public", "--yes")
        self.assertEqual(r.returncode, 0, self.body_of(r))
        self.assertIn("kept this video private", r.stdout)


if __name__ == "__main__":
    unittest.main()
