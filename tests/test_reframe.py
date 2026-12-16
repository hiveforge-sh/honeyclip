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

class _ArcfaceBase(_ReframeBase):
    """--arcface runs: empty model cache, dead loopback download URL."""

    CLIP = "face720_10s.mp4"
    REAL_MODEL = Path(os.environ.get("HONEYCLIP_ARCFACE_MODEL_REAL", "") or
                      Path(os.environ.get("LOCALAPPDATA", "")) / "honeyclip" /
                      "models" / "arcfaceresnet100-8.onnx")

    def setUp(self):
        super().setUp()
        self.models = Path(self.tmp) / "models"
        self.models.mkdir()
        self.env["HONEYCLIP_MODELS_DIR"] = str(self.models)
        self.env["HONEYCLIP_MODELS_URL"] = "http://127.0.0.1:9/"
        self.env.pop("HONEYCLIP_ARCFACE_MODEL", None)
        self.clip = Path(self.tmp) / self.CLIP
        src = MEDIA / self.CLIP
        if not src.exists():
            self.skipTest(f"{self.CLIP} missing; run tests/ml/make_test_media.sh")
        shutil.copy(src, self.clip)

    def run_reframe(self, *extra, gpu="cpu"):
        out = Path(self.tmp) / "out.mp4"
        r = subprocess.run(
            [self.bin, "reframe", str(self.clip), "-o", str(out), "--gpu", gpu,
             "--strategy", "largest-face", *extra],
            capture_output=True, text=True, encoding="utf-8", errors="replace",
            timeout=900, env=self.env)
        r.all = (r.stdout or "") + (r.stderr or "")
        return r

    @staticmethod
    def tracks_line(r):
        m = re.search(r"Tracks: (\d+) found, (\d+) re-identifications \(([^)]*)\)",
                      r.stdout or "")
        return m

    def model_files(self):
        return [p.name for p in self.models.iterdir()]


class ArcfaceFallbackTests(_ArcfaceBase):
    """TRACK-02 / success criterion 3: safe fallbacks, no unrequested network."""

    def test_no_flag_no_model_activity(self):
        r = self.run_reframe()
        self.assertEqual(r.returncode, 0, r.all)
        self.assertNotIn("Tracks:", r.all)
        self.assertNotIn("ArcFace", r.all)
        self.assertEqual(self.model_files(), [])

    def test_missing_path_iou_only(self):
        r = self.run_reframe("--arcface", str(Path(self.tmp) / "nope.onnx"))
        self.assertEqual(r.returncode, 0, r.all)
        lines = [l for l in r.all.splitlines() if "ArcFace model not found" in l]
        self.assertEqual(len(lines), 1, r.all)
        self.assertIn("tracking with IoU only", lines[0])
        m = self.tracks_line(r)
        self.assertIsNotNone(m, r.all)
        self.assertEqual((m.group(1), m.group(2), m.group(3)), ("1", "0", "IoU only"))
        self.assertEqual(self.model_files(), [])
        self.assertNotIn("downloading", r.all)

    def test_auto_download_fails_iou_only(self):
        r = self.run_reframe("--arcface", "auto")
        self.assertEqual(r.returncode, 0, r.all)
        a = r.all.find("about 261 MB")
        b = r.all.find("tracking with IoU only")
        self.assertGreaterEqual(a, 0, r.all)
        self.assertGreater(b, a, r.all)
        m = self.tracks_line(r)
        self.assertIsNotNone(m, r.all)
        self.assertEqual(m.group(3), "IoU only")
        self.assertEqual([n for n in self.model_files()
                          if n.endswith(".onnx") or n.endswith(".part")], [])

    def test_auto_corrupt_same_size_cache_notices(self):
        # WR-03: a cached copy with the right size but wrong bytes is not a
        # cache hit; the size notice comes (on stderr) before the re-download.
        bad = self.models / "arcfaceresnet100-8.onnx"
        with open(bad, "wb") as f:
            f.truncate(261036388)
        r = self.run_reframe("--arcface", "auto")
        self.assertEqual(r.returncode, 0, r.all)
        a = (r.stderr or "").find("about 261 MB")
        b = r.all.find("tracking with IoU only")
        self.assertGreaterEqual(a, 0, r.all)
        self.assertGreaterEqual(b, 0, r.all)
        self.assertFalse(bad.exists())
        m = self.tracks_line(r)
        self.assertIsNotNone(m, r.all)
        self.assertEqual(m.group(3), "IoU only")

    def _junk(self):
        junk = Path(self.tmp) / "junk.onnx"
        junk.write_bytes(os.urandom(1024))
        return junk

    def _check_junk(self, gpu):
        r = self.run_reframe("--arcface", str(self._junk()), gpu=gpu)
        self.assertEqual(r.returncode, 0, r.all)
        self.assertEqual(r.all.count("continuing with IoU-only tracking"), 1, r.all)
        self.assertEqual((r.stderr or "").count("continuing with IoU-only tracking"), 1)
        m = self.tracks_line(r)
        self.assertIsNotNone(m, r.all)
        self.assertEqual(m.group(3), "IoU only")
        return r

    def test_bad_model_file_iou_only(self):
        self._check_junk("cpu")

    def test_bad_model_file_gpu_auto(self):
        # an accelerator "session failed (...); embedding on CPU" notice may
        # precede the CPU failure notice when CUDA is usable; not required
        r = self._check_junk("auto")
        # IN-05: the accelerator fallback, when it happens, is ONE line: the
        # [gpu-fallback] marker line carrying the notice (no Warning copy).
        lines = [l for l in r.all.splitlines() if "embedding on CPU" in l]
        self.assertLessEqual(len(lines), 1, r.all)
        for l in lines:
            self.assertTrue(l.startswith("[gpu-fallback] "), r.all)

    def test_no_faces_ignores_arcface(self):
        r = self.run_reframe("--no-faces", "--arcface", "auto")
        self.assertEqual(r.returncode, 0, r.all)
        self.assertIn("ignored with --no-faces", r.all)
        self.assertEqual(self.model_files(), [])


