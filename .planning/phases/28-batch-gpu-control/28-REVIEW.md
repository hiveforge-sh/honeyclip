---
phase: 28-batch-gpu-control
reviewed: 2026-12-15T00:00:00Z
depth: standard
files_reviewed: 16
files_reviewed_list:
  - src/analyze/faces.nim
  - src/batch/gpugate.nim
  - src/batch/progress.nim
  - src/batch/runner.nim
  - src/batch/templates.nim
  - src/cmds/batch.nim
  - src/cmds/engagement.nim
  - src/ml/backend.nim
  - src/ml/detector.nim
  - src/ml/onnx.nim
  - tests/batch/t_gpugate.nim
  - tests/batch/t_runner.nim
  - tests/batch_e2e/test_gpu.py
  - tests/run_nim_test.sh
  - tests/ml/vram_probe.nim
  - tests/ml/vram_before_after.sh
findings:
  critical: 0
  warning: 7
  info: 3
  total: 10
status: issues_found
---

# Phase 28: Code Review Report

**Reviewed:** 2026-12-15
**Depth:** standard (read-only; nothing compiled or run)
**Files Reviewed:** 16
**Status:** issues_found

## Summary

The slot gate itself is sound. `tryAcquire` is a correct CAS loop, `release` sits in a `finally`, and the retry runs outside the held slot. Production CUDA options are unchanged: `ProductionCudaMem` is the empty option set, so `appendCuda` still sends the same three keys in the same order. Precedence and validation of `--gpu`, `HONEYCLIP_GPU`, template `gpu` and the worker, reserve and session overrides follow D-01 to D-04. `parseInt` raises `ValueError` on overflow, `sessionMiB >= 1` prevents division by zero, and negative values are rejected.

The defects are in GPU-failure classification, the in-process fallback counter on CPU-only machines, and the nvidia-smi probes.

## Warnings

### WR-01: Auto mode on a machine with no usable CUDA is reported as a "recovery" for every file

**File:** `src/cmds/engagement.nim:316-322`, `src/ml/backend.nim:124`, `src/batch/gpugate.nim:253-257`
**Defect:** `resolveBackend(gcAuto)` returns `fellBack: true` whenever `platformAccelerator()` is CUDA but the probe fails. That covers no NVIDIA GPU, no ORT, and a missing model. Engage then prints `[gpu-fallback]` for every file, even under `-q`. The marker is not limited to the mid-run "recovery" that D-06 describes. `test_auto_fallback_counted` confirms it: with no ORT it asserts "1 recovered in-process".
**Failure scenario:** On a CPU-only Windows or Linux box, a default batch of 500 files ends with `[batch] GPU: 500 file(s) fell back to CPU (0 retried..., 500 recovered in-process)`. The signal is useless and looks like an error. A standalone `honeyclip engage` (without `-q`) now also prints `[gpu-fallback]` on every run, which D-02 did not intend.
**Fix:** Emit the marker only for a real recovery. Either gate it on `recoverFromFailure` having run, or add a `recovered` flag to `BackendDecision` that is set only in `recoverFromFailure` and in the session-creation fallback paths. Keep "CUDA was never usable" as a single plan-time note.

### WR-02: Native-crash detection only works on Windows, and it catches Ctrl-C

**File:** `src/batch/gpugate.nim:219-221`
**Defect:** `code < 0 or code > 255` is the "native crash" test. Two problems follow.
- False negative on POSIX. Nim's `waitForExit` reports a signal-killed child as 128+signal, so SIGSEGV is 139 and SIGABRT is 134. Both fall inside 0..255 and are never retried.
- False positive on Windows. `STATUS_CONTROL_C_EXIT` (0xC000013A) is also above 255. Any non-GPU crash is retried too, for example an FFmpeg access violation in the decode path.

**Failure scenario:**
1. On Linux, a CUDA driver segfault in an explicit `--gpu cuda` file fails the file with no retry. This contradicts D-05.
2. On Windows, the user presses Ctrl-C mid-batch. Each worker's engage child exits 0xC000013A, `isGpuFailure` returns true, and each worker starts another engage child on CPU while the parent is being torn down.

**Fix:** Treat as native crash only these codes: the POSIX 128+{SIGILL 4, SIGABRT 6, SIGBUS 7, SIGFPE 8, SIGSEGV 11}, and Windows NTSTATUS values other than 0xC000013A, `STATUS_CONTROL_C_EXIT` and `DBG_CONTROL_C` (0x40010005). Also skip the retry when the parent is shutting down.

### WR-03: `cudaUnavailable` matches unrelated "is unavailable" text and closes the gate for the whole run

**File:** `src/batch/gpugate.nim:223-225`, `src/ml/detector.nim:149-150`
**Defect:** The test is `"is unavailable" in <marker line>`. The explicit-backend model failure is `--gpu cuda requested but the face model is unavailable: ...`, and it carries `[gpu-failure]`. Any such message (model download failed, network blip) closes the gate permanently. It also prints "CUDA is unavailable".
**Failure scenario:** One transient model-fetch failure on file 3 sends files 4..N to CPU for the rest of the run. The message tells the user CUDA is gone. The same failure is also retried on CPU, which cannot succeed either, because the model is missing.
**Fix:** Close the gate only on CUDA-specific causes (`CUDA is unavailable`, `session failed`, ORT-load failures). Better, use a distinct marker (`[gpu-unavailable]`) or an exit-code convention instead of substring-matching message text. Do not emit `[gpu-failure]` for the model-unavailable case.

