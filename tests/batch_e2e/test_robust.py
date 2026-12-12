"""E2E proof of Success Criteria 3-5: spaces in paths (folders and exe), real
errors with exit 1, per-file progress with ETA, resume retries, parallel workers
and in-place runs that never re-ingest their own outputs (D-15..D-20)."""

import json
import re
import shutil
import subprocess
from pathlib import Path

from .harness import (BatchTestBase, ROOT, assert_no_cr, copy_testsrc,
                      duration, make_color_clip, make_corrupt, make_logo)

TPL = 'outputSuffix = "_e"\n'


class _Base(BatchTestBase):
    def msg(self, r):
        return f"rc={r.returncode}\nstdout:\n{r.stdout}\nstderr:\n{r.stderr}"

    def ok(self, r):
        self.assertEqual(r.returncode, 0, self.msg(r))

    def ok_lines(self, r):
        return [l for l in r.stdout.splitlines() if l.startswith("[batch] OK")]

    def fail_lines(self, r):
        return [l for l in r.stdout.splitlines() if l.startswith("[batch] FAIL")]


class RobustTests(_Base):
    def test_spaces_in_folders_and_template(self):
        copy_testsrc("clip one.mp4", self.inp / "sub dir")
        tpl = self.write_template(TPL, "my template.toml", self.tmp / "tpl dir")
        r = self.batch(tpl)
        self.ok(r)
        out = self.out / "sub dir" / "clip one_e.mp4"
        self.assertTrue(out.exists(), self.msg(r) + str(sorted(self.tmp.rglob("*"))))
        self.assertGreater(out.stat().st_size, 0)

    def test_exe_with_spaces(self):
        bindir = self.tmp / "bin dir"
        bindir.mkdir(parents=True)
        exe = Path(self.binary)
        shutil.copy2(exe, bindir / exe.name)
        for pat in ("*.dll", "cacert.pem"):
            for f in exe.parent.glob(pat):
                shutil.copy2(f, bindir / f.name)
        spaced = bindir / exe.name
        v = subprocess.run([str(spaced), "--version"], env=self.env,
                           stdin=subprocess.DEVNULL, capture_output=True,
                           encoding="utf-8", errors="replace", timeout=60)
        if v.returncode != 0:
            self.skipTest(f"copied exe does not start: rc={v.returncode} "
                          f"{v.stdout} {v.stderr}")
        copy_testsrc("a.mp4", self.inp)
        self.binary = str(spaced)
        r = self.batch(self.write_template(TPL))
        self.ok(r)
        self.assertTrue((self.out / "a_e.mp4").exists(), self.msg(r))

    def test_failure_reported(self):
        copy_testsrc("good.mp4", self.inp)
        make_corrupt(self.inp / "bad.mp4")
        r = self.batch(self.write_template(TPL))
        self.assertEqual(r.returncode, 1, self.msg(r))
        self.assertTrue((self.out / "good_e.mp4").exists(), self.msg(r))
        self.assertIn("1 failed", r.stdout, self.msg(r))
        summary = [l for l in r.stdout.splitlines()
                   if l.strip().startswith("bad.mp4") or "bad.mp4:" in l
                   or (l.startswith("  ") and "bad.mp4" in l)]
        self.assertTrue(summary, self.msg(r))
        err = summary[-1].split("bad.mp4", 1)[1].lstrip(": ").strip()
        self.assertTrue(err, f"empty error text: {summary}\n{self.msg(r)}")
        # WR-02: a corrupt file that exists is not reported as missing.
        self.assertNotIn("doesn't exist", r.stdout, self.msg(r))
        self.assertIn("Could not open", r.stdout, self.msg(r))

    def test_brand_step_failure_counts(self):
        copy_testsrc("a.mp4", self.inp)
        bad = make_corrupt(self.tmp / "bad logo.png")
        tpl = self.write_template(
            TPL + '[brand.watermark]\nenabled = true\n'
            f'imagePath = "{bad.as_posix()}"\n')
        r = self.batch(tpl)
        self.assertEqual(r.returncode, 1, self.msg(r))
        self.assertIn("watermark:", r.stdout, self.msg(r))
        # WR-04: no unbranded file at the output name and no temp left over.
        self.assertFalse((self.out / "a_e.mp4").exists(), self.msg(r))
        left = ([p.name for p in self.out.rglob("*") if ".brand" in p.name]
                if self.out.exists() else [])
        self.assertEqual(left, [], self.msg(r))

    def test_progress_piped(self):
        copy_testsrc("a.mp4", self.inp)
        copy_testsrc("b.mp4", self.inp)
        r = self.batch(self.write_template(TPL))
        self.ok(r)
        for s in ("1/2", "2/2", "50%", "100%", "ETA", "elapsed"):
            self.assertIn(s, r.stdout, self.msg(r))
        assert_no_cr(r.stdout)
        assert_no_cr(r.stderr)


