"""Phase 28 E2E (GPU-04/05/06): backend selection, CUDA slot cap, CPU retry.

No GPU is needed. CUDA is made unavailable by running a copy of the binary
with no ONNX Runtime beside it and HONEYCLIP_ORT_DIR pointing at an empty dir.

Status: written in 28-02 (Wave 0). GpuSelectTests, test_check_shows_slots and
test_workers_invalid go green after 28-03; the rest after 28-04.
"""

import shutil
import subprocess
import sys
import unittest
from pathlib import Path

from .harness import (BatchTestBase, ROOT, copy_testsrc, find_binary,
                      make_corrupt)

ENGAGE_TPL = 'engage = "30"\nnoTranscript = true\noutputSuffix = "_e"\n'
GPU_ENV = ("HONEYCLIP_GPU", "HONEYCLIP_GPU_WORKERS",
           "HONEYCLIP_GPU_RESERVE_MIB", "HONEYCLIP_GPU_SESSION_MIB")


class _Base(BatchTestBase):
    def setUp(self):
        super().setUp()
        for k in GPU_ENV:
            self.env.pop(k, None)
        model = ROOT / "tests/fixtures/yunet/face_detection_yunet_2026may.onnx"
        if model.exists():
            self.env["HONEYCLIP_FACE_MODEL"] = str(model)

    def msg(self, r):
        return f"rc={r.returncode}\nstdout:\n{r.stdout}\nstderr:\n{r.stderr}"

    def ok(self, r):
        self.assertEqual(r.returncode, 0, self.msg(r))

    def tpl(self, body):
        return self.write_template(body)

    def both(self, r):
        return r.stdout + r.stderr

    def nort_binary(self):
        src = Path(find_binary())
        dest_dir = self.tmp / "nort bin"
        dest_dir.mkdir(parents=True, exist_ok=True)
        for f in src.parent.iterdir():
            n = f.name.lower()
            if n.startswith(("onnxruntime", "libonnxruntime")):
                continue
            if f == src or n.endswith((".dll", ".so", ".dylib")) or ".so." in n:
                if f.is_file():
                    shutil.copyfile(f, dest_dir / f.name)
        empty = self.tmp / "no ort"
        empty.mkdir(parents=True, exist_ok=True)
        self.env["HONEYCLIP_ORT_DIR"] = str(empty)
        return dest_dir / src.name

    def run_bin(self, binary, *args, timeout=300):
        return subprocess.run([str(binary), *map(str, args)], env=self.env,
                              stdin=subprocess.DEVNULL, capture_output=True,
                              encoding="utf-8", errors="replace", timeout=timeout)

    def batch_with(self, binary, tpl, *extra, timeout=300):
        return self.run_bin(binary, "batch", self.inp, "--template", tpl,
                            "-o", self.out, "-j", "1", *extra, timeout=timeout)


class GpuSelectTests(_Base):
    def setUp(self):
        super().setUp()
        copy_testsrc("testsrc.mp4", self.inp)

    def test_flag_invalid_exits_2(self):
        r = self.batch(self.tpl(ENGAGE_TPL), "--gpu", "bogus")
        self.assertEqual(r.returncode, 2, self.msg(r))
        self.assertIn("auto, cuda, coreml or cpu", self.both(r))

    def test_env_invalid_check_rejects(self):
        self.env["HONEYCLIP_GPU"] = "gpuu"
        r = self.batch(self.tpl(ENGAGE_TPL), "--check")
        self.assertEqual(r.returncode, 2, self.msg(r))
        self.assertIn("HONEYCLIP_GPU", r.stdout)
        self.assertNotIn("Template OK", r.stdout)

    def test_template_invalid_check_rejects(self):
        r = self.batch(self.tpl(ENGAGE_TPL + 'gpu = "bogus"\n'), "--check")
        self.assertEqual(r.returncode, 2, self.msg(r))
        self.assertIn("gpu = 'bogus'", r.stdout)
        self.assertNotIn("Template OK", r.stdout)

    def test_precedence(self):
        r = self.batch(self.tpl(ENGAGE_TPL + 'gpu = "cpu"\n'), "--check")
        self.ok(r)
        self.assertIn("[batch] GPU: cpu (from template)", r.stdout)
        self.env["HONEYCLIP_GPU"] = "auto"
        r = self.batch(self.tpl(ENGAGE_TPL + 'gpu = "cpu"\n'), "--check")
        self.ok(r)
        self.assertIn("[batch] GPU: auto (from HONEYCLIP_GPU)", r.stdout)
        r = self.batch(self.tpl(ENGAGE_TPL + 'gpu = "cpu"\n'), "--check",
                       "--gpu", "cpu")
        self.ok(r)
        self.assertIn("[batch] GPU: cpu (from flag)", r.stdout)
        self.env.pop("HONEYCLIP_GPU")
        r = self.batch(self.tpl(ENGAGE_TPL), "--check")
        self.ok(r)
        self.assertIn("[batch] GPU: auto (from default)", r.stdout)

    def test_gpu_without_engage_warns(self):
        r = self.batch(self.tpl('edit = "audio"\ngpu = "cpu"\noutputSuffix = "_e"\n'),
                       "--check")
        self.ok(r)
        self.assertIn("gpu has no effect without engage", self.both(r))

    def test_standalone_ignores_env(self):
        self.env["HONEYCLIP_GPU"] = "bogus"
        r = self.run_hc("engage", self.inp / "testsrc.mp4", "--no-transcript",
                        "--no-faces", "-o", self.tmp / "x.json")
        self.ok(r)