class TrackReportTests(_ArcfaceBase):
    """TRACK-06 / success criterion 6: the Tracks report, also from cache."""

    def test_iou_report_and_cache(self):
        missing = str(Path(self.tmp) / "nope.onnx")
        r1 = self.run_reframe("--arcface", missing)
        r2 = self.run_reframe("--arcface", missing)
        for r in (r1, r2):
            self.assertEqual(r.returncode, 0, r.all)
        m1, m2 = self.tracks_line(r1), self.tracks_line(r2)
        self.assertIsNotNone(m1, r1.all)
        self.assertIsNotNone(m2, r2.all)
        self.assertEqual((m1.group(1), m1.group(2), m1.group(3)),
                         ("1", "0", "IoU only"))
        self.assertEqual((m2.group(1), m2.group(2), m2.group(3)),
                         ("1", "0", "IoU only, from cache"))

    def test_degraded_arcface_not_cached(self):
        # CR-01: a run whose embedder failed must not be cached under the
        # ArcFace key; the rerun (same clip copy, same model file) retries.
        junk = Path(self.tmp) / "junk.onnx"
        junk.write_bytes(os.urandom(1024))
        r1 = self.run_reframe("--arcface", str(junk))
        r2 = self.run_reframe("--arcface", str(junk))
        for r in (r1, r2):
            self.assertEqual(r.returncode, 0, r.all)
            self.assertEqual(r.all.count("continuing with IoU-only tracking"), 1, r.all)
            m = self.tracks_line(r)
            self.assertIsNotNone(m, r.all)
            self.assertEqual(m.group(3), "IoU only")
        self.assertNotIn("from cache", r2.all)

    def test_arcface_report_and_cache(self):
        if not self.REAL_MODEL.is_file():
            self.skipTest("real ArcFace model not cached on this machine")
        r1 = self.run_reframe("--arcface", str(self.REAL_MODEL))
        r2 = self.run_reframe("--arcface", str(self.REAL_MODEL))
        for r in (r1, r2):
            self.assertEqual(r.returncode, 0, r.all)
        m1, m2 = self.tracks_line(r1), self.tracks_line(r2)
        self.assertIsNotNone(m1, r1.all)
        self.assertIsNotNone(m2, r2.all)
        self.assertEqual((m1.group(1), m1.group(2), m1.group(3)),
                         ("1", "0", "ArcFace on cpu"))
        self.assertEqual((m2.group(1), m2.group(2), m2.group(3)),
                         ("1", "0", "ArcFace, from cache"))


if __name__ == "__main__":
    unittest.main()
