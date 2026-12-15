---
phase: 28
slug: batch-gpu-control
status: draft
nyquist_compliant: false
wave_0_complete: false
created: 2026-12-15
---

# Phase 28 — Validation Strategy

> Per-phase validation contract for feedback sampling during execution.
> Source: 28-RESEARCH.md "Validation Architecture".

---

## Test Infrastructure

| Property | Value |
|----------|-------|
| **Framework** | Nim `unittest` (one binary per `tests/batch/t_*.nim`, `tests/ml/t_*.nim`); Python E2E `tests/test_batch.py` |
| **Config file** | none (flags from the nimble `test` task, honeyclip.nimble:195-225) |
| **Quick run command** | `nim c <nimble test flags> --path:src -r tests/batch/t_gpugate.nim` (one compile at a time; on Windows wait until no `nim.exe` runs, then run the `.exe`) |
| **Full suite command** | `nimble test` then `python tests/test_batch.py` |
| **Estimated runtime** | quick ~60 s; full ~15-20 min on Windows |

---

## Sampling Rate

- **After every task commit:** run the touched `t_*.nim` binary
- **After every plan wave:** full unit set + `python tests/test_batch.py`
- **Before `/gsd:verify-work`:** full suite green, plus the recorded GPU measurement and parity result
- **Max feedback latency:** ~60 seconds per task

---

## Per-Task Verification Map

Filled by the planner per task; requirement-level map:

| Requirement | Behavior | Test Type | Automated Command | File Exists |
|-------------|----------|-----------|-------------------|-------------|
| GPU-04 | precedence flag > env > template > auto; invalid value in each source rejected naming the source | unit | `tests/batch/t_gpugate.nim` | ❌ W0 |
| GPU-04 | `BatchTemplate.gpu` decodes; unknown keys still rejected | unit | `tests/batch/t_templates.nim` | ✅ extend |
| GPU-04 | `--gpu bad` exits 2; bad env/template reported by `--check` | unit + E2E | `tests/batch/t_batch_cli.nim`, `tests/test_batch.py` | ✅ extend |
| GPU-04 | `--gpu` flows to engage argv; unchanged when unset | unit | `tests/batch/t_runner.nim` | ✅ extend |
| GPU-05 | nvidia-smi line parser incl. `[N/A]`, empty, multi-GPU | unit | `t_gpugate.nim` | ❌ W0 |
| GPU-05 | cap math (free/budget/reserve/override/0/no probe) | unit | `t_gpugate.nim` | ❌ W0 |
| GPU-05 | gate never exceeds cap under 16 threads; denied callers run CPU | unit (threads) | `t_gpugate.nim` | ❌ W0 |
| GPU-05 | overflow notice in log | unit | `t_runner.nim` capture hook | ✅ extend |
| GPU-06 | failure classifier (marker, native-crash code, plain exit 1, timeout, cpu attempt) | unit | `t_gpugate.nim` | ❌ W0 |
| GPU-06 | `batch --gpu cuda` with CUDA unavailable: file succeeds via CPU retry, summary counts 1 fallback, exit 0 | E2E (no GPU needed) | `tests/test_batch.py` | ✅ extend |
| GPU-06 | standalone `engage --gpu cuda` with CUDA unavailable exits non-zero with marker | E2E | `tests/test_batch.py` / `cli_gpu_smoke.sh:59` | ✅ |
| GPU-07 | `appendCuda` accepts new keys on real ORT | integration (GPU) | `HONEYCLIP_TEST_CUDA=1 tests/ml/t_cuda_parity` | ✅ |
| GPU-07 | before/after VRAM delta, 5+ runs per variant, noise band stated | measurement | `tests/ml/vram_probe.nim` + `tests/ml/vram_before_after.sh` | ❌ W0 |
| GPU-07 | CPU/CUDA detection parity holds | integration (GPU) | `t_cuda_parity`, `A=cpu B=cuda bash tests/ml/compare_backends.sh` | ✅ |

*Status: ⬜ pending · ✅ green · ❌ red · ⚠️ flaky*

---

## Wave 0 Requirements

- [ ] `tests/batch/t_gpugate.nim` — GPU-04/05/06 pure logic
- [ ] `tests/ml/vram_probe.nim` + `tests/ml/vram_before_after.sh` — GPU-07 measurement (variants in separate processes, nvidia-smi sampler)
- [ ] New E2E case in `tests/test_batch.py` — CPU retry + summary line
- [ ] Record the "before" VRAM table before changing `appendCuda`

GPU commands need `CUDA_PATH`, `HONEYCLIP_CUDA_DIR` and `HONEYCLIP_ORT_DIR=$PWD/build/lib/ort` exported in the Git Bash shell (see 28-RESEARCH.md, environment gotcha).

---

## Manual-Only Verifications

| Behavior | Requirement | Why Manual | Test Instructions |
|----------|-------------|------------|-------------------|
| Real `batch --gpu cuda -j N` shows the cap in the log | GPU-05 | needs the RTX 3090 Ti; cap is non-binding at real free VRAM, so force with `--gpu-workers` | run on Shadowsong native Windows with CUDA env exported |
| VRAM before/after figures | GPU-07 | needs real GPU; whole-GPU delta only on WDDM | `tests/ml/vram_before_after.sh`, record table in SUMMARY |

---

## Validation Sign-Off

- [ ] All tasks have `<automated>` verify or Wave 0 dependencies
- [ ] Sampling continuity: no 3 consecutive tasks without automated verify
- [ ] Wave 0 covers all MISSING references
- [ ] No watch-mode flags
- [ ] Feedback latency < 60s per task
- [ ] `nyquist_compliant: true` set in frontmatter

**Approval:** pending
