"""E2E proof (Success Criterion 1): every batch template field produces a run the
editor accepts, plus validation refusal and --check behaviour (D-10..D-14, D-22)."""

import shutil
from pathlib import Path

from .harness import (BatchTestBase, RES, copy_testsrc, ffprobe_json,
                      seed_engage)


class _Base(BatchTestBase):
    def msg(self, r):
        return f"rc={r.returncode}\nstdout:\n{r.stdout}\nstderr:\n{r.stderr}"

    def ok(self, r):
        self.assertEqual(r.returncode, 0, self.msg(r))

    def exists(self, path, probe=False):
        p = Path(path)
        self.assertTrue(p.exists(), f"missing {p}\n{sorted(self.tmp.rglob('*'))}")
        self.assertGreater(p.stat().st_size, 0, f"empty {p}")
        if probe:
            ffprobe_json(p)

    def tpl(self, body):
        return self.write_template(body)

    def all_out(self):
        return [p for p in self.out.rglob("*") if p.is_file()] if self.out.exists() else []


class EditFieldTests(_Base):
    def setUp(self):
        super().setUp()
        copy_testsrc("testsrc.mp4", self.inp)

    def run_ok(self, body):
        r = self.batch(self.tpl(body))
        self.ok(r)
        return r

    def test_field_edit_audio(self):
        self.run_ok('edit = "audio"\noutputSuffix = "_e"\n')
        self.exists(self.out / "testsrc_e.mp4", probe=True)

    def test_field_edit_none(self):
        self.run_ok('edit = "none"\noutputSuffix = "_e"\n')
        self.exists(self.out / "testsrc_e.mp4", probe=True)

    def test_field_margin(self):
        self.run_ok('margin = "0.2s"\noutputSuffix = "_e"\n')
        self.exists(self.out / "testsrc_e.mp4", probe=True)

    def test_field_margin_pair(self):
        self.run_ok('margin = "0.2s,0.5s"\noutputSuffix = "_e"\n')
        self.exists(self.out / "testsrc_e.mp4", probe=True)

    def test_field_actions_new(self):
        self.run_ok('whenSilent = "cut"\nwhenNormal = "nil"\noutputSuffix = "_e"\n')
        self.exists(self.out / "testsrc_e.mp4", probe=True)

    def test_field_actions_old_syntax(self):
        r = self.run_ok('whenSilent = "cut()"\nwhenNormal = "nil()"\noutputSuffix = "_e"\n')
        both = r.stdout + r.stderr
        self.assertIn("old syntax", both, self.msg(r))
        self.assertIn("'cut'", both, self.msg(r))
        self.exists(self.out / "testsrc_e.mp4", probe=True)

    def test_field_actions_speed_volume(self):
        self.run_ok('whenSilent = "speed:2"\nwhenNormal = "volume:0.8"\noutputSuffix = "_e"\n')
        self.exists(self.out / "testsrc_e.mp4", probe=True)

    def test_field_outputformat_mp4(self):
        r = self.run_ok('outputFormat = "mp4"\noutputSuffix = "_e"\n')
        self.assertNotIn("Unknown export format", r.stdout + r.stderr)
        self.exists(self.out / "testsrc_e.mp4", probe=True)

    def test_field_outputformat_mov(self):
        self.run_ok('outputFormat = "mov"\noutputSuffix = "_e"\n')
        self.exists(self.out / "testsrc_e.mov", probe=True)

    def test_field_outputformat_premiere(self):
        self.run_ok('outputFormat = "premiere"\noutputSuffix = "_e"\n')
        self.exists(self.out / "testsrc_e.xml")
        self.assertEqual([p for p in self.tmp.rglob("*.premiere")], [])

    def test_field_outputformat_resolve(self):
        self.run_ok('outputFormat = "resolve"\noutputSuffix = "_e"\n')
        self.exists(self.out / "testsrc_e.fcpxml")
        self.assertEqual([p for p in self.tmp.rglob("*.resolve")], [])

    def test_field_outputsuffix_and_outputdir(self):
        target = self.tmp / "tpl out"
        body = f'outputSuffix = "_sfx"\noutputDir = "{target.as_posix()}"\n'
        r = self.run_hc("batch", self.inp, "--template", self.tpl(body), "-j", "1")
        self.ok(r)
        self.exists(target / "testsrc_sfx.mp4", probe=True)

    def test_refuse_output_equals_input(self):
        src = self.inp / "testsrc.mp4"
        before = (src.stat().st_size, src.stat().st_mtime_ns)
        r = self.run_hc("batch", self.inp, "--template", self.tpl('edit = "audio"\n'),
                        "-j", "1")
        self.assertEqual(r.returncode, 2, self.msg(r))
        both = r.stdout + r.stderr
        self.assertIn("outputSuffix", both)
        self.assertIn("testsrc.mp4", both)
        self.assertEqual(before, (src.stat().st_size, src.stat().st_mtime_ns))


