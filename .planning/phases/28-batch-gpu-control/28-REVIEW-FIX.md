---
phase: 28-batch-gpu-control
fixed_at: 2026-12-15T17:45:00-07:00
review_path: .planning/phases/28-batch-gpu-control/28-REVIEW.md
iteration: 1
findings_in_scope: 8
fixed: 8
skipped: 0
status: all_fixed
---

# Phase 28: Code Review Fix Report

**Fixed at:** 2026-12-15
**Source review:** .planning/phases/28-batch-gpu-control/28-REVIEW.md
**Iteration:** 1

**Summary:**
- Findings in scope: 8 (WR-01..WR-07, IN-02)
- Fixed: 8
- Skipped: 0
- Also fixed, out of scope but a one-line change: IN-01
- Not fixed: IN-03 (needs an env flag plumbed from the batch parent; not a one-liner)

Work was done directly on `master` in the main checkout, as the caller instructed (`build/` holds prebuilt libraries that are not in git), so no worktree was used.

## Fixed Issues

### WR-01: Auto mode on a machine with no usable CUDA is reported as a "recovery" for every file

**Files modified:** `src/ml/backend.nim`, `src/ml/detector.nim`, `src/cmds/engagement.nim`, `README.md`, `tests/ml/t_backend.nim`, `tests/ml/t_detector.nim`, `tests/batch_e2e/test_gpu.py`
**Commit:** 4ee6dcab
**Applied fix:** `BackendDecision.recovered` is a new flag. It is set only when CUDA/CoreML was actually tried in this process and failed, either at session creation (auto) or mid-run (`recoverFromFailure` from an accelerated session), and detection continued on CPU. engage prints `[gpu-fallback]` only when `recovered` is set. `fellBack` is unchanged. In the E2E suite, `test_auto_fallback_counted` was replaced by `test_auto_without_cuda_not_counted`: a no-ORT auto batch now shows no `[gpu-fallback]`, no "recovered in-process" and no "fell back to CPU". There is also a new standalone no-marker test. The README sentence now describes the corrected semantics.
**Status:** fixed: requires human verification (logic change in what counts as a recovery)

### WR-02: Native-crash detection only works on Windows, and it catches Ctrl-C

**Files modified:** `src/batch/gpugate.nim`, `src/batch/runner.nim`, `src/main.nim`, `tests/batch/t_gpugate.nim`
**Commit:** 6bd4e113
**Applied fix:** `isNativeCrash(code, windows)` classifies crashes per platform:
- **Windows:** any NTSTATUS error value (top two bits set) except `STATUS_CONTROL_C_EXIT` (0xC000013A). `DBG_CONTROL_C` (0x40010005) is informational, so it is excluded too.
- **POSIX:** death by SIGILL, SIGABRT, SIGBUS, SIGFPE or SIGSEGV, given as 128+signal or as -signal.

The Ctrl-C hook in `main.nim` calls `requestCancel()`, and the runner never starts a CPU retry once `cancelRequested()` is true. D-05 is unchanged: a GPU file gets one CPU retry on the marker or on a native crash. A classification table test covers both platforms.
**Status:** fixed: requires human verification (classification logic)

### WR-03: `cudaUnavailable` matches unrelated "is unavailable" text and closes the gate for the whole run

**Files modified:** `src/ml/backend.nim`, `src/ml/detector.nim`, `src/analyze/faces.nim`, `src/batch/gpugate.nim`, `tests/batch/t_gpugate.nim`, `tests/ml/t_detector.nim`
**Commit:** cca1bc01
**Applied fix:**
- The gate now closes only on `CudaUnavailableText` ("CUDA is unavailable") on a `[gpu-failure]` line.
- A missing face model is raised as `FaceModelUnavailable`, a subtype of `BackendUnavailable`, so existing handlers still catch it.
- `faces.nim` prints it through `fatalBackendMessage` without the `[gpu-failure]` marker. Batch therefore neither retries it on CPU nor closes the gate.
**Status:** fixed

### WR-04: Summary counters are inaccurate in three cases

**Files modified:** `src/batch/gpugate.nim`, `src/batch/runner.nim`, `src/batch/progress.nim`, `src/cmds/batch.nim`, `README.md`, `tests/batch/t_gpugate.nim`, `tests/batch/t_runner.nim`, `tests/batch/t_progress.nim`
**Commit:** d0b5c5ed
**Applied fix:**
- **Gate-closed files:** these now set `gpuClosed` and carry the notice "face detection on CPU, CUDA unavailable earlier in this run". The summary counts them as "N ran on CPU (CUDA unavailable earlier in this run)", not as "no free CUDA slot".
- **CPU retries:** `gpuRetried` is set only when the CPU retry succeeded. A retry that also failed sets `gpuRetryFailed` and is counted as "N failed on GPU and again on CPU".
- **Counting:** `tallyGpu` counts by flag, so a file whose retry succeeded but whose later edit step failed still counts as a successful CPU fallback.
- **FAIL lines:** these now show the notices.
- **Tests:** unit tests cover the tally, the formatter, the FAIL-line notice and a real closed-gate `processOneFile` run.
**Status:** fixed

### WR-05: `nvidia-smi` probes can hang the batch parent

