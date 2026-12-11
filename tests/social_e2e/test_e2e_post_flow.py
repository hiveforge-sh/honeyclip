"""E2E: the shared `honeyclip post` flow (dry-run, confirmation, dedupe, usage
errors, limits) on the real binary, with a mock YouTube server standing by to
prove when no request is made."""

import os
import shutil
import subprocess
import unittest
from pathlib import Path

from social_e2e.mocks import SocialTestBase, MockYoutube, CLIP, TOKEN_ENV


def find_ffmpeg():
    env = os.environ.get("HONEYCLIP_FFMPEG")
    if env and Path(env).exists():
        return env
    return shutil.which("ffmpeg")


class PostFlowTests(SocialTestBase):
    def setUp(self):
        super().setUp()
        self.yt = MockYoutube()
        self.addCleanup(self.yt.close)
        self.env["HONEYCLIP_YOUTUBE_URL"] = self.yt.url
        self.env["HONEYCLIP_YOUTUBE_TOKEN"] = TOKEN_ENV

    def text(self, r):
        return r.stdout + r.stderr

    def make_long_clip(self):
        """A 4 s 30 fps H.264/AAC clip so Instagram's duration limit passes."""
        ff = find_ffmpeg()
        if not ff:
            return None
        out = self.tmp / "long.mp4"
        r = subprocess.run(
            [ff, "-y", "-v", "error", "-f", "lavfi", "-i",
             "testsrc=duration=4:size=320x240:rate=30", "-f", "lavfi", "-i",
             "sine=f=300:d=4", "-c:v", "libx264", "-pix_fmt", "yuv420p",
             "-c:a", "aac", "-shortest", str(out)], capture_output=True)
        return out if r.returncode == 0 and out.exists() else None

    # (a)
    def test_dry_run_makes_no_requests_and_writes_nothing(self):
        r = self.run_hc("post", CLIP, "--to", "youtube,tiktok,instagram",
                        "--dry-run")
        self.assertEqual(r.returncode, 0, self.text(r))
        self.assertIn("Dry run", r.stdout)
        self.assertIn("title:    testsrc", r.stdout)
        self.assertIn("privacy:  private", r.stdout)
        self.assertIn("SKIPPED", r.stdout)
        self.assertEqual(self.yt.requests, [])
        self.assertFalse(self.post_path("post-log.json").exists())
        self.assertFalse(self.post_path("post-queue.json").exists())

    def test_dry_run_instagram_skip_names_privacy_public(self):
        long_clip = self.make_long_clip()
        if long_clip is None:
            self.skipTest("no ffmpeg available to generate a 4 s clip")
        r = self.run_hc("post", long_clip, "--to", "instagram", "--dry-run")
        self.assertEqual(r.returncode, 0, self.text(r))
        self.assertIn("SKIPPED", r.stdout)
        self.assertIn("--privacy public", r.stdout)
        self.assertEqual(self.yt.requests, [])

    # (b)
    def test_non_tty_without_yes_refuses(self):
        r = self.run_hc("post", CLIP, "--to", "youtube")
        self.assertEqual(r.returncode, 1, self.text(r))
        self.assertIn("--yes", self.text(r))
        self.assertEqual(self.yt.requests, [])
        self.assertFalse(self.post_path("post-log.json").exists())

    # (c) and (g)
    def test_repeat_post_skipped_unless_force_and_list_shows_link(self):
        first = self.run_hc("post", CLIP, "--to", "youtube", "--yes")
        self.assertEqual(first.returncode, 0, self.text(first))
        self.assertEqual(len(self.yt.initiates()), 1)

        second = self.run_hc("post", CLIP, "--to", "youtube", "--yes")
        self.assertEqual(second.returncode, 0, self.text(second))
        self.assertIn("already posted", second.stdout)
        self.assertEqual(len(self.yt.initiates()), 1)

        listed = self.run_hc("post", "list")
        self.assertEqual(listed.returncode, 0, self.text(listed))
        self.assertIn("https://youtu.be/vid-e2e", listed.stdout)

        third = self.run_hc("post", CLIP, "--to", "youtube", "--yes", "--force")
        self.assertEqual(third.returncode, 0, self.text(third))
        self.assertEqual(len(self.yt.initiates()), 2)
        self.assertNotIn(TOKEN_ENV, self.text(first) + self.text(second) +
                         self.text(third) + listed.stdout)

    # (d)
    def test_usage_errors_exit_2(self):
        cases = [
            ("missing --to", ["post", CLIP]),
            ("unknown platform", ["post", CLIP, "--to", "myspace"]),
            ("bad privacy", ["post", CLIP, "--to", "youtube", "--privacy", "friends"]),
            ("past --at", ["post", CLIP, "--to", "youtube", "--at",
                           "2001-01-01 10:00", "--yes"]),
            ("queue without verb", ["post", "queue"]),
        ]
        for label, args in cases:
            with self.subTest(label):
                r = self.run_hc(*args)
                self.assertEqual(r.returncode, 2, self.text(r))
                self.assertNotIn("Traceback", self.text(r))
        self.assertEqual(self.yt.requests, [])

    # (e)
    def test_missing_clip_is_one_error_line(self):
        r = self.run_hc("post", self.tmp / "nope.mp4", "--to", "youtube", "--yes")
        self.assertEqual(r.returncode, 1, self.text(r))
        err_lines = [l for l in self.text(r).splitlines() if "Error!" in l]
        self.assertEqual(len(err_lines), 1, self.text(r))
        for bad in ("Traceback", "SIGSEGV", "stack trace", ".nim("):
            self.assertNotIn(bad, self.text(r))
        self.assertEqual(self.yt.requests, [])

    # (f)
    def test_instagram_limit_skip_shows_reason_and_hint(self):
        r = self.run_hc("post", CLIP, "--to", "instagram", "--privacy", "public",
                        "--dry-run")
        self.assertEqual(r.returncode, 0, self.text(r))
        self.assertIn("SKIPPED", r.stdout)
        self.assertIn("duration", r.stdout)
        self.assertIn("honeyclip clips", r.stdout)
        self.assertEqual(self.yt.requests, [])


if __name__ == "__main__":
    unittest.main()
