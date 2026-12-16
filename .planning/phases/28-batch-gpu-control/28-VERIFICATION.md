---
phase: 28-batch-gpu-control
verified: 2026-12-15
status: passed
score: 5/5 success criteria, 4/4 requirements (GPU-04..07), 7/7 decisions
gaps: []
---

# Phase 28: Batch GPU Control - Verification

**Goal:** users control the batch GPU backend, batch never exhausts VRAM with too many CUDA workers, and a GPU failure on one file costs a CPU retry instead of the file.

Method: code read plus recorded test evidence. No compile or run was done by the verifier (orchestrator compile in progress).

## Success criteria

| # | Criterion | Status | Evidence |
|---|-----------|--------|----------|
| 1 | `--gpu` / template `gpu` / `HONEYCLIP_GPU`, flag > env > template > auto; `--check` rejects invalid | VERIFIED | `src/batch/gpugate.nim:73-92` resolveGpu orders flag, env, template, default and names the source in the error; `:106-128` resolveGpuSettings; `src/cmds/batch.nim:155-158` feeds problems into the report, exits 2 with `Error! Template has N problem(s)`; `src/batch/templates.nim:68` `gpu` key; `batch.nim:24-25` help. Tests: t_gpugate 57, t_templates 12, t_batch_cli 8, test_gpu.py |
| 2 | Cap from VRAM; overflow runs CPU and is logged; cap overridable | VERIFIED | `gpugate.nim:154-232` nvidia-smi parse, `cudaSlotsFrom`, `computeCudaSlots`, `GpuGate`; `runner.nim:156-170` tryAcquire, srFull gives `--gpu cpu` plus notice; overrides `--gpu-workers`/`HONEYCLIP_GPU_WORKERS`/reserve/session env (`gpugate.nim:106-128`). Real 3090 Ti run: `-j 3 --gpu-workers 1` gave 1 GPU, 2 "no free CUDA slot; face detection on CPU", 3 succeeded; uncapped gave "CUDA slots 3 of 3" |
| 3 | GPU failure incl. explicit `--gpu cuda` retried once on CPU with notice; summary counts | VERIFIED | `runner.nim:182-205` isGpuFailure (marker or native crash) then one `engageArgs(..."cpu")` retry, `retryLine` notice, retry failure reported; `attempt==gcCpu` never retried (`gpugate.nim:299-302`); `tallyGpu` (`runner.nim:~252`) and `formatGpuSummary` (`gpugate.nim:337-353`) give "GPU: N ran on CPU ..." (seen in real run). Non-GPU failures are not retried (`runner.nim:206`). Tests t_runner 19, test_gpu.py 15 |
| 4 | Standalone `engage --gpu cuda` still fatal | VERIFIED | `HONEYCLIP_GPU` read only in `cmds/batch.nim:155` (D-02); `src/ml/backend.nim:18` only adds a marker prefix to the fatal message; `test_standalone_engage_cuda_fatal` in test_gpu.py; README:136 states it |
| 5 | VRAM measured before/after ORT options with noise band; ship only with parity | VERIFIED | `28-01-SUMMARY.md:3,60-61`: noise band 796 MiB, no candidate qualifies, "no measurable change", production `ProductionCudaMem = NoCudaMemOptions`; harness `tests/ml/vram_before_after.sh`, `tests/ml/t_cudamem.nim`; t_cuda_parity 5/5; README:136 |

## Requirements

| ID | Status | Evidence |
|----|--------|----------|
| GPU-04 | SATISFIED | criterion 1 |
| GPU-05 | SATISFIED | criterion 2 |
| GPU-06 | SATISFIED | criteria 3 and 4 |
| GPU-07 | SATISFIED | criterion 5 (recorded no-change result is explicitly acceptable) |

No orphaned requirements: REQUIREMENTS.md maps only GPU-04..07 to Phase 28.

## Decisions

| D | Status | Evidence |
|---|--------|----------|
| D-01 precedence, invalid flag exit 2, env/template via check | Honoured | gpugate.nim:73-92, batch.nim:155-158 |
| D-02 HONEYCLIP_GPU batch only | Honoured | sole `getEnv(GpuEnv)` in batch.nim:155 |
| D-03 `--gpu-workers`, env, 0 = all CPU, no template key | Honoured | batch.nim:67-74, gpugate.nim:106-116 (template has only `gpu`) |
| D-04 VRAM cap formula, nvidia-smi in parent, overflow `--gpu cpu` | Honoured | gpugate.nim:154-232, runner.nim:156-170; defaults 1024/768 shown in real run output |
| D-05 one CPU retry on marker or native crash incl. explicit cuda | Honoured | runner.nim:182-205, gpugate.nim:284-302 |
| D-06 recoveries counted separately from retries | Honoured | `hasGpuFallback` runner.nim:188, separate `gpuRecovered` counter in tallyGpu |
| D-07 probe first, record before, ship only with parity | Honoured | 28-01-SUMMARY; options not shipped |

## Review
28-REVIEW.md: 0 critical; fixes applied per 28-REVIEW-FIX.md (WR-03/06/07, IN-01/02 fixed). IN-03 (the `[gpu-failure]` prefix is visible on standalone commands) was deliberately left out of scope; it is cosmetic and does not change the fatal behaviour.

## Test evidence (from executors/fixer, not re-run by the verifier)
t_gpugate 57, t_runner 19, t_progress 7, t_batch_cli 8, t_templates 12, t_backend 16, t_detector 26 all rc=0; `tests/test_batch.py` 76 OK (15 GPU E2E); `EXPECT_CUDA=1 cli_gpu_smoke.sh` 0 failures; t_cuda_parity 5/5. Full unit suite result to be added by the orchestrator.

## Anti-patterns
No TBD/FIXME/stub patterns found in the gate/runner paths read. Not exercised by the verifier: Windows `--gpu coreml` platform check, multi-GPU probe.

## Gaps
None. Human verification: none required; the real-GPU run is already recorded in 28-05-SUMMARY.