### WR-04: Summary counters are inaccurate in three cases

**File:** `src/batch/runner.nim:158-162, 184-186, 369-373`; `src/batch/gpugate.nim:257-259`
**Defect:**
1. A gate-closed file (`srClosed`) sets `gpuOverflow`, so it is reported as "ran on CPU (no free CUDA slot)". That is not the cause, and it contradicts the per-file log line.
2. A file whose CPU retry also failed has `gpuRetried = true`. It is counted as "N file(s) fell back to CPU" and is also in the failed list, so the numbers do not reconcile with `Done: X succeeded`.
3. Notices (`gpuNotes`) appear only on OK lines, since `formatResultLine` ignores `notice` on failure. A failed retried file shows only the appended "(after GPU failure: ...)" text.

**Failure scenario:** After the gate closes on file 1 of 100, the summary says "99 ran on CPU (no free CUDA slot)" although the cap was never the issue.
**Fix:** Add a separate `gpuClosedSkip` counter, or fold it into the retry accounting. Count a retry only if it succeeded, or label failures separately ("N retried, M of them still failed").

### WR-05: `nvidia-smi` probes can hang the batch parent

**File:** `src/batch/gpugate.nim:153-164`, `src/ml/detector.nim:62-70`
**Defect:** `execProcess` has no timeout. nvidia-smi is known to block for tens of seconds or indefinitely on a wedged driver or a GPU in reset. `probeVram` runs on the parent main thread before any file is dispatched, and again in `--check`. D-04 puts the probe in the parent, so a hang is a hang of the whole batch.
**Failure scenario:** The driver is half-reset after a TDR. `honeyclip batch` prints "Processing N files" and then never starts, with no output.
**Fix:** Start the process with `startProcess`, poll with a deadline (about 5 s, reuse the `runCaptured` pattern with `timeoutMs`), kill it on expiry and return `(0, 0, false)`. The conservative fallback then applies.

### WR-06: `deviceNameProbe` regression: exit code is no longer checked

**File:** `src/ml/detector.nim:62-70`
**Defect:** The old code returned the name only when `waitForExit() == 0`. The new `execProcess` version returns `firstLine(output)` regardless of exit status, with stderr merged in. A failing nvidia-smi prints "NVIDIA-SMI has failed because it couldn't communicate with the NVIDIA driver...".
**Failure scenario:** That sentence becomes the "device name" in the backend reason or log (`cudaReason`), for example "CUDA backend: NVIDIA-SMI has failed...".
**Fix:** Use `execCmdEx`-style capture that returns the exit code, for example `startProcess`, then `readAll`, then `waitForExit`. Alternatively use `osproc.execCmdEx` with `quoteShell`. Accept the name only when the exit code is 0. Do the same in `probeVram` for consistency. Its numeric parsing masks the problem there.

### WR-07: Probe reads GPU 0 by nvidia-smi order, but ORT/CUDA uses its own device 0

**File:** `src/batch/gpugate.nim:153-161`, `src/ml/onnx.nim` (`device_id` "0")
**Defect:** `parseVramLine` takes the first non-empty line, which is nvidia-smi index 0 (PCI bus order). CUDA's default enumeration is `FASTEST_FIRST`, and `CUDA_VISIBLE_DEVICES` can remap devices. On mixed-GPU machines these can differ.
**Failure scenario:** An iGPU/dGPU or two-card workstation. The cap is computed from the wrong card's free VRAM, so a 24 GB card feeds a 6 GB one (CUDA OOM, then retried on CPU) or the reverse (needless CPU overflow).
**Fix:** Pass `-i` for the device that will be used (for example derived from `CUDA_VISIBLE_DEVICES` and `CUDA_DEVICE_ORDER`), or at minimum document that only GPU 0 is probed and that `--gpu-workers` is the override.

## Info

### IN-01: `appendCuda` relies on cursor semantics to keep `cstring`s alive

**File:** `src/ml/onnx.nim` (`appendCuda`, the `for (k, v) in pairs` loop)
**Issue:** `keys.add k.cstring` takes the pointer of a destructured loop variable. Under ARC/ORC, whether `k`/`v` are copies or cursors is a compiler optimisation. The comment assumes the strings in `pairs` stay alive.
**Fix:** Index the sequence: `for i in 0 ..< pairs.len: keys.add pairs[i][0].cstring; vals.add pairs[i][1].cstring`.

### IN-02: `--check` plan uses a different worker count than the real run on resume

**File:** `src/cmds/batch.nim` (the `effectiveWorkers(args.jobs, files.len)` call)
**Issue:** `runBatch` sizes workers from `pending.len` (after resume filtering), but `--check` uses the full file count. The printed "CUDA slots X of N worker(s)" can differ from the real run.
**Fix:** Label it as an upper bound, or compute from the checkpoint-filtered pending list.

### IN-03: User-visible `[gpu-failure]` prefix on standalone commands

**File:** `src/analyze/faces.nim:618, 725`
**Issue:** `faces()` is shared with other commands. Their fatal error now reads `Error! [gpu-failure] --gpu cuda requested but ...`. The marker is internal protocol text.
**Fix:** Emit the marker only when an env flag set by the batch parent is present, for example `HONEYCLIP_BATCH_CHILD=1` passed from `engageArgs`.

---

_Reviewed: 2026-12-15_
_Reviewer: Claude (gsd-code-reviewer)_
_Depth: standard_
