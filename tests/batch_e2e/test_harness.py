"""Self-tests proving each Phase 25 fixture builder works."""

import json
import unittest

from batch_e2e import harness as h
from batch_e2e.harness import BatchTestBase


class HarnessTests(BatchTestBase):
    def test_tmp_has_space(self):
        self.assertIn(" ", str(self.tmp))

    def test_color_clip(self):
        p = h.make_color_clip(self.inp / "c.mp4", audio="mono44")
        self.assertEqual(h.size(p), (320, 240))
        self.assertTrue(h.has_audio(p))
        self.assertAlmostEqual(h.duration(p), 2.0, delta=0.2)

    def test_color_clip_no_audio(self):
        p = h.make_color_clip(self.inp / "n.mp4", audio=None)
        self.assertFalse(h.has_audio(p))

    def test_logo_png(self):
        p = h.make_logo(self.tmp / "logo.png")
        self.assertTrue(p.exists())
        self.assertEqual(h.size(p)[0], 64)

    def test_speech_clip(self):
        p = h.make_speech_clip(self.inp / "s.mp4")
        self.assertTrue(h.has_audio(p))
        self.assertIsNotNone(h._video_stream(p))
        d = h.duration(p)
        self.assertGreater(d, 5.0)
        self.assertAlmostEqual(d, h.duration(h.RES / "new-commentary.mp3"), delta=0.3)

    @unittest.skipUnless(h.whisper_model(), "no whisper model")
    def test_first_caption_time(self):
        p = h.make_speech_clip(self.inp / "s.mp4")
        t = self.first_caption_time(p)
        self.assertIsNotNone(t)
        self.assertTrue(0 <= t[0] < t[1] <= h.duration(p) + 0.3)

    def test_region_rgb_blue(self):
        p = h.make_color_clip(self.inp / "b.mp4", color="blue")
        r, g, b = h.region_rgb(p, 0.5, 10, 10, 20, 20)
        self.assertGreater(b, 150)
        self.assertLess(r, 80)

    def test_seed_engage(self):
        p = h.copy_testsrc(dir=self.inp)
        e = h.seed_engage(p)
        self.assertTrue(e.exists())
        self.assertEqual(len(json.loads(e.read_text())["segments"]), 2)
        self.assertGreater(e.stat().st_mtime, p.stat().st_mtime)

    def test_corrupt(self):
        p = h.make_corrupt(self.inp / "bad.mp4")
        try:
            streams = h.ffprobe_json(p)["streams"]
        except RuntimeError:
            return
        self.assertEqual(streams, [])


if __name__ == "__main__":
    unittest.main()
