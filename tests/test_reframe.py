#!/usr/bin/env python3
"""Phase 29 end-to-end tests for `honeyclip reframe` (TRACK-05 scale fix).

Run: python tests/test_reframe.py

Requires honeyclip(.exe) built, and the clips from tests/ml/make_test_media.sh
in build/test-media. A test skips cleanly when its clip is missing.
"""

import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MEDIA = ROOT / "build" / "test-media"
MODEL = ROOT / "tests" / "fixtures" / "yunet" / "face_detection_yunet_2026may.onnx"

# Astronaut face centre as a fraction of the square tile (tile size = clip
# height). Measured once with build/faces_harness.exe on face720_10s.mp4
# (--gpu cpu): median box centre (397.25, 109.5) in the 480-high detection
# frame; the 720 tile starts at x=280 and the detection factor is 1.5, so
# fx = (397.25*1.5 - 280)/720 = 0.439, fy = 109.5*1.5/720 = 0.228.
ASTRO_FX = 0.439
ASTRO_FY = 0.228


def find_binary():
    """Locate the honeyclip binary (also probes the main repo for worktrees)."""
    names = ["honeyclip", "honeyclip.exe"]
    roots = [ROOT]
    try:
        r = subprocess.run(["git", "rev-parse", "--git-common-dir"],
                           capture_output=True, text=True, cwd=str(ROOT))
        if r.returncode == 0:
            main_root = Path(r.stdout.strip()).parent
            if main_root != ROOT:
                roots.append(main_root)
    except Exception:
        pass
    for root in roots:
        for sub in (root, root / "build"):
            for n in names:
                if (sub / n).exists():
                    return str(sub / n)
    return None


def round_even(v):
    return (int(v) // 2) * 2  # matches reframe.nim roundEven (floor to even)


class _ReframeBase(unittest.TestCase):
    def setUp(self):
        self.bin = find_binary()
        if not self.bin:
            self.skipTest("honeyclip binary not found")
        self.tmp = tempfile.mkdtemp(prefix="reframe_test_")
        self.env = os.environ.copy()
        self.env["HONEYCLIP_FACE_MODEL"] = str(MODEL)
        self.env.pop("HONEYCLIP_GPU", None)

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def reframe(self, clip, *extra):
        src = MEDIA / clip
        if not src.exists():
            self.skipTest(f"{clip} missing; run tests/ml/make_test_media.sh")
        copy = Path(self.tmp) / clip
        shutil.copy(src, copy)
        out = Path(self.tmp) / "out.mp4"
        self.out = out
        return subprocess.run(
            [self.bin, "reframe", str(copy), "-o", str(out), "--gpu", "cpu",
             "--strategy", "largest-face", *extra],
            capture_output=True, text=True, encoding="utf-8", errors="replace",
            timeout=600, env=self.env)

    @staticmethod
    def parse_filter(stdout):
        m = re.search(r"crop=w=(\d+):h=(\d+):x=(\d+):y=(\d+)", stdout)
        if not m:
            return None
        return tuple(int(g) for g in m.groups())

    def probe(self, path):
        r = subprocess.run(
            ["ffprobe", "-v", "error", "-select_streams", "v:0",
             "-show_entries", "stream=width,height", "-of", "csv=p=0", str(path)],
            capture_output=True, text=True)
        w, h = r.stdout.strip().split(",")[:2]
        return int(w), int(h)


class ReframeScaleTests(_ReframeBase):
    """The crop window must contain the speaker at every source resolution.

    On the unfixed code test_1080p_right and test_4k_right fail: the 480p
    detection coordinate was used as a source pixel, so the crop centred
    near x=589 instead of near the face.
    """

    def check_clip(self, clip, src_w, src_h, tile_x0, tile_size):
        r = self.reframe(clip)
        self.assertEqual(r.returncode, 0, (r.stdout or "") + (r.stderr or ""))
        f = self.parse_filter((r.stdout or "") + (r.stderr or ""))
        self.assertIsNotNone(f, "no crop filter in output:\n" + (r.stdout or ""))
        w, h, x, y = f
        fx = tile_x0 + ASTRO_FX * tile_size
        exp_h = round_even(src_h)
        exp_w = round_even(int(exp_h * 9 / 16))
        self.assertEqual((w, h), (exp_w, exp_h))
        self.assertTrue(x <= fx < x + w,
                        f"crop x={x} w={w} does not contain face centre {fx:.0f}")
        clamped = x == 0 or x == src_w - w
        if not clamped:
            self.assertLessEqual(abs(x + w / 2 - fx), w / 4)
        self.assertTrue(self.out.exists())
        self.assertEqual(self.probe(self.out), (w, h))
        return x

    def test_720p_centered(self):
        self.check_clip("face720_10s.mp4", 1280, 720, 280, 720)

    def test_1080p_right(self):
        self.check_clip("face1080r_10s.mp4", 1920, 1080, 840, 1080)

    def test_4k_right(self):
        self.check_clip("face4kr_10s.mp4", 3840, 2160, 1680, 2160)


if __name__ == "__main__":
    unittest.main()
