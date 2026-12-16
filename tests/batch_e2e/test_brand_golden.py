"""Phase 30 BRAND-06: A/B goldens of the brand steps against the old
external-ffmpeg path.

Each scenario runs twice:
- reference: the repo binary with reference_env() (HONEYCLIP_BRAND_FFMPEG and
  HONEYCLIP_FFMPEG set to a full external ffmpeg: the old brand path);
- new: the no-ffmpeg app copy (tripwire-only PATH, overrides unset).
The outputs are compared with golden.compare() against the calibrated
THRESHOLDS, and one `GOLDEN ...` line per scenario is printed to stdout so CI
logs carry the numbers.

Path independent (CLI, env contract, files beside the binary only). The new
side is red until a branch plan (30-07/30-08 for Path B) lands.
"""

import subprocess

from . import golden
from .harness import (copy_testsrc, full_ffmpeg_has_filter, make_color_clip,
                      make_logo, make_speech_clip, reference_env, requires,
                      whisper_model)
from .test_brand_noffmpeg import NoFfmpegBase, write_transcript

WM = ('[brand.watermark]\nenabled = true\nimagePath = "logo.png"\n'
      'position = "bottom-right"\nscale = 0.2\nopacity = 0.8\n')
IO = '[brand.introOutro]\nintroPath = "intro.mp4"\noutroPath = "outro.mp4"\n'
CAP = '[brand.captionStyle]\nenabled = true\npreset = "tiktok"\n'


class _GoldenBase(NoFfmpegBase):
    def setUp(self):
        super().setUp()
        self.ref_env = reference_env(self.env)
        self.tpld = self.tmp / "tpl dir"

    def run_ref(self, *args, timeout=900):
        return subprocess.run([self.binary, *map(str, args)], env=self.ref_env,
                              stdin=subprocess.DEVNULL, capture_output=True,
                              encoding="utf-8", errors="replace", timeout=timeout)

    def ab_batch(self, body, stem, suffix="_g"):
        """Run the template on both sides; return (ref file, new file)."""
        tpl = self.write_template(f'edit = "none"\noutputSuffix = "{suffix}"\n' + body,
                                  "t.toml", self.tpld)
        ref_out, new_out = self.tmp / "ref out", self.tmp / "new out"
        r = self.run_ref("batch", self.inp, "--template", tpl, "-o", ref_out, "-j", "1")
        self.assertEqual(r.returncode, 0, "reference (external ffmpeg) run failed:\n"
                         + self.msg(r))
        n = self.batch_nf(tpl, out=new_out, timeout=900)
        self.finish(n)
        return ref_out / f"{stem}{suffix}.mp4", new_out / f"{stem}{suffix}.mp4"

    def check(self, scenario, ref, new, kind):
        m = golden.compare(ref, new, kind)
        print("\n" + golden.golden_line(scenario, m), flush=True)
        self.assertEqual(m["failures"], [], golden.golden_line(scenario, m))


class GoldenBrandTests(_GoldenBase):
    def test_golden_watermark(self):
        copy_testsrc("main.mp4", self.inp)  # textured, so SSIM means something
        make_logo(self.tpld / "logo.png", "red", "64x64")
        ref, new = self.ab_batch(WM, "main")
        self.check("watermark", ref, new, "watermark")

    def test_golden_join(self):
        copy_testsrc("main.mp4", self.inp)
        make_color_clip(self.tpld / "intro.mp4", "green", "640x360", 30, 1.0, None)
        make_color_clip(self.tpld / "outro.mp4", "yellow", "320x240", 25, 1.0, "stereo48")
        ref, new = self.ab_batch(IO, "main")
        self.check("join", ref, new, "join")

    def test_golden_caption_burn(self):
        if not full_ffmpeg_has_filter("ass"):
            self.skipTest("reference ffmpeg has no 'ass' filter (built without "
                          "libass), so the old caption path cannot run")
        clip = copy_testsrc("main.mp4", self.inp)
        tr = write_transcript(self.tmp / "t.json")
        ref, new = self.tmp / "ref cap.mp4", self.tmp / "new cap.mp4"
        r = self.run_ref("caption", "burn", "-i", clip, "-t", tr, "-o", ref,
                         "--position", "center")
        self.assertEqual(r.returncode, 0, "reference (external ffmpeg) run failed:\n"
                         + self.msg(r))
        n = self.run_nf("caption", "burn", "-i", clip, "-t", tr, "-o", new,
                        "--position", "center")
        self.finish(n)
        self.check("caption-burn", ref, new, "caption")


@requires(whisper_model(), "whisper model not installed")
class GoldenCaptionBatchTests(_GoldenBase):
    def test_golden_batch_captions(self):
        make_speech_clip(self.inp / "sp.mp4")
        ref, new = self.ab_batch(CAP, "sp")
        self.check("batch-captions", ref, new, "caption")