**Files modified:** `src/batch/exec.nim`, `src/batch/gpugate.nim`, `src/ml/detector.nim`, `tests/batch/t_gpugate.nim`
**Commit:** 418cbc69
**Applied fix:** The new `runProbe` (in exec.nim) is `runCaptured` with `ProbeTimeoutMs` = 10 s. It kills the process when the deadline passes and returns a reason. Both nvidia-smi probes use it. `probeVramWhy` and `vramFromProbe` pass the reason to `cudaSlotsFrom`, so the plan line reads, for example, "nvidia-smi timed out after 10s, conservative default of 1". Tests cover:
- a real hung process (`ping -n 30`) killed at a 500 ms deadline;
- the fallback cap and its reason;
- reporting of a non-zero exit.

**Status:** fixed

### WR-06: `deviceNameProbe` regression: exit code is no longer checked

**Files modified:** `src/ml/detector.nim`, `tests/ml/t_detector.nim`
**Commit:** d599ab25
**Applied fix:** `deviceNameFrom(output, code)` accepts a name only when all of these hold:
- the exit code is 0;
- the first non-empty line is at most 100 characters;
- the line has no failure, error, N/A or "no devices" text and no control characters.

The "NVIDIA-SMI has failed..." text can therefore no longer become the device name. The VRAM probe already rejects non-zero exits through `runProbe`.
**Status:** fixed

### WR-07: Probe reads GPU 0 by nvidia-smi order, but ORT/CUDA uses its own device 0

**Files modified:** `src/batch/gpugate.nim`, `README.md`, `tests/batch/t_gpugate.nim`
**Commit:** 0a7fb599
**Applied fix:**
- **Query and default:** the probe now queries `index,memory.free,memory.total`. With several GPUs it uses the card with the least free VRAM, which is the conservative choice.
- **Choosing a card:** `CUDA_VISIBLE_DEVICES` names the card only when its first entry is a plain index *and* `CUDA_DEVICE_ORDER=PCI_BUS_ID` is set. This is stricter than "if set and parseable". The reason is that under CUDA's default FASTEST_FIRST order, the index in `CUDA_VISIBLE_DEVICES` does not have to match nvidia-smi's PCI-order index, so trusting it could pick the wrong card. Falling back to the minimum is always safe.
- **Bad output:** a malformed line on any GPU makes the probe not ok, and the conservative default applies.
- **Tests:** unit tests cover multi-line 2- and 3-column parsing, the choice of a listed index, bad lines and `selectedGpuIndex`.

**Status:** fixed

### IN-02: `--check` plan uses a different worker count than the real run on resume

**Files modified:** `src/batch/runner.nim`, `src/cmds/batch.nim`, `tests/batch/t_runner.nim`
**Commit:** 6cc871ec
**Applied fix:** `plannedPendingCount` applies the same checkpoint rules as `runBatch`: no resume, an unreadable checkpoint or a mismatched checkpoint means all files, and otherwise `pendingFiles` with the output-exists check. `--check` sizes its workers from that count.
**Status:** fixed

### IN-01 (out of scope, one-line): `appendCuda` relies on cursor semantics to keep `cstring`s alive

**Files modified:** `src/ml/onnx.nim`
**Commit:** b12c0325
**Applied fix:** The loop now indexes `pairs[i][0]` and `pairs[i][1]` instead of destructuring the loop variables. CUDA parity is still 5/5.

## Not Fixed

### IN-03: User-visible `[gpu-failure]` prefix on standalone commands

**File:** `src/analyze/faces.nim:618, 725`
**Reason:** This is out of scope (Info), and the fix is not a one-liner: it needs a `HONEYCLIP_BATCH_CHILD` env flag passed from `engageArgs` and read at both fatal sites. `test_standalone_engage_cuda_fatal` also asserts the marker today. After WR-03, a missing face model no longer carries the marker.

## Verification

Commands run after all fixes. honeyclip.exe was rebuilt at 17:37, after the last source edit.

```
tests/batch/t_gpugate.nim   RUN_NIM_TEST: rc=0 ok=57 failed=0
tests/batch/t_runner.nim    RUN_NIM_TEST: rc=0 ok=19 failed=0
tests/batch/t_progress.nim  RUN_NIM_TEST: rc=0 ok=7 failed=0
tests/batch/t_batch_cli.nim RUN_NIM_TEST: rc=0 ok=8 failed=0
tests/batch/t_templates.nim RUN_NIM_TEST: rc=0 ok=12 failed=0
tests/ml/t_backend.nim      RUN_NIM_TEST: rc=0 ok=16 failed=0
tests/ml/t_detector.nim     RUN_NIM_TEST: rc=0 ok=26 failed=0
python tests/test_batch.py  Ran 76 tests in 280.515s  OK   (all 15 test_gpu tests ok)
EXPECT_CUDA=1 bash tests/ml/cli_gpu_smoke.sh   failures: 0
HONEYCLIP_TEST_CUDA=1 bash tests/run_nim_test.sh tests/ml/t_cuda_parity.nim   parity: 5/5 inputs matched (rc=0)
```

The GPU runs used `CUDA_PATH` (v12.9), `HONEYCLIP_CUDA_DIR=C:\Users\Preston\cudnn9\nvidia\cudnn\bin` and `HONEYCLIP_ORT_DIR=$PWD/build/lib/ort`. A manual `batch --check` on this RTX 3090 Ti machine printed `CUDA slots 1 of 1 worker(s) (free VRAM 20384 MiB, ...)`, which shows the new 3-column probe query works on real nvidia-smi.

---

_Fixed: 2026-12-15_
_Fixer: Claude (gsd-code-fixer)_
_Iteration: 1_
