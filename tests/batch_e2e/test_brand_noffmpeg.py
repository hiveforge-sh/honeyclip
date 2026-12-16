"""Phase 30 E2E for BRAND-05 and the E2E half of BRAND-07: branded batches,
`caption burn` and `batch --check` work with no ffmpeg reachable.

Each class copies the honeyclip app folder once (binary plus the files beside
it) into a temp folder named "app dir" and runs that copy with PATH reduced to
a per-test tripwire directory (plus the Windows system dirs) and with
HONEYCLIP_FFMPEG / HONEYCLIP_BRAND_FFMPEG unset. The tripwire ffmpeg/ffprobe
write a marker file when called; every test asserts the marker is absent.

Path independent: only the CLI, the HONEYCLIP_BRAND_FFMPEG env contract and the
files beside the binary are used. Fixtures are still made with the external
ffmpeg in this test process (a test tool, never a product dependency).

Red until a branch plan (30-07/30-08 for Path B) lands.
"""

import json
import shutil
import subprocess
import tempfile
from pathlib import Path

from .harness import (copy_app, make_color_clip, make_logo, make_speech_clip,
                      make_tripwire, noffmpeg_env, region_rgb, requires,
                      whisper_model)
from .test_brand import _BrandBase


def write_transcript(path):
    """Hand-made transcript (no whisper): three words over two seconds."""
    words = [{"text": w, "start_ms": s, "end_ms": s + 600, "confidence": 0.9,
              "speaker": 0}
             for w, s in (("Hamburgefonstiv", 0), ("quick", 600), ("WAVY", 1200))]
    Path(path).write_text(json.dumps({"language": "en", "duration_ms": 2000,
                                      "words": words}), encoding="utf-8")
    return Path(path)


class NoFfmpegBase(_BrandBase):
    """App copy once per class, fresh tripwire per test."""

    @classmethod
    def setUpClass(cls):
        super().setUpClass()
        cls._app_root = Path(tempfile.mkdtemp(prefix="hc nf app "))
        try:
            cls.app_bin = copy_app(cls._app_root / "app dir")
        except Exception:
            shutil.rmtree(cls._app_root, True)
            raise

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls._app_root, True)
        super().tearDownClass()

    def setUp(self):
        super().setUp()
        self.trip_bin, self.marker = make_tripwire(self.tmp / "tripwire bin")
        self.nf_env = noffmpeg_env(self.env, self.trip_bin)
        self.addCleanup(self.assert_no_tripwire)

    def assert_no_tripwire(self):
        # Reported once per test: finish() checks right after the run, the
        # cleanup hook catches tests that end without finish().
        if self.marker.exists() and not getattr(self, "_trip_reported", False):
            self._trip_reported = True
            calls = self.marker.read_text(encoding="utf-8", errors="replace")
            self.fail(f"an external ffmpeg/ffprobe was called:\n{calls}")

    def run_nf(self, *args, timeout=600):
        return subprocess.run([str(self.app_bin), *map(str, args)], env=self.nf_env,
                              stdin=subprocess.DEVNULL, capture_output=True,
                              encoding="utf-8", errors="replace", timeout=timeout)

    def batch_nf(self, tpl, *extra, inp=None, out=None, timeout=600):
        return self.run_nf("batch", inp or self.inp, "--template", tpl,
                           "-o", out or self.out, "-j", "1", *extra, timeout=timeout)

    def finish(self, r):
        """rc 0 and no tripwire call (the latter checked here too, so the
        failure message names the tool when the run itself failed)."""
        self.assert_no_tripwire()
        self.ok(r)


