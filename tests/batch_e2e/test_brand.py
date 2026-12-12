"""E2E proof for BRAND-01..04 and Success Criterion 2: the [brand.*] headers load in a
real batch run and the output media (pixels, streams, duration) carries the brand."""

import shutil
from pathlib import Path

from .harness import (BatchTestBase, RES, make_color_clip, make_logo,
                      make_speech_clip, region_rgb, whisper_model)

import unittest


def find_font():
    """First existing system TTF (the repo ships no font): Windows Arial, Linux
    DejaVu Sans, macOS Arial. None when none is installed."""
    for c in ("C:/Windows/Fonts/arial.ttf",
              "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
              "/Library/Fonts/Arial.ttf"):
        if Path(c).exists():
            return c
    return None


class _BrandBase(BatchTestBase):
    def msg(self, r):
        return f"rc={r.returncode}\nstdout:\n{r.stdout}\nstderr:\n{r.stderr}"

    def ok(self, r):
        self.assertEqual(r.returncode, 0, self.msg(r))

    def out_files(self, d=None):
        d = Path(d) if d else self.out
        return sorted(p for p in d.rglob("*") if p.is_file()) if d.exists() else []

    def caption_diff(self, a, b, times, band):
        """Largest per-channel difference between two files over a horizontal band
        ('centre' = middle third, 'bottom' = lower third) at each time. The band is
        cut into 16 column tiles and the worst tile counts, so a small caption is not
        averaged away by the unchanged background."""
        from .harness import size
        w, h = size(a)
        y, bh = (h // 3, h // 3) if band == "centre" else (2 * h // 3, h - 2 * h // 3)
        tw = w // 16
        worst = 0.0
        for t in times:
            for i in range(16):
                ca = region_rgb(a, t, i * tw, y, tw, bh)
                cb = region_rgb(b, t, i * tw, y, tw, bh)
                worst = max(worst, max(abs(p - q) for p, q in zip(ca, cb)))
        return worst


class BrandTests(_BrandBase):
    def setUp(self):
        super().setUp()
        self.main = make_color_clip(self.inp / "main.mp4", "blue", "320x240", 25, 2.0, "mono44")
        self.tpld = self.tmp / "tpl dir"
        make_logo(self.tpld / "logo.png", "red", "64x64")
        make_color_clip(self.tpld / "intro.mp4", "green", "640x360", 30, 1.0, None)
        make_color_clip(self.tpld / "outro.mp4", "yellow", "320x240", 25, 1.0, "stereo48")
        self.outf = self.out / "main_b.mp4"

    HEAD = 'edit = "none"\noutputSuffix = "_b"\n'
    WM = ('[brand.watermark]\nenabled = true\nimagePath = "logo.png"\n'
          'position = "bottom-right"\nscale = 0.2\n')
    IO = '[brand.introOutro]\nintroPath = "intro.mp4"\noutroPath = "outro.mp4"\n'

    def tpl(self, body):
        return self.write_template(self.HEAD + body, "t.toml", self.tpld)

    def run_tpl(self, body, *extra):
        r = self.batch(self.tpl(body), *extra)
        self.ok(r)
        return r

    def assert_red(self, f, t, msg=""):
        r, g, b = region_rgb(f, t, 320 - 10 - 32, 240 - 10 - 32, 24, 24)
        self.assertTrue(r > 150 and b < 100, f"not red at t={t} {msg}: {(r, g, b)}")

    def test_brand_watermark_header(self):
        self.run_tpl(self.WM)
        self.assertEqual(self.size(self.outf), (320, 240))
        self.assert_red(self.outf, 1.0)
        r, g, b = region_rgb(self.outf, 1.0, 10, 10, 24, 24)
        self.assertGreater(b, 150, f"top-left should stay blue: {(r, g, b)}")

    def test_brand_watermark_inline(self):
        self.run_tpl('[brand]\nwatermark = { enabled = true, imagePath = "logo.png" }\n')
        self.assertEqual(self.size(self.outf), (320, 240))
        self.assert_red(self.outf, 1.0)

    def test_brand_introoutro_mismatch(self):
        self.run_tpl(self.IO)
        self.assertEqual(self.size(self.outf), (320, 240))
        self.assertLess(abs(self.duration(self.outf) - 4.0), 0.35)
        self.assertTrue(self.has_audio(self.outf))

    def test_brand_order_watermark_main_only(self):
        self.run_tpl(self.WM + self.IO)
        r, g, b = region_rgb(self.outf, 0.5, 320 - 10 - 32, 240 - 10 - 32, 24, 24)
        self.assertTrue(g > 40 and r < 100 and b < 100, f"intro should be green, unmarked: {(r, g, b)}")
        self.assert_red(self.outf, 2.0)

    def test_brand_all_files(self):
        make_color_clip(self.inp / "main2.mp4", "blue", "320x240", 25, 2.0, "mono44")
        self.run_tpl(self.WM)
        for n in ("main_b.mp4", "main2_b.mp4"):
            self.assert_red(self.out / n, 1.0, n)

    def refused(self, r, field, fname):
        self.assertEqual(r.returncode, 2, self.msg(r))
        text = r.stdout + r.stderr
        self.assertIn(field, text)
        self.assertIn("tpl dir", text)
        self.assertIn(fname, text)
        self.assertEqual(self.out_files(), [])

    def test_refuse_missing_logo(self):
        r = self.batch(self.tpl('[brand.watermark]\nenabled = true\nimagePath = "nope.png"\n'))
        self.refused(r, "brand.watermark.imagePath", "nope.png")

    def test_refuse_missing_intro(self):
        r = self.batch(self.tpl('[brand.introOutro]\nintroPath = "nointro.mp4"\n'))
        self.refused(r, "brand.introOutro.introPath", "nointro.mp4")

    def test_refuse_missing_font(self):
        r = self.batch(self.tpl('[brand.captionStyle]\nenabled = true\npreset = "tiktok"\n'
                                'fontPath = "missing.ttf"\n'))
        self.refused(r, "brand.captionStyle.fontPath", "missing.ttf")


@unittest.skipUnless(whisper_model(), "whisper model not installed")
class CaptionBrandTests(_BrandBase):
    HEAD = 'edit = "none"\n'

    def setUp(self):
        super().setUp()
        self.sp = make_speech_clip(self.inp / "sp.mp4")
        self.tpld = self.tmp / "tpl dir"
        make_logo(self.tpld / "logo.png", "red", "64x64")
        make_color_clip(self.tpld / "intro.mp4", "green", "640x360", 30, 1.0, None)
        make_color_clip(self.tpld / "outro.mp4", "yellow", "320x240", 25, 1.0, "stereo48")
        cue = self.first_caption_time(self.sp)
        if cue is None:
            self.fail("first_caption_time found no caption cue in the speech clip")
        self.times = [cue[0] + 0.15, (cue[0] + cue[1]) / 2]
        self.W, self.H = self.size(self.sp)
        self.tr = self.tmp / "tr"
        self.run_hc("transcript", self.sp, whisper_model(), "--single-speaker",
                    "--no-backup", "-o", self.tr)

    def tpl(self, body, suffix):
        return self.write_template(self.HEAD + f'outputSuffix = "{suffix}"\n' + body,
                                   f"t{suffix}.toml", self.tpld)

    def run_to(self, body, suffix, outdir):
        r = self.run_hc("batch", self.inp, "--template", self.tpl(body, suffix),
                        "-o", outdir, "-j", "1", timeout=600)
        self.ok(r)
        return r, Path(outdir) / f"sp{suffix}.mp4"

    CAP = '[brand.captionStyle]\nenabled = true\npreset = "tiktok"\n'
    WM = ('[brand.watermark]\nenabled = true\nimagePath = "logo.png"\n'
          'position = "bottom-right"\nscale = 0.2\n')
    IO = '[brand.introOutro]\nintroPath = "intro.mp4"\noutroPath = "outro.mp4"\n'

    def test_brand_captions_tiktok(self):
        _, base = self.run_to("", "_n", self.out)
        _, cap = self.run_to(self.CAP, "_c", self.tmp / "cap out")
        d = self.caption_diff(base, cap, self.times, "centre")
        self.assertGreater(d, 25, f"no caption burned in the centre band (diff {d})")

    def test_brand_captions_require_enabled(self):
        _, base = self.run_to("", "_n", self.out)
        r, run = self.run_to('[brand.captionStyle]\npreset = "tiktok"\n', "_o",
                             self.tmp / "off out")
        text = (r.stdout + r.stderr).lower()
        self.assertIn("caption", text, self.msg(r))
        self.assertTrue("enabled" in text or "off" in text, self.msg(r))
        steps = [l for l in text.splitlines() if "steps" in l]
        self.assertFalse(any("captions" in l for l in steps), steps)
        d = self.caption_diff(base, run, self.times, "centre")
        self.assertLess(d, 8, f"captions burned without enabled (diff {d})")

    def test_caption_style_bogus(self):
        r = self.run_hc("caption", "burn", "-i", self.sp, "-t", self.tr / "sp.json",
                        "-o", self.tmp / "x.mp4", "--style", "bogus")
        self.assertNotEqual(r.returncode, 0, self.msg(r))
        self.assertIn("traditional, modern, tiktok", r.stdout + r.stderr)

    def test_brand_full_combination(self):
        r, full = self.run_to(self.CAP + self.WM + self.IO, "_f", self.out)
        _, ref = self.run_to(self.WM + self.IO, "_w", self.tmp / "ref out")
        self.assertEqual(self.size(full), (self.W, self.H))
        main = self.duration(self.sp)
        self.assertLess(abs(self.duration(full) - (2.0 + main)), 0.35)
        x, y = self.W - 10 - 32, self.H - 10 - 32
        rr, g, b = region_rgb(full, 1.0 + self.times[0], x, y, 24, 24)
        self.assertTrue(rr > 150 and b < 100, f"watermark missing: {(rr, g, b)}")
        shifted = [1.0 + t for t in self.times]
        d = self.caption_diff(ref, full, shifted, "centre")
        self.assertGreater(d, 25, f"captions missing in full combination (diff {d})")
        rr, g, b = region_rgb(full, 0.5, x, y, 24, 24)
        self.assertFalse(rr > 150 and b < 100, f"intro is watermarked: {(rr, g, b)}")


@unittest.skipUnless(whisper_model() and find_font(),
                     "needs a whisper model and a system TTF font")
class FullFieldBrandTests(_BrandBase):
    def setUp(self):
        super().setUp()
        src = self.inp / "blue sp.mp4"
        src.parent.mkdir(parents=True, exist_ok=True)
        self.ffmpeg("-f", "lavfi", "-i", "color=c=blue:s=1280x720:r=25",
                    "-i", str(RES / "new-commentary.mp3"),
                    "-map", "0:v", "-map", "1:a", "-c:v", "libx264",
                    "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest", str(src))
        self.src = src
        self.tpld = self.tmp / "tpl dir"
        make_logo(self.tpld / "logo.png", "red", "64x64")
        shutil.copyfile(find_font(), self.tpld / "brand font.ttf")
        cue = self.first_caption_time(src)
        if cue is None:
            self.fail("first_caption_time found no caption cue")
        self.cue = cue
        self.times = [cue[0] + 0.15, (cue[0] + cue[1]) / 2]

    WM = ('[brand.watermark]\nenabled = true\nimagePath = "logo.png"\n'
          'position = "top-left"\noffsetX = 20\noffsetY = 16\nscale = 0.25\n'
          'opacity = 0.8\n')
    CAP = ('[brand.captionStyle]\nenabled = true\npreset = "traditional"\n'
           'fontPath = "brand font.ttf"\nfontSize = 48\ncolor = "#ffff00"\n'
           'position = "bottom"\noutline = true\nshadow = true\nbackgroundBox = true\n')

    def run_to(self, body, suffix, outdir):
        tpl = self.write_template('edit = "none"\n' + f'outputSuffix = "{suffix}"\n' + body,
                                  f"t{suffix}.toml", self.tpld)
        r = self.run_hc("batch", self.inp, "--template", tpl, "-o", outdir, "-j", "1",
                        timeout=600)
        self.ok(r)
        return Path(outdir) / f"blue sp{suffix}.mp4"

    def test_brand_all_fields_populated(self):
        # 1280x720 on purpose: the caption bottom margin is an absolute 150 px (sized
        # for 1080p), so a 240p frame would push the captions up over the watermark.
        full = self.run_to(self.WM + self.CAP, "_full", self.out)
        wm = self.run_to(self.WM, "_wm", self.tmp / "wm out")
        r, g, b = region_rgb(full, self.times[0], 24, 20, 40, 40)
        self.assertTrue(150 < r < 240 and 30 < b < 120, f"logo not at 0.8 opacity: {(r, g, b)}")
        r, g, b = region_rgb(full, self.times[0], 900, 20, 40, 40)
        self.assertGreater(b, 200, f"top-right should stay blue: {(r, g, b)}")
        d = self.caption_diff(wm, full, self.times, "bottom")
        self.assertGreater(d, 25, f"styled captions not burned at the bottom (diff {d})")