@unittest.skipIf(sys.platform == "darwin", "auto is CoreML on macOS, not gated")
class GpuCapTests(_Base):
    def test_check_shows_slots(self):
        for i in range(3):
            copy_testsrc(f"t{i}.mp4", self.inp)
        r = self.batch(self.tpl(ENGAGE_TPL), "--check", "-j", "3",
                       "--gpu-workers", "1")
        self.ok(r)
        self.assertIn("CUDA slots 1 of 3 worker(s) (set by --gpu-workers)", r.stdout)

    def test_workers_zero_runs_cpu(self):
        for i in range(2):
            copy_testsrc(f"t{i}.mp4", self.inp)
        r = self.batch(self.tpl(ENGAGE_TPL), "-j", "2", "--gpu", "auto",
                       "--gpu-workers", "0")
        self.ok(r)
        self.assertEqual(r.stdout.count(
            "no free CUDA slot (cap 0); face detection on CPU"), 2, self.msg(r))
        self.assertIn("[face detection on CPU, no free CUDA slot]", r.stdout)
        self.assertIn("[batch] GPU: 2 ran on CPU (no free CUDA slot)", r.stdout)
        self.assertNotIn("fell back to CPU", r.stdout)
        for i in range(2):
            self.assertTrue((self.out / f"t{i}_e.mp4").exists(), self.msg(r))

    def test_workers_invalid(self):
        copy_testsrc("testsrc.mp4", self.inp)
        r = self.batch(self.tpl(ENGAGE_TPL), "--gpu-workers", "-1")
        self.assertEqual(r.returncode, 2, self.msg(r))
        self.env["HONEYCLIP_GPU_WORKERS"] = "abc"
        r = self.batch(self.tpl(ENGAGE_TPL), "--check")
        self.assertEqual(r.returncode, 2, self.msg(r))
        self.assertIn("HONEYCLIP_GPU_WORKERS", r.stdout)


@unittest.skipIf(sys.platform == "darwin", "CUDA is not available on macOS")
class GpuRetryTests(_Base):
    def test_explicit_cuda_retried_on_cpu(self):
        binary = self.nort_binary()
        copy_testsrc("testsrc.mp4", self.inp)
        r = self.batch_with(binary, self.tpl(ENGAGE_TPL), "--gpu", "cuda",
                            "--gpu-workers", "1")
        self.ok(r)
        o = r.stdout
        self.assertIn("GPU face detection failed (", o, self.msg(r))
        self.assertIn("retrying on CPU", o)
        self.assertIn("[face detection retried on CPU after a GPU failure]", o)
        self.assertIn("1 file(s) fell back to CPU (1 retried on CPU after a GPU "
                      "failure, 0 recovered in-process)", o)
        self.assertNotIn("no free CUDA slot", o)
        self.assertIn("[batch] CUDA is unavailable; the remaining files run "
                      "face detection on CPU", o)
        self.assertTrue((self.out / "testsrc_e.mp4").exists(), self.msg(r))

    def test_auto_without_cuda_not_counted(self):
        # WR-01: CUDA that was never usable (here: no ONNX Runtime) is not an
        # in-process recovery. No [gpu-fallback] marker, no "recovered" count.
        binary = self.nort_binary()
        copy_testsrc("testsrc.mp4", self.inp)
        r = self.batch_with(binary, self.tpl(ENGAGE_TPL), "--gpu", "auto",
                            "--gpu-workers", "1")
        self.ok(r)
        o = self.both(r)
        self.assertNotIn("[gpu-fallback]", o, self.msg(r))
        self.assertNotIn("recovered in-process", o, self.msg(r))
        self.assertNotIn("fell back to CPU", o, self.msg(r))
        self.assertNotIn("retrying on CPU", o)
        self.assertTrue((self.out / "testsrc_e.mp4").exists(), self.msg(r))

    def test_standalone_auto_without_cuda_no_marker(self):
        binary = self.nort_binary()
        copy_testsrc("testsrc.mp4", self.inp)
        r = self.run_bin(binary, "engage", self.inp / "testsrc.mp4",
                         "--no-transcript", "-o", self.tmp / "x.json")
        self.ok(r)
        self.assertNotIn("[gpu-fallback]", self.both(r), self.msg(r))

    def test_non_gpu_failure_not_retried(self):
        binary = self.nort_binary()
        make_corrupt(self.inp / "bad.mp4")
        r = self.batch_with(binary, self.tpl(ENGAGE_TPL), "--gpu", "cuda",
                            "--gpu-workers", "1")
        self.assertEqual(r.returncode, 1, self.msg(r))
        self.assertNotIn("retrying on CPU", r.stdout)

    def test_standalone_engage_cuda_fatal(self):
        binary = self.nort_binary()
        copy_testsrc("testsrc.mp4", self.inp)
        r = self.run_bin(binary, "engage", self.inp / "testsrc.mp4",
                         "--no-transcript", "--gpu", "cuda",
                         "-o", self.tmp / "x.json")
        self.assertNotEqual(r.returncode, 0, self.msg(r))
        self.assertIn("[gpu-failure]", self.both(r))
        self.assertIn("--gpu cuda requested but", self.both(r))


if __name__ == "__main__":
    unittest.main()
