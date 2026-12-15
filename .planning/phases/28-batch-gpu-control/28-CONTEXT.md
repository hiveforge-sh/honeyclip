# Phase 28: Batch GPU Control - Context

**Gathered:** 2026-12-15
**Status:** Ready for planning
**Source:** Decisions taken after 28-RESEARCH.md (no discuss-phase)

<domain>
## Phase Boundary

Batch-level GPU control only: choose the backend for batch (`--gpu`, `HONEYCLIP_GPU`, template `gpu`), cap concurrent CUDA engage steps by free VRAM, retry a GPU-failed file once on CPU, and measure ORT CUDA memory options. Standalone `engage --gpu cuda` stays fatal (D-04). ArcFace/embeddings work belongs to Phase 29.

</domain>

<decisions>
## Implementation Decisions

### Backend selection (GPU-04)
- D-01: Precedence flag > `HONEYCLIP_GPU` > template `gpu` > auto. Invalid flag exits 2; invalid env/template value is a `batch --check` problem naming its source.
- D-02: `HONEYCLIP_GPU` applies to `batch` only. Standalone engage/reframe/broll do not read it.

### CUDA worker cap (GPU-05)
- D-03: Cap override is `--gpu-workers N` and `HONEYCLIP_GPU_WORKERS` (0 = all CPU). No template key.
- D-04: Default cap = floor((free VRAM − 1024 MiB desktop reserve) / 768 MiB per session), clamped to [0, workers]; both constants overridable. VRAM probed via `nvidia-smi` in the parent; the parent never opens ORT/CUDA. If no probe is possible, fall back to a conservative cap (planner's call, documented). Cap applies to `auto` too (auto resolves to CUDA here). Overflow files run engage with `--gpu cpu` and the log says so.

### CPU retry (GPU-06)
- D-05: A file whose engage step fails on GPU (marker on stderr, or native-crash exit code) is retried once with `--gpu cpu`, including explicit `--gpu cuda`, with a visible notice. Non-GPU failures are not retried.
- D-06: In-process auto-mode recoveries (GpuFallbackMarker, printed even under `-q`) are counted in the batch summary as a separate number from CPU retries.

### ORT memory options (GPU-07)
- D-07: Build the before/after VRAM probe first, record the "before" numbers, then try `arena_extend_strategy=kSameAsRequested` and `cudnn_conv_use_max_workspace=0` (and optionally `gpu_mem_limit`). Ship an option only if detection parity holds (t_cuda_parity, compare_backends.sh). Record real numbers with the noise band; "no measurable change" is an acceptable recorded outcome. Arena-shrinkage RunOptions bindings are deferred.

### Claude's Discretion
- Marker constant names and helper placement (keep the `faces.nim` diff to the two fatal message sites, per research Phase 29 overlap table).
- Summary/log wording, module layout (`src/batch/gpugate.nim` suggested).

</decisions>

<canonical_refs>
## Canonical References

- `.planning/phases/28-batch-gpu-control/28-RESEARCH.md` — code paths, measurements, Phase 29 overlap table, environment gotcha
- `.planning/phases/28-batch-gpu-control/28-VALIDATION.md` — validation map
- `.planning/REQUIREMENTS.md` — GPU-04..07 (GPU-07 reworded 2026-12-15 to "measured and recorded")

</canonical_refs>

<deferred>
## Deferred Ideas

- ORT arena shrinkage via RunOptions (`memory.enable_memory_arena_shrinkage`).
- `HONEYCLIP_GPU` for standalone commands.

</deferred>
