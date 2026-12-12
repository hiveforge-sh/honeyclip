"""E2E: `honeyclip batch ... --post` against a mock YouTube server."""

import shutil
import unittest

from social_e2e.mocks import SocialTestBase, MockYoutube, CLIP, TOKEN_ENV

EDIT_FIELDS = (
    'edit = "audio"\n'
    'margin = "0.2s"\n'
    'whenSilent = "cut"\n'
    'whenNormal = "nil"\n'
    'outputFormat = "mp4"\n'
    'outputSuffix = "_out"\n'
)

POST_SECTION = (
    '\n[post]\n'
    'enabled = true\n'
    'to = ["youtube"]\n'
    'title = "${VIDEO_TITLE} part ${CLIP_INDEX}"\n'
    'tags = ["batch"]\n'
)


class BatchPostTests(SocialTestBase):
    def setUp(self):
        super().setUp()
        self.yt = MockYoutube()
        self.addCleanup(self.yt.close)
        self.env["HONEYCLIP_YOUTUBE_URL"] = self.yt.url
        self.env["HONEYCLIP_YOUTUBE_TOKEN"] = TOKEN_ENV
        self.inp = self.tmp / "in"
        self.inp.mkdir()
        shutil.copy(CLIP, self.inp / "testsrc.mp4")
        self.out = self.tmp / "out"
        self.tpl = self.tmp / "t.toml"
        self.tpl.write_text(EDIT_FIELDS + POST_SECTION, encoding="utf-8")
        self.tpl_nopost = self.tmp / "t_nopost.toml"
        self.tpl_nopost.write_text(EDIT_FIELDS, encoding="utf-8")

    def batch(self, tpl, *extra):
        return self.run_hc("batch", self.inp, "--template", tpl,
                           "-o", self.out, "-j", "1", *extra, timeout=240)

    def test_00_batch_without_post_succeeds(self):
        r = self.batch(self.tpl_nopost)
        out = self.out / "testsrc_out.mp4"
        self.assertEqual(
            r.returncode, 0,
            "the batch edit itself failed (not posting): " + r.stdout + r.stderr)
        self.assertTrue(out.exists() and out.stat().st_size > 0,
                        "batch edit produced no output: " + r.stdout + r.stderr)
        # (d) posting off: the mock is never contacted
        self.assertEqual(self.yt.requests, [])

    def test_post_dry_run(self):
        r = self.batch(self.tpl, "--post-dry-run")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("testsrc part 1", r.stdout)
        self.assertEqual(self.yt.requests, [])

    def test_post_requires_yes_when_not_a_tty(self):
        r = self.batch(self.tpl)
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("--yes", r.stdout + r.stderr)
        self.assertEqual(self.yt.requests, [])

    def test_post_with_yes_uploads_with_template_metadata(self):
        r = self.batch(self.tpl, "--yes")
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(len(self.yt.initiates()), 1)
        body = self.yt.initiate_body
        self.assertEqual(body["snippet"]["title"], "testsrc part 1")
        self.assertEqual(body["snippet"]["tags"], ["batch"])
        self.assertNotIn(TOKEN_ENV, r.stdout + r.stderr)

    def _partial_input(self):
        bad = self.inp / "bad.mp4"
        bad.write_bytes(b"not a video" * 372 + b"\0" * 4)

    def test_post_partial_failure_posts_successes(self):
        self._partial_input()
        r = self.batch(self.tpl, "--yes")
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertEqual(len(self.yt.initiates()), 1, r.stdout + r.stderr)
        self.assertIn("bad.mp4", r.stdout)

    def test_post_failure_keeps_failure_summary(self):
        # WR-09: a failed post (here: no --yes without a TTY) must not hide the
        # failed-file list, and the exit code still reports the failure.
        self._partial_input()
        r = self.batch(self.tpl)
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("[batch] Done: 1 succeeded, 1 failed of 2", r.stdout)
        self.assertIn("file(s) failed:", r.stdout)
        self.assertIn("bad.mp4", r.stdout)
        self.assertEqual(self.yt.requests, [])

    def test_bad_post_platform_refused_before_processing(self):
        # WR-09: a platform problem is a template problem, found up front.
        bad = self.tmp / "bad_post.toml"
        bad.write_text(EDIT_FIELDS + POST_SECTION.replace('["youtube"]', '["myspace"]'),
                       encoding="utf-8")
        r = self.batch(bad, "--yes")
        self.assertEqual(r.returncode, 2, r.stdout + r.stderr)
        self.assertIn("Error!", r.stdout)
        self.assertFalse((self.out / "testsrc_out.mp4").exists(), r.stdout)
        self.assertEqual(self.yt.requests, [])

    def test_resume_post_never_reposts(self):
        self._partial_input()
        r1 = self.batch(self.tpl, "--yes")
        self.assertEqual(r1.returncode, 1, r1.stdout + r1.stderr)
        self.assertEqual(len(self.yt.initiates()), 1)
        r2 = self.batch(self.tpl, "--resume", "--yes")
        self.assertEqual(r2.returncode, 1, r2.stdout + r2.stderr)
        self.assertEqual(len(self.yt.initiates()), 1, r2.stdout + r2.stderr)


if __name__ == "__main__":
    unittest.main()
