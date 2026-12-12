"""E2E: --at queueing for TikTok, `post queue run`, cancel, tamper detection and
the run lock, on the real binary with a TikTok mock standing by."""

import json
import os
import re
import shutil
import unittest
from datetime import datetime, timedelta, timezone

from social_e2e.mocks import CLIP
from social_e2e.test_e2e_tiktok import TiktokBase


class QueueE2ETests(TiktokBase):
    def setUp(self):
        super().setUp()
        self.queue_file = self.post_path("post-queue.json")

    def clip_copy(self, name="q.mp4"):
        p = self.tmp / name
        shutil.copy(CLIP, p)
        return p

    def queue_post(self, clip, extra=()):
        when = (datetime.now() + timedelta(days=2)).strftime("%Y-%m-%d %H:%M")
        r = self.run_hc("post", clip, "--to", "tiktok", "--at", when,
                        "--yes", *extra)
        self.assertEqual(r.returncode, 0, self.text(r))
        return r, when

    def load(self):
        return json.loads(self.queue_file.read_text(encoding="utf-8"))

    def make_due(self, idx=-1, hours=3):
        q = self.load()
        past = datetime.now(timezone.utc) - timedelta(hours=hours)
        q[idx]["dueAt"] = past.strftime("%Y-%m-%dT%H:%M:%SZ")
        self.queue_file.write_text(json.dumps(q), encoding="utf-8")

    def test_a_at_queues_without_network(self):
        clip = self.clip_copy()
        r, when = self.queue_post(clip)
        self.assertIn("queued", r.stdout)
        self.assertIn(when, r.stdout)
        self.assertRegex(r.stdout, r"id [0-9a-f]{8}")
        self.assertEqual(self.tt.requests, [])
        q = self.load()
        self.assertEqual(len(q), 1)
        self.assertEqual(q[0]["state"], "queued")
        self.assertTrue(q[0]["path"].replace("\\", "/")[0] == "/"
                        or re.match(r"^[A-Za-z]:[\\/]", q[0]["path"]))
        self.assertRegex(q[0]["fileHash"], r"^[0-9a-f]{64}$")

    def test_b_queue_run_nothing_due(self):
        self.queue_post(self.clip_copy())
        r = self.run_hc("post", "queue", "run")
        self.assertEqual(r.returncode, 0, self.text(r))
        self.assertIn("no posts are due", r.stdout)
        self.assertEqual(self.tt.requests, [])

    def test_c_due_entry_posts_late(self):
        self.queue_post(self.clip_copy())
        self.make_due()
        r = self.run_hc("post", "queue", "run")
        out = self.text(r)
        self.assertEqual(r.returncode, 0, out)
        self.assertIn("late", out)
        self.assertEqual(len(self.tt.inits()), 1)
        self.assertEqual(len(self.tt.puts()), 1)
        self.assertEqual(self.load()[0]["state"], "posted")
        lst = self.run_hc("post", "list")
        self.assertEqual(lst.returncode, 0, self.text(lst))
        posted_section = lst.stdout.split("Queue")[0]
        self.assertIn("q.mp4", posted_section)
        self.assert_no_secrets(out + lst.stdout)

    def test_d_cancel(self):
        self.queue_post(self.clip_copy())
        qid = self.load()[0]["id"]
        r = self.run_hc("post", "queue", "cancel", qid)
        self.assertEqual(r.returncode, 0, self.text(r))
        self.assertEqual(self.load()[0]["state"], "cancelled")
        r2 = self.run_hc("post", "queue", "cancel", "nope")
        self.assertEqual(r2.returncode, 1, self.text(r2))
        self.assertEqual(self.tt.requests, [])

    def test_e_changed_clip_is_never_uploaded(self):
        clip = self.clip_copy()
        self.queue_post(clip)
        with open(clip, "ab") as f:
            f.write(b"\0")
        self.make_due()
        r = self.run_hc("post", "queue", "run")
        out = self.text(r)
        self.assertEqual(r.returncode, 1, out)
        e = self.load()[0]
        self.assertEqual(e["state"], "failed")
        self.assertIn("changed", e["lastError"])
        self.assertEqual(self.tt.requests, [])

    def test_f_lock_blocks_second_run(self):
        self.queue_post(self.clip_copy())
        self.make_due()
        before = self.queue_file.read_bytes()
        lock = self.post_dir / "queue-run.lock.d"
        lock.mkdir()
        import time
        # A live holder: this test process's own pid (a dead pid is broken).
        (lock / "owner").write_text(f"{int(time.time())} {os.getpid()} e2e",
                                    encoding="utf-8")
        r = self.run_hc("post", "queue", "run")
        self.assertEqual(r.returncode, 0, self.text(r))
        self.assertIn("another queue run is in progress", self.text(r))
        self.assertEqual(self.queue_file.read_bytes(), before)
        self.assertEqual(self.tt.requests, [])

    def test_g_lock_of_crashed_run_is_broken(self):
        self.queue_post(self.clip_copy())
        self.make_due()
        lock = self.post_dir / "queue-run.lock.d"
        lock.mkdir()
        import time
        (lock / "owner").write_text(f"{int(time.time())} 2147483600 dead",
                                    encoding="utf-8")
        r = self.run_hc("post", "queue", "run")
        out = self.text(r)
        self.assertEqual(r.returncode, 0, out)
        self.assertEqual(self.load()[0]["state"], "posted")
        self.assertFalse(lock.exists())

    def test_h_second_at_for_same_clip_is_not_queued_twice(self):
        clip = self.clip_copy()
        self.queue_post(clip)
        r, _ = self.queue_post(clip)
        self.assertIn("already queued", self.text(r))
        self.assertEqual(len(self.load()), 1)
        r, _ = self.queue_post(clip, extra=("--force",))
        q = self.load()
        self.assertEqual(len(q), 2)
        self.assertTrue(q[1]["force"])


if __name__ == "__main__":
    unittest.main()