class EngageFieldTests(_Base):
    def setUp(self):
        super().setUp()
        self.src = copy_testsrc("testsrc.mp4", self.inp)

    def seeded(self, body):
        seed_engage(self.src)
        r = self.batch(self.tpl(body))
        self.ok(r)
        self.exists(self.out / "testsrc_e.mp4", probe=True)
        return r

    def test_field_engage_int(self):
        self.seeded('engage = 50\nnoTranscript = true\nnoFaces = true\noutputSuffix = "_e"\n')

    def test_field_engage_string(self):
        self.seeded('engage = "50"\nnoTranscript = true\nnoFaces = true\noutputSuffix = "_e"\n')

    def test_field_engage_preset(self):
        self.seeded('engage = "viral"\nnoTranscript = true\nnoFaces = true\noutputSuffix = "_e"\n')

    def test_engage_prestep_creates_json(self):
        self.src.unlink()
        mkv = self.inp / "testsrc.mkv"
        shutil.copyfile(RES / "testsrc.mkv", mkv)
        body = 'engage = "40"\nnoFaces = true\nnoTranscript = true\noutputSuffix = "_e"\n'
        r = self.batch(self.tpl(body))
        self.ok(r)
        self.exists(self.inp / "testsrc.mkv.engage.json")
        outs = [p for p in self.all_out() if p.stem == "testsrc_e"]
        self.assertTrue(outs, self.msg(r) + str(self.all_out()))
        self.assertGreater(outs[0].stat().st_size, 0)

    def test_nofaces_without_engage_warns(self):
        r = self.batch(self.tpl('noFaces = true\nnoTranscript = true\noutputSuffix = "_e"\n'))
        self.ok(r)
        self.assertIn("noFaces has no effect", r.stdout, self.msg(r))
        self.assertIn("noTranscript has no effect", r.stdout, self.msg(r))

    def test_engage_flag_order_editor(self):
        seed_engage(self.src)
        out = self.out / "o.mp4"
        self.out.mkdir(parents=True, exist_ok=True)
        r = self.run_hc(self.src, "--engage=50", "-o", out, "--no-open",
                        "--progress", "none", "-q")
        self.ok(r)
        self.exists(out, probe=True)


class ValidationTests(_Base):
    def setUp(self):
        super().setUp()
        copy_testsrc("testsrc.mp4", self.inp)

    def test_refuse_lists_every_problem(self):
        body = ('margin = "200ms"\nwhenSilent = "explode"\n'
                'outputFormat = "foo"\nengage = "bogus"\noutputSuffix = "_e"\n')
        r = self.batch(self.tpl(body))
        self.assertEqual(r.returncode, 2, self.msg(r))
        both = r.stdout + r.stderr
        for f in ("margin", "whenSilent", "outputFormat", "engage"):
            self.assertIn(f, both, self.msg(r))
        self.assertEqual(self.all_out(), [])

    def test_refuse_clip_sequence(self):
        r = self.batch(self.tpl('outputFormat = "clip-sequence"\noutputSuffix = "_e"\n'))
        self.assertEqual(r.returncode, 2, self.msg(r))
        self.assertIn("clip-sequence", r.stdout + r.stderr)
        self.assertEqual(self.all_out(), [])

    def test_refuse_unknown_key(self):
        r = self.batch(self.tpl('bogusKey = 1\noutputSuffix = "_e"\n'))
        self.assertEqual(r.returncode, 2, self.msg(r))
        self.assertIn("bogusKey", r.stdout + r.stderr)

    def test_check_valid(self):
        copy_testsrc("second.mp4", self.inp)
        r = self.batch(self.tpl('edit = "audio"\noutputSuffix = "_e"\n'), "--check")
        self.ok(r)
        self.assertIn("Plan for 2 file(s)", r.stdout, self.msg(r))
        self.assertIn("testsrc_e.mp4", r.stdout)
        self.assertIn("second_e.mp4", r.stdout)
        self.assertIn("Steps:", r.stdout)
        self.assertIn("Template OK", r.stdout)
        self.assertEqual(self.all_out(), [])

    def test_check_invalid(self):
        r = self.batch(self.tpl('margin = "200ms"\noutputSuffix = "_e"\n'), "--check")
        self.assertEqual(r.returncode, 2, self.msg(r))
        self.assertIn("margin", r.stdout + r.stderr)

    def test_usage_missing_value(self):
        r = self.run_hc("batch", self.inp, "-t")
        self.assertEqual(r.returncode, 2, self.msg(r))