class ResumeParallelTests(_Base):
    def test_resume_retries_failed(self):
        copy_testsrc("good.mp4", self.inp)
        bad = make_corrupt(self.inp / "bad.mp4")
        tpl = self.write_template(TPL)
        r1 = self.batch(tpl)
        self.assertEqual(r1.returncode, 1, self.msg(r1))
        good_out = self.out / "good_e.mp4"
        self.assertTrue(good_out.exists())
        mt = good_out.stat().st_mtime_ns
        bad.unlink()
        copy_testsrc("bad.mp4", self.inp)
        r2 = self.batch(tpl, "--resume")
        self.ok(r2)
        self.assertIn("Resuming", r2.stdout, self.msg(r2))
        oks = self.ok_lines(r2)
        self.assertEqual(len(oks), 1, self.msg(r2))
        self.assertIn("bad.mp4", oks[0])
        self.assertNotIn("good.mp4", "\n".join(oks))
        self.assertEqual(good_out.stat().st_mtime_ns, mt)
        self.assertTrue((self.out / "bad_e.mp4").exists(), self.msg(r2))
        cp = json.loads((self.inp / ".honeyclip-batch.json").read_text("utf-8"))
        self.assertEqual(cp["failed"], [], cp)

    def test_resume_nothing_pending(self):
        copy_testsrc("a.mp4", self.inp)
        tpl = self.write_template(TPL)
        self.ok(self.batch(tpl))
        r = self.batch(tpl, "--resume")
        self.ok(r)
        self.assertEqual(self.ok_lines(r) + self.fail_lines(r), [], self.msg(r))

    def test_parallel_matches_serial(self):
        for i, c in enumerate(("red", "green", "blue", "yellow")):
            make_color_clip(self.inp / f"c{i}.mp4", color=c, dur=2.0)
        tpl = self.write_template(TPL)
        o1, o2 = self.tmp / "out1 dir", self.tmp / "out2 dir"
        r1 = self.run_hc("batch", self.inp, "--template", tpl, "-o", o1, "-j", "1")
        self.ok(r1)
        (self.inp / ".honeyclip-batch.json").unlink(missing_ok=True)
        r2 = self.run_hc("batch", self.inp, "--template", tpl, "-o", o2, "-j", "2")
        self.ok(r2)
        n1 = sorted(p.name for p in o1.rglob("*") if p.is_file())
        n2 = sorted(p.name for p in o2.rglob("*") if p.is_file())
        self.assertEqual(n1, n2, self.msg(r2))
        self.assertEqual(len(n1), 4)
        for n in n1:
            self.assertAlmostEqual(duration(o1 / n), duration(o2 / n), delta=0.05)

    def test_missing_input_is_usage_error(self):
        # WR-10: a missing input path is one Error! line and exit 2, no traceback.
        r = self.run_hc("batch", self.tmp / "no such dir", "--template",
                        self.write_template(TPL))
        self.assertEqual(r.returncode, 2, self.msg(r))
        self.assertIn("Error! Path does not exist", r.stdout, self.msg(r))
        self.assertNotIn("unhandled exception", r.stdout + r.stderr, self.msg(r))
        self.assertNotIn("Traceback", r.stdout + r.stderr, self.msg(r))

    def test_jobs_zero_auto(self):
        copy_testsrc("a.mp4", self.inp)
        r = self.run_hc("batch", self.inp, "--template", self.write_template(TPL),
                        "-o", self.out, "-j", "0")
        self.ok(r)
        self.assertTrue((self.out / "a_e.mp4").exists(), self.msg(r))

    def test_jobs_above_pool_prints_notice(self):
        # IN-01: -j above the pool size is clamped, and says so.
        copy_testsrc("a.mp4", self.inp)
        r = self.run_hc("batch", self.inp, "--template", self.write_template(TPL),
                        "-o", self.out, "-j", "16")
        self.ok(r)
        self.assertIn("[batch] Notice: -j 16 limited to 8 workers", r.stdout, self.msg(r))

    def test_inplace_resume_ignores_outputs(self):
        copy_testsrc("a.mp4", self.inp)
        copy_testsrc("b.mp4", self.inp)
        tpl = self.write_template(TPL)

        def run(*extra):
            return self.run_hc("batch", self.inp, "--template", tpl, "-j", "1",
                               *extra)

        self.ok(run())
        self.assertTrue((self.inp / "a_e.mp4").exists())
        self.assertTrue((self.inp / "b_e.mp4").exists())
        copy_testsrc("a_e.brand2.mp4", self.inp)  # crash-left temp
        forbidden = ("a_e_e.mp4", "b_e_e.mp4", "a_e.brand2_e.mp4")
        for extra in ((), ("--resume",)):
            r = run(*extra)
            self.ok(r)
            for name in ("a_e.mp4", "b_e.mp4", "a_e.brand2.mp4"):
                for l in self.ok_lines(r) + self.fail_lines(r):
                    self.assertNotIn(name, l, self.msg(r))
            for name in forbidden:
                self.assertFalse((self.inp / name).exists(), f"{name} appeared")
        c = self.run_hc("batch", self.inp, "--template", tpl, "--check")
        self.ok(c)
        m = re.search(r"Plan for (\d+) file", c.stdout)
        self.assertTrue(m and m.group(1) == "2", self.msg(c))