class _NoFfmpegBrandFixtures(NoFfmpegBase):
    HEAD = 'edit = "none"\noutputSuffix = "_b"\n'
    WM = ('[brand.watermark]\nenabled = true\nimagePath = "logo.png"\n'
          'position = "bottom-right"\nscale = 0.2\n')
    WM80 = WM + 'opacity = 0.8\n'
    IO = '[brand.introOutro]\nintroPath = "intro.mp4"\noutroPath = "outro.mp4"\n'
    CAP = '[brand.captionStyle]\nenabled = true\npreset = "tiktok"\n'

    def setUp(self):
        super().setUp()
        self.tpld = self.tmp / "tpl dir"
        make_logo(self.tpld / "logo.png", "red", "64x64")
        make_color_clip(self.tpld / "intro.mp4", "green", "640x360", 30, 1.0, None)
        make_color_clip(self.tpld / "outro.mp4", "yellow", "320x240", 25, 1.0, "stereo48")

    def tpl(self, body, head=None):
        return self.write_template((head or self.HEAD) + body, "t.toml", self.tpld)

    def main_clip(self):
        return make_color_clip(self.inp / "main.mp4", "blue", "320x240", 25, 2.0, "mono44")



class NoFfmpegBrandTests(_NoFfmpegBrandFixtures):
    def test_noffmpeg_watermark_png(self):
        self.main_clip()
        r = self.batch_nf(self.tpl(self.WM))
        self.finish(r)
        outf = self.out / "main_b.mp4"
        self.assertEqual(self.size(outf), (320, 240))
        rr, g, b = region_rgb(outf, 1.0, 320 - 10 - 32, 240 - 10 - 32, 24, 24)
        self.assertTrue(rr > 150 and b < 100, f"PNG logo not burned: {(rr, g, b)}")
        rr, g, b = region_rgb(outf, 1.0, 10, 10, 24, 24)
        self.assertGreater(b, 150, f"top-left should stay blue: {(rr, g, b)}")

    def test_noffmpeg_introoutro(self):
        self.main_clip()
        r = self.batch_nf(self.tpl(self.IO))
        self.finish(r)
        outf = self.out / "main_b.mp4"
        self.assertEqual(self.size(outf), (320, 240))
        self.assertLess(abs(self.duration(outf) - 4.0), 0.35)
        self.assertTrue(self.has_audio(outf))

    def test_noffmpeg_caption_burn(self):
        clip = make_color_clip(self.inp / "blue.mp4", "blue", "640x360", 25, 2.0, "mono44")
        tr = write_transcript(self.tmp / "t.json")
        out = self.out / "cap.mp4"
        self.out.mkdir(parents=True, exist_ok=True)
        r = self.run_nf("caption", "burn", "-i", clip, "-t", tr, "-o", out,
                        "--position", "center")
        self.finish(r)
        # Research Pitfall 5: a run can succeed and burn nothing.
        d = self.caption_diff(clip, out, [0.3, 0.9], "centre")
        self.assertGreater(d, 8, f"no caption drawn without an external ffmpeg (diff {d})")

    def test_noffmpeg_check(self):
        # No captions: they need whisper and a model, and the windows-native
        # CI build has DISABLE_WHISPER.
        self.main_clip()
        r = self.batch_nf(self.tpl(self.WM80 + self.IO), "--check")
        self.finish(r)
        self.assertIn("Brand:", r.stdout, self.msg(r))


@requires(whisper_model(), "whisper model not installed")
class NoFfmpegCaptionTests(_NoFfmpegBrandFixtures):
    def test_noffmpeg_batch_captions_full(self):
        # BRAND-05 full combination: captions + watermark + intro/outro.
        make_speech_clip(self.inp / "sp.mp4")
        r = self.batch_nf(self.tpl(self.CAP + self.WM + self.IO), timeout=900)
        self.finish(r)
        self.assertTrue((self.out / "sp_b.mp4").exists(), self.msg(r))

    def test_noffmpeg_check_captions(self):
        self.main_clip()
        r = self.batch_nf(self.tpl(self.WM80 + self.IO + self.CAP), "--check")
        self.finish(r)
        self.assertIn("Brand:", r.stdout, self.msg(r))
