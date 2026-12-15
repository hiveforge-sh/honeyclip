# Phase 28: Batch GPU Control - Research

**Researched:** 2026-12-15
**Domain:** Nim CLI batch orchestration (malebolgia worker threads, each spawning a `honeyclip engage` subprocess) plus ONNX Runtime 1.30.1 CUDA execution-provider memory options
**Confidence:** MEDIUM-HIGH (code paths HIGH, measured numbers HIGH for "before", ORT option effect LOW until measured)

<user_constraints>
## User Constraints (from ROADMAP.md / STATE.md / REQUIREMENTS.md; no CONTEXT.md exists for this phase)

### Locked Decisions
- Batch: explicit `--gpu cuda` failures retry once on CPU at the batch layer only (D-04 relaxed for batch); standalone `engage --gpu cuda` stays fatal. (STATE.md:84, ROADMAP Phase 28 "Decisions recorded")
- Precedence is flag > env (`HONEYCLIP_GPU`) > template `gpu` key > auto. `batch --check` rejects an invalid value. (GPU-04)
- Out of Scope: sharing one CUDA session across batch workers (workers are subprocesses; capping is the only option). (REQUIREMENTS.md)
- Must land before Phase 29 (ArcFace); both touch the `faces.nim` error paths.

### Claude's Discretion
- Flag/env/template name for the cap override, default cap formula, failure marker format, how the VRAM probe is done, which ORT options and values.

### Deferred Ideas (OUT OF SCOPE)
- GPU-F1: fully dynamic free-VRAM-aware scheduling beyond the derived default cap.
- TRACK-* (ArcFace), BRAND-*, UAT-*: other phases.
</user_constraints>

<phase_requirements>
## Phase Requirements

| ID | Description | Research Support |
|----|-------------|------------------|
| GPU-04 | `batch --gpu`, template `gpu`, `HONEYCLIP_GPU`; precedence; `--check` rejects invalid | `parseGpuChoice` exists (backend.nim:38); no `HONEYCLIP_GPU` exists yet; batch parse/validate/template insertion points below |
| GPU-05 | Cap CUDA workers from free VRAM, overridable; overflow files on CPU with log | Only the `engage` pre-step uses the GPU (runner.nim:120-123); gate wraps that one subprocess; nvidia-smi probe; measured per-session VRAM |
| GPU-06 | GPU failure (incl. explicit cuda) retried once on CPU; summary shows fallback count; standalone stays fatal | Engage child exits 1 for every failure (log.nim:178-189), so a stderr marker (or new exit code) is needed |
| GPU-07 | Per-session CUDA memory reduced via ORT options, before/after on RTX 3090 Ti, parity holds | `appendCuda` (onnx.nim:301-312), option semantics, measurement method, baseline numbers |
</phase_requirements>

## Summary

Batch never opens a face detector itself. For each file a worker thread runs up to two subprocesses of its own exe: `engage <file> -q -o <json> [--no-faces] [--no-transcript]` (only when the template has `engage` and the cached JSON is stale), then the edit subprocess (runner.nim:98-132). **Only the engage child touches ORT/CUDA** (`faces()` is called only from engagement.nim:307 and reframe/broll, not from the edit path). So "GPU control in batch" reduces to: (1) decide one `--gpu` value in the parent and append it to `engageArgs`; (2) hold a "CUDA slot" for the duration of each engage subprocess and run it with `--gpu cpu` when no slot is free; (3) when the engage child fails with a GPU-attributable error, rerun that one engage step with `--gpu cpu`; (4) count and report fallbacks.

Three findings change the milestone research's assumptions:
1. **The "~1.2 GB per CUDA session" figure does not reproduce as VRAM.** Measured today (details below), one YuNet CUDA session raises whole-GPU `memory.used` by about 260-350 MiB. The 962-1262 MiB figure that `faces()` prints ("Face detection: peak memory ... MiB") is **host process RSS**, not VRAM. The cap formula and the GPU-07 target must be set from the measured numbers, not 1.2 GB. [VERIFIED: local measurement 2026-12-15]
2. **Per-process VRAM is not readable on this machine.** `nvidia-smi --query-compute-apps` shows `[N/A]` for every process under WDDM. Measurement must use the whole-GPU `memory.used` delta on a quiet GPU (desktop baseline is about 3.6 GB and drifts +/-100 MiB). [VERIFIED: local nvidia-smi]
3. **`error()` always `quit(1)`s** and under `-q` `info`/`warning` are suppressed, so today the batch parent cannot tell a GPU failure from any other engage failure, and cannot see in-process auto-mode fallbacks at all. A stable marker line on stderr that bypasses `-q` is required.

**Primary recommendation:** add a pure, ORT-free `src/batch/gpugate.nim` (resolve precedence, parse `nvidia-smi` CSV, cap math, atomic slot gate, failure classifier); thread `--gpu <resolved>` through `engageArgs`; emit `GpuFailureMarker` from the two `error` sites in `faces.nim` (and a `GpuFallbackMarker` line for in-process recoveries) without touching the frame loop; set `arena_extend_strategy=kSameAsRequested` and `cudnn_conv_use_max_workspace=0` in `appendCuda` only if the measurement spike shows a gain with parity intact.

## Architectural Responsibility Map

| Capability | Primary Tier | Secondary Tier | Rationale |
|------------|-------------|----------------|-----------|
| Resolve `--gpu` (flag/env/template) and validate | Batch parent process (`cmds/batch.nim`) | `batch/validate.nim` | Must be resolved once, before any file; `--check` runs in the parent and must not open ORT |
| Free-VRAM probe + cap | Batch parent | `nvidia-smi` subprocess | Parent must never create a CUDA context (it would compete with its own children); nvidia-smi has no context cost |
| CUDA slot gate | Batch worker threads (shared atomic in `SharedCtx`) | — | Slot is per engage subprocess; threads are in one process so an atomic counter is enough |
| Face detection / session creation | Engage child process | `ml/detector.nim`, `ml/onnx.nim` | Sessions are per-process; unchanged |
| GPU failure classification | Batch worker (reads child exit code + captured output) | `faces.nim` emits marker | Child owns knowledge of cause; parent owns retry policy |
| ORT memory options | `ml/onnx.nim:appendCuda` | — | Applies to every CUDA session (YuNet now, ArcFace in Phase 29) |

## Standard Stack

No new libraries. Everything uses what is in the tree.

| Component | Version | Purpose | Note |
|-----------|---------|---------|------|
| ONNX Runtime | 1.30.1 (`build/lib/ort/VERSION`; C API version 30) | CUDA EP, provider options V2 API | already bound: `CreateCUDAProviderOptions`, `UpdateCUDAProviderOptions`, `SessionOptionsAppendExecutionProvider_CUDA_V2` (onnx.nim:132-138) |
| malebolgia | existing | worker threads | `ThreadPoolSize` caps `-j` (runner.nim:243-246) |
| std/osproc, `util/exe.findExeOnPath` | stdlib / in-tree | nvidia-smi probe | reuse the detector.nim:59-71 pattern (absolute PATH only, no shell) |
| nvidia-smi | driver 621.47 present | `--query-gpu=memory.free,memory.total --format=csv,noheader,nounits` | [VERIFIED: ran it, returns "23028, 19011"] |

**Package Legitimacy Audit:** none. This phase installs no external packages. slopcheck not applicable.

### Alternatives Considered
| Instead of | Could Use | Tradeoff |
|------------|-----------|----------|
| nvidia-smi probe | NVML or `cuMemGetInfo` via dynlib | Extra loader path and a CUDA context in the parent; rejected in STACK.md:105 and PITFALLS.md:178 |
| stderr marker | New dedicated exit code | Exit code survives `-q` but changes the standalone exit code from 1; `cli_gpu_smoke.sh:59` only needs non-zero so both work. Marker keeps standalone exit 1 and also carries the reason text. Use the marker; also treat NTSTATUS-style crash codes as GPU-suspect (see Pattern 3). |
| Per-run arena shrinkage RunOption | Provider-options arena config | `memory.enable_memory_arena_shrinkage` exists in the pinned header (`build/include/onnxruntime/onnxruntime_run_options_config_keys.h:27`, value `"gpu:0"`) but needs `CreateRunOptions`/`AddRunConfigEntry` bindings and `run()` currently passes `nil` options (onnx.nim:437-438). Defer unless the option spike is insufficient. |

## Architecture Patterns

### System Architecture Diagram

```
 batch CLI (cmds/batch.nim)                          [parent process, no ORT/CUDA]
   flag --gpu / --gpu-workers
   env HONEYCLIP_GPU / HONEYCLIP_GPU_WORKERS
   template gpu = "..."
        |
        v  resolveGpu(flag, env, template) -> GpuChoice + source      (validate: exit 2 on bad value)
        |
        +--> --check: print "GPU: <choice> (from flag|env|template|default), CUDA slots: N"; exit 0
        |
        v  nvidia-smi --query-gpu=memory.free,memory.total  (absent/fails -> slots = workers)
        |  slots = override ?? clamp(floor((freeMiB - reserve) / budgetMiB), 0, workers)
        v
   runBatch -> SharedCtx{ gate: GpuGate (atomic inUse, cap) }  -> N malebolgia workers
        |
        |  per file:
        v
   worker: engage needed? (tmpl.engage != "" and not noFaces and not engageFresh)
        |-- no  -> skip gate, edit step as today
        |-- yes -> choice in {auto,cuda}? -- no (cpu/coreml) -> run as requested
                         |
                         yes -> gate.tryAcquire?
                              |-- denied -> log "[batch] <file>: no free CUDA slot (cap N), engage on CPU"
                              |             run `engage ... --gpu cpu`           (counts: cpuOverflow)
                              |-- granted -> run `engage ... --gpu <choice>`; gate.release after child exits
                                         |
                       exit 0 ----------->|-- output has GpuFallbackMarker -> count "recovered in-process"
                       exit != 0 -------->|-- isGpuFailure(output, code)?
                                              yes -> log notice, rerun `engage ... --gpu cpu` once (counts: fellBack)
                                              no  -> file fails as today
        v
   edit subprocess (unchanged) -> brand steps (unchanged)
        v
   BatchReport{ gpuFellBack, cpuOverflow, ...} -> "[batch] Done: ..." + "[batch] GPU: ..." summary line
```

### Recommended Project Structure
```
src/batch/gpugate.nim      # NEW, pure + atomics, imports only std + util/exe + ml/backend (GpuChoice parse)
src/ml/backend.nim         # + GpuFailureMarker / GpuFallbackMarker consts (no ORT dependency)
src/batch/templates.nim    # + gpu*: string in BatchTemplate (decode rejects unknown keys: t_templates.nim:107)
src/batch/validate.nim     # + problem field "gpu"; warning "gpu has no effect without engage" next to :185
src/batch/runner.nim       # engageArgs(+gpu), processOneFile gate/retry, BatchReport counters
src/cmds/batch.nim         # --gpu, --gpu-workers parse; resolve; --check plan line; summary line
src/analyze/faces.nim      # ONLY the two error sites (618, 772) get the marker; loop untouched
src/ml/onnx.nim            # appendCuda option table (named consts), nothing else
tests/batch/t_gpugate.nim  # NEW; auto-picked up by nimble test (t_*.nim in tests/batch)
tests/ml/vram_probe.nim    # NEW dev tool (no t_ prefix): before/after VRAM measurement
```

### Pattern 1: GPU flag/env/template resolution (GPU-04)
**What:** one pure function, resolved once in the parent before `validateAll`.
```nim
type GpuSource* = enum gsFlag, gsEnv, gsTemplate, gsDefault
proc resolveGpu*(flag, env, tmpl: string): tuple[choice: GpuChoice, src: GpuSource, err: string]
  # first non-empty (after strip) of flag, env, tmpl wins; parseGpuChoice -> err names the source
  # e.g. "HONEYCLIP_GPU='gpuu' is not valid (use auto, cuda, coreml or cpu)"
```
- `parseGpuChoice` (backend.nim:38-46) already raises `ValueError` with text `Unknown --gpu value: ... Use auto, cuda, coreml or cpu`; wrap so the message names the source (flag, `HONEYCLIP_GPU`, template field `gpu`).
- Invalid flag: `parseBatchArgs` returns `(a, 2, msg)` (batch.nim:29-76 pattern, `bad` template). Invalid env or template value: add `("gpu", msg)` / `("HONEYCLIP_GPU", msg)` to `report.problems` so existing code at batch.nim:159-162 prints "Template has N problem(s)" and exits 2, and `--check` (batch.nim:172-178) rejects it before printing "Template OK". Check order matters: problems are reported at :159 before `--check` returns at :172, so `--check` already rejects anything added to `report.problems` before that line.
- Also reject platform-impossible explicit values cheaply and without ORT: `coreml` off Apple Silicon, `cuda` on macOS (same two lines as backend.nim:77-80; extract into an exported `platformCheck(req): string`, then `resolveBackend` calls it).
- `HONEYCLIP_GPU` does **not exist today** (grep over `src/` finds only `parseGpuChoice` call sites in analyze/broll/chapters/clips/engagement/reframe). Decide whether standalone commands also honor it: **recommend batch only** for this phase (success criterion text says batch). Document it as such; a global env would silently change the D-04 behavior of standalone `engage`.
- `--gpu` with no engage in the template, or with `noFaces = true`, has no effect: warn like validate.nim:185-188 does for `noFaces`.

### Pattern 2: Slot gate and cap (GPU-05)
```nim
type GpuGate* = object
  cap*: int                 # max concurrent CUDA engage children
  inUse: Atomic[int]
proc tryAcquire*(g: var GpuGate): bool   # CAS loop: if inUse < cap then inUse+1
proc release*(g: var GpuGate)
```
- Lives in `SharedCtx` (runner.nim:154-163) next to `next: Atomic[int]`; `atomics` is already imported (runner.nim:5).
- Hold the slot only across the **engage subprocess** (the edit and brand steps never use ORT; confirmed by grep: `faces(` is called at engagement.nim:307 and reframe.nim:216 only). Holding for the whole file would waste slots.
- Applies to `auto` as well as `cuda`: on this machine `auto` resolves to CUDA (backend.nim:103-111), so uncapped `auto` is exactly the "too many CUDA workers" case. `cpu` and `coreml` bypass the gate (CoreML is Apple's shared ANE/GPU; out of scope).
- Cap derivation (pure, testable): `slots = clamp((freeMiB - reserveMiB) div budgetMiB, 0, workers)`; fall back to `workers` (no gating) when nvidia-smi is missing or unparsable (then `auto` falls back to CPU by itself in each child, and explicit `cuda` goes through the GPU-06 retry). Use the **first line only** of nvidia-smi output: `appendCuda` hardcodes `device_id = "0"` (onnx.nim:307-308).
- Defaults from measurement (see Measured Data): budget **768 MiB** per session (measured peak delta 260-350 MiB plus about 2x headroom for the first-frame workspace and a 4K clip), reserve **1024 MiB** for the desktop and other apps. On this machine free is about 19000 MiB so the VRAM cap is non-binding (cap = workers). That is the honest result; do not invent an artificial ceiling. The overflow path is exercised in tests with a fake free-memory value and with the override.
- Override: `--gpu-workers N` / `HONEYCLIP_GPU_WORKERS` (flag > env, N >= 0; 0 = every engage on CPU). Template key optional; recommend no template key (it is a machine property, not a template property). Log once at start: `[batch] GPU: auto (from default); CUDA slots 4 of 6 workers (free VRAM 19011 MiB, budget 768 MiB)`.
- Per-file overflow log (visible, via the progress `write` hook, not `echo`, so it is captured in tests): `[batch] <name>: no free CUDA slot (cap N); face detection on CPU`.

### Pattern 3: GPU failure classification and CPU retry (GPU-06)
Today: the engage child exits 1 for every `error` (log.nim:178-189) and `-q` hides `info`/`warning` (log.nim:153-164), so the parent only has `runCaptured`'s merged stdout+stderr and the exit code (exec.nim:14-71).

Marker design (recommended):
- `const GpuFailureMarker* = "[gpu-failure]"` in `src/ml/backend.nim`. Prefix it to the message at the two fatal GPU sites in `faces.nim`: line 617-618 (`openFaceDetector` raised `BackendUnavailable`) and line 771-772 (`fatalMsg`, mid-run failure with no recovery). The existing smoke test matches the substring `--gpu cuda requested but CUDA is unavailable` (cli_gpu_smoke.sh:59) so it still passes.
- `const GpuFallbackMarker* = "[gpu-fallback]"`: print one stderr line (bypassing `quiet`) when `faces()` recovered in-process (detector.nim `recoverFromFailure`/`fellBack` for a non-CPU request, i.e. the cases that today only call `warning`, suppressed by `-q`, faces.nim:729-731). The parent counts it on **successful** engage output. This is the only way batch can report `auto`-mode fallbacks. Keep it to one stderr line; do not change the loop.
- Classifier (pure, in gpugate.nim): retry on CPU when the effective backend of that attempt was not CPU **and** (output contains `GpuFailureMarker` **or** the exit code is a native crash: `< 0` or `> 255`, same test as exec.exitCodeText, exec.nim:85-90). Do not retry other failures (missing file, whisper error, timeout code 124) because a CPU rerun cannot fix them and wastes minutes.
- Retry: re-run only the engage step with the args built with `--gpu cpu`; log `[batch] <name>: GPU face detection failed (<first line of reason>); retrying on CPU`; success sets `BatchResult.fellBackToCpu = true` plus a notice so the per-file OK line carries it (progress.nim:38-40 already supports a bracketed notice). A second failure is a normal file failure whose text keeps both reasons.
- Sticky close (recommended): when the failure text says CUDA is unavailable (`is unavailable`), close the gate for the rest of the run (set cap to 0 via an atomic flag) and say so once; otherwise `-j 8 --gpu cuda` on a box with no CUDA would pay N failed ORT loads. OOM-type failures do not close the gate.
- `--resume`/checkpoint unaffected: the retry is inside `processOneFile`.
- Summary: extend `BatchReport` (runner.nim:39-43) with `gpuFellBack`, `gpuOverflow`; print after the Done line (batch.nim:208): `[batch] GPU: 2 file(s) fell back to CPU after a GPU failure, 5 ran on CPU because no CUDA slot was free`. Print the line only when a count is non-zero or a GPU choice was set.

### Pattern 4: ORT CUDA memory options (GPU-07)
`appendCuda` (onnx.nim:301-312) today sets `device_id=0`, `use_tf32=0`, `cudnn_conv_algo_search=HEURISTIC`. Add via the same `UpdateCUDAProviderOptions` key/value call (no new bindings):

| Key | Value | Effect per ORT docs |
|-----|-------|---------------------|
| `arena_extend_strategy` | `kSameAsRequested` | default `kNextPowerOfTwo` extends by growing powers of two (overshoot); `kSameAsRequested` extends by the requested amount [CITED: onnxruntime.ai/docs/execution-providers/CUDA-ExecutionProvider.html] |
| `cudnn_conv_use_max_workspace` | `0` | default is 1 since 1.14; 0 clamps conv workspace to 32 MB, may pick a slower cuDNN algorithm; V2 options only [CITED: same page] |
| `gpu_mem_limit` | bytes, optional | arena only; "total device memory usage may be higher" [CITED: same page]; context, cuDNN and cuBLAS handles are outside it. Allocation past the limit fails `Run()`, which feeds the existing recovery path. Do **not** set it by default unless the spike shows a stable value with margin; a too-tight limit converts a working session into a fallback. |
| `cudnn_conv_algo_search` | keep `HEURISTIC` | docs default is EXHAUSTIVE, which benchmarks algos with large trial workspaces |

- Put the keys in named consts with a one-line "why" each (PITFALLS.md:107). Make the option set a parameter of an internal `appendCuda(api, opts, mem: CudaMemOptions)` with the production default, so `tests/ml/vram_probe.nim` can run variants (none / each option alone / both / both + limit) in separate processes without env-var hacks.
- Unknown or mis-typed keys: ORT returns an error status from `UpdateCUDAProviderOptions`, which `appendCuda` returns and `loadModelWithProviders` raises as `OrtProviderError` (onnx.nim:309-311, 373-374). A wrong key therefore breaks CUDA entirely for explicit `--gpu cuda`; the spike must confirm every key is accepted by 1.30.1 before the default changes.
- Parity impact: memory options change allocation, not math, except `cudnn_conv_use_max_workspace=0` can change the selected conv algorithm and therefore float rounding. The project tolerance is `DefaultParity` maxEdgePx 2, maxScoreDiff 0.02, minIou 0.80 (src/ml/parity.nim:15). Re-run `t_cuda_parity` (5 inputs) and `tests/ml/compare_backends.sh` after the change.
- Phase 29 benefit: `loadModelWithProviders` is the single entry for YuNet and the ArcFace embedder (embeddings.nim:44), so the options apply to both sessions with no extra Phase 29 work.

### Anti-Patterns to Avoid
- **Opening an ORT/CUDA session (or probing CUDA through ORT) in the batch parent.** It puts a CUDA context in the parent that competes with the children. Use nvidia-smi only.
- **Holding a slot for the whole file.** The edit/brand steps do not use the GPU.
- **Retrying every engage failure on CPU.** Only GPU-attributable failures; others fail as today.
- **Changing the frame loop or `recoverFromFailure` signature.** Phase 29 edits those; keep Phase 28's faces.nim diff to the two error messages plus the fallback marker line.
- **Letting `HONEYCLIP_GPU` leak into standalone commands.** It would silently relax or change D-04 behavior.
- **Reading VRAM per process.** Not available under WDDM here.

## Don't Hand-Roll

| Problem | Don't Build | Use Instead | Why |
|---------|-------------|-------------|-----|
| Backend name parsing | A second parser in batch | `parseGpuChoice` (backend.nim:38) | One spelling list for every command |
| Finding nvidia-smi | `findExe` | `util/exe.findExeOnPath` (detector.nim:62 pattern) | `std/os.findExe` searches the CWD first on Windows (planted-binary risk) |
| Subprocess capture, crash-code text | New process runner | `exec.runCaptured`, `exitCodeText` | Handles stderr merge, timeout, NTSTATUS formatting |
| Per-file notice line | New print path | `BatchResult.notice` + `progress.formatResultLine` | Already prints `[batch] OK name (1.2s) [notice]` under the progress lock |
| ORT option plumbing | New C bindings | `UpdateCUDAProviderOptions` already bound | Options are string key/value pairs |

## Runtime State Inventory
Not a rename/refactor phase. Omitted. (One persistence note: `.engage.json` freshness does not depend on the GPU choice, and the face cache key deliberately excludes it, faces.nim:521-530, so a CPU retry result is interchangeable with a CUDA result for caching.)

## Common Pitfalls

### Pitfall 1: Believing the "1.2 GB per session" figure
**What goes wrong:** the cap formula and the GPU-07 target are derived from a number that is host RSS.
**Why:** `faces()` prints `Face detection: peak memory 1261.6 MiB` (faces.nim:778-780), which is `peakMemoryBytes()` (process memory). Whole-GPU delta measured at 257-348 MiB.
**How to avoid:** use the measured VRAM; keep the probe script recording both. **Warning sign:** a "reduction" claimed from the RSS line.

### Pitfall 2: nvidia-smi per-process memory is `[N/A]` on WDDM
**How to avoid:** measure whole-GPU `memory.used` before vs during, on a quiet GPU, 3+ runs per variant, report min/median/max. Desktop apps drift +/-100 MiB, so a variant must beat the noise (state the noise band in the report).

### Pitfall 3: Git Bash does not inherit CUDA env, so CUDA looks "unavailable" with ORT error 127
**What goes wrong:** `--gpu cuda requested but CUDA is unavailable: ... Error loading ...onnxruntime_providers_cuda.dll ... Error 127: The specified procedure could not be found`. Reproduced here twice.
**Why:** `CUDA_PATH` (machine: CUDA v12.9) and `HONEYCLIP_CUDA_DIR` (user: `C:\Users\Preston\cudnn9\nvidia\cudnn\bin`) were empty in the Git Bash tool shell. `prepareCudaSearchPath` (onnx.nim:280-299) only prepends those.
**How to avoid:** every GPU test/measure command must export `HONEYCLIP_ORT_DIR=$PWD/build/lib/ort`, `CUDA_PATH`, `HONEYCLIP_CUDA_DIR`, `HONEYCLIP_FACE_MODEL=$PWD/tests/fixtures/yunet/face_detection_yunet_2026may.onnx`. The repo-root `onnxruntime*.dll` were not the problem.

### Pitfall 4: Marker must survive `-q` and the error path must stay `noreturn`
`log.error` is `{.noreturn.}` and quits 1 (log.nim:178-189); batch runs engage with `-q` (runner.nim:48). Write the marker to stderr directly in `faces.nim`, not via `info`/`warning`. Under `errorRaises = true` (batch validate only) `error` raises instead; not relevant to workers.

### Pitfall 5: Fallback counted twice or never
An in-process recovery (`auto`) prints `GpuFallbackMarker` and exits 0; an explicit-cuda failure prints `GpuFailureMarker` and exits 1 and is retried. Count the first under "recovered in-process", the second under "retried on CPU"; the summary adds them for "fell back", showing both numbers. A retried file that also emits the fallback marker (CPU run) must not double count: the CPU attempt never emits it because `req == cpu` never calls `recoverFromFailure` on an accelerated detector.

### Pitfall 6: Cached engage JSON hides GPU behavior in tests
`engageFresh` (runner.nim:67-78) skips the engage child when `<file>.engage.json` is newer than the input. E2E tests must use fresh copies or delete the JSON, or no GPU code runs.

### Pitfall 7: `ThreadPoolSize` and default workers
Default `-j` is `countProcessors()` (runner.nim:245), capped by `ThreadPoolSize` (runner.nim:243-246). On a many-core box the default worker count can exceed any sensible CUDA slot count, which is why the gate exists. Host RSS is about 1 GB per engage child (measured), a separate pressure the gate does not address (out of scope, note for docs).

## Code Examples

### nvidia-smi probe (pure parse + injectable runner)
```nim
# Source: pattern from src/ml/detector.nim:59-71 (deviceNameProbe)
proc parseVramLine*(csv: string): tuple[freeMiB, totalMiB: int, ok: bool] =
  # first non-empty line of "free, total" with nounits; "[N/A]"/garbage -> ok=false
proc probeVram*(): tuple[freeMiB, totalMiB: int, ok: bool] =
  let exe = findExeOnPath("nvidia-smi")
  if exe.len == 0: return
  # startProcess(exe, args = ["--query-gpu=memory.free,memory.total", "--format=csv,noheader,nounits"],
  #              options = {poStdErrToStdOut}); no shell; parse first line only
```

### Engage args with GPU (runner.nim:45-50 extended)
```nim
proc engageArgs*(input: string, tmpl: BatchTemplate, gpu = ""): seq[string] =
  result = @["engage", input, "-q", "-o", engageJsonPath(input)]
  if tmpl.noFaces: result.add "--no-faces"
  if tmpl.noTranscript: result.add "--no-transcript"
  if gpu != "" and not tmpl.noFaces: result.add ["--gpu", gpu]   # engagement.nim:194-220 parses it
```
Keep the default `gpu = ""` so `t_runner` "engageArgs" expectations (t_runner.nim:35-40) are unchanged when no GPU choice was made.

### ORT option table (onnx.nim)
```nim
# Source: https://onnxruntime.ai/docs/execution-providers/CUDA-ExecutionProvider.html
const CudaMemOpts = [("arena_extend_strategy", "kSameAsRequested"),
                     ("cudnn_conv_use_max_workspace", "0")]
```

## State of the Art

| Old | Current | Impact |
|-----|---------|--------|
| ORT default `cudnn_conv_use_max_workspace=0` (<1.14) | default 1 since 1.14 | can inflate first-run workspace; clamp to 32 MB with 0 [CITED: ORT CUDA EP docs] |
| ORT default `cudnn_conv_algo_search=EXHAUSTIVE` | repo already sets HEURISTIC | keep |

## Measured Data (this machine, 2026-12-15)

Method: `build/faces_harness.exe <clip> --gpu cuda` (real `faces()` pipeline, YuNet, detection frames 853x480 for any source because `targetHeight=480`, faces.nim:583). A background loop sampled `nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits` every ~100 ms (each nvidia-smi call itself takes tens of ms, so brief peaks can be missed); "base" is one reading just before launch; delta = max sample - base. Env: Git Bash with `HONEYCLIP_ORT_DIR=build/lib/ort`, `CUDA_PATH=...\CUDA\v12.9`, `HONEYCLIP_CUDA_DIR=C:\Users\Preston\cudnn9\nvidia\cudnn\bin`, `HONEYCLIP_FACE_MODEL=` the fixture model. Script: `C:\Users\Preston\AppData\Local\Temp\claude\s\125564280469\scratchpad\vram.sh` (scratch, not committed). Baseline = current code (`appendCuda` without memory options), prior to any change.

| Run | Clip | Frames | Whole-GPU delta | Host RSS line from faces() |
|-----|------|--------|-----------------|----------------------------|
| 1 | face720_10s.mp4 | 10 | 257 MiB | 962 MiB |
| 2 | face720_10s.mp4 | 10 | 267 MiB | - |
| 3 | face720_10s.mp4 | 10 | 283 MiB | - |
| 4 | face4k_20s.mp4 | 20 | 348 MiB | 1261.6 MiB |

GPU: RTX 3090 Ti, 23028 MiB total, about 19011 MiB free with the normal desktop open (about 3.6 GB used by Windows, browsers, Rancher, etc.). Driver 621.47. CUDA 12.9 toolkit + cuDNN 9.29 present. ORT 1.30.1 GPU build. This is native Windows, not WSL2.

**Implication for GPU-07:** the "before" is roughly 260-350 MiB (median about 270 on the 720p clip, 348 on the 4K clip's 20 frames). A CUDA context plus cuDNN/cuBLAS handles probably account for a large fixed part that no provider option removes, so the achievable reduction is likely tens to a couple hundred MiB. The spike must record the real number; the requirement says "measurably lower", so success = after-median below before-median by more than the noise band (about 50 MiB), with the figures recorded. If no option beats noise, record that honestly and escalate to the user rather than claim a win (open question 1).

## Environment Availability

| Dependency | Required By | Available | Version | Fallback |
|------------|------------|-----------|---------|----------|
| nvidia-smi | VRAM probe, measurement | yes | driver 621.47 | cap = workers when absent |
| RTX 3090 Ti + CUDA 12.9 + cuDNN 9.29 | GPU-07 measurement, parity | yes (needs env vars exported in Git Bash, see Pitfall 3) | ORT 1.30.1 | none: mark "not run: needs GPU" elsewhere |
| `build/faces_harness.exe`, `build/compare_faces.exe`, `honeyclip.exe` | measurement, E2E | yes (honeyclip.exe built 2026-12-15 12:57) | - | rebuild via nimble make |
| Test media `build/test-media/face720_10s.mp4`, `face4k_20s.mp4`, `face4k_60s.mp4` | measurement | yes | - | `tests/ml/make_test_media.sh` |
| Fixture model `tests/fixtures/yunet/face_detection_yunet_2026may.onnx` | offline detector | yes | - | - |

Nim compiles are slow and must not run concurrently (CLAUDE.md caveat); nimble tasks may print a spurious "Failed to execute task".

## Validation Architecture

### Test Framework
| Property | Value |
|----------|-------|
| Framework | Nim `unittest`, one binary per `tests/batch/t_*.nim` and `tests/ml/t_*.nim` (nimble `test` task, honeyclip.nimble:195-225); Python E2E `tests/test_batch.py` |
| Config file | flags come from the nimble `test` task; no separate config |
| Quick run command | `nim c <flags> --path:src -r tests/batch/t_gpugate.nim` (flags as in the nimble task, with `--gcc.exe` on Windows) |
| Full suite command | `nimble test` (then `python tests/test_batch.py`) |

### Phase Requirements -> Test Map
| Req ID | Behavior | Test Type | Automated Command | File Exists? |
|--------|----------|-----------|-------------------|-------------|
| GPU-04 | precedence flag > env > template > auto; invalid in each source rejected with source named | unit | `t_gpugate.nim` (resolveGpu table) | Wave 0 |
| GPU-04 | `BatchTemplate.gpu` decodes; unknown keys still rejected | unit | `t_templates.nim` | exists, extend |
| GPU-04 | `--gpu bad` exits 2; env/template bad reported by `--check` as problem, exit 2, no "Template OK" | unit + E2E | `t_batch_cli.nim`, `tests/test_batch.py` | exists, extend |
| GPU-04 | `--gpu` flows to engage argv; unchanged when unset | unit | `t_runner.nim` "argv builders" | exists, extend |
| GPU-05 | `parseVramLine` incl. `[N/A]`, empty, multi-GPU first line | unit | `t_gpugate.nim` | Wave 0 |
| GPU-05 | cap math (free/budget/reserve/override/0/no probe) | unit | `t_gpugate.nim` | Wave 0 |
| GPU-05 | gate never exceeds cap with 16 threads hammering acquire/release; denied callers get CPU | unit (threads) | `t_gpugate.nim` | Wave 0 |
| GPU-05 | overflow notice text via progress write hook | unit | `t_runner.nim` with capture hook | exists, extend |
| GPU-06 | `isGpuFailure(output, code, effectiveBackend)`: marker, NTSTATUS code, plain exit 1 (false), timeout 124 (false), cpu attempt (false) | unit | `t_gpugate.nim` | Wave 0 |
| GPU-06 | E2E without a GPU: `batch --gpu cuda` with `HONEYCLIP_ORT_DIR` pointing at an empty dir makes engage fail with the marker; file succeeds via CPU retry; summary says 1 fell back; exit 0 | E2E | `tests/test_batch.py` (new case) | extend |
| GPU-06 | standalone `engage --gpu cuda` in the same env exits non-zero and prints the marker | E2E | `tests/test_batch.py` or `cli_gpu_smoke.sh:59` still matches | exists |
| GPU-06 | marker only on the two fatal sites; message still contains "--gpu cuda requested but" | unit | `t_detector.nim` / grep-level check | extend |
| GPU-07 | `appendCuda` accepts the new keys on real ORT (returns "") | integration, GPU | `HONEYCLIP_TEST_CUDA=1 t_cuda_parity` (session creation is its first step) | exists |
| GPU-07 | before/after whole-GPU VRAM delta, 5+ runs per variant, noise band stated | measurement script | `tests/ml/vram_probe.nim` + driver script (Wave 0) | Wave 0 |
| GPU-07 | CPU/CUDA parity holds | integration, GPU | `HONEYCLIP_TEST_CUDA=1` `t_cuda_parity` (5 inputs) and `A=cpu B=cuda bash tests/ml/compare_backends.sh` | exists |

### Needs real GPU hardware (cannot run in CI)
- GPU-07 measurement and parity (t_cuda_parity, compare_backends.sh), a real `batch --gpu cuda -j N` run that shows the cap in the log, and verification that a real mid-run CUDA failure is classified. Record these as "run on RTX 3090 Ti, native Windows" with the exact env. Everything else (resolution, cap math, gate, classifier, marker plumbing, CPU retry via a CUDA-unavailable environment) runs without a GPU.

### Sampling Rate
- **Per task commit:** the touched `t_*.nim` binary (one compile at a time).
- **Per wave merge:** `nimble test`.
- **Phase gate:** full suite green, `python tests/test_batch.py`, plus the recorded GPU measurement and parity result, before `/gsd:verify-work`.

### Wave 0 Gaps
- [ ] `tests/batch/t_gpugate.nim` covering GPU-04/05/06 pure logic
- [ ] `tests/ml/vram_probe.nim` + `tests/ml/vram_before_after.sh` (variants in separate processes, nvidia-smi sampler, writes `build/test-media/vram_report.md`)
- [ ] E2E case in `tests/test_batch.py` for CPU retry and the summary line
- [ ] Record the "before" table above in the phase report before changing `appendCuda`

## Security Domain

| ASVS Category | Applies | Standard Control |
|---------------|---------|-----------------|
| V5 Input Validation | yes | allow-list via `parseGpuChoice`; integer parse with range check for `--gpu-workers`/env; reject, never coerce |
| V12 Files / Resources | yes | nvidia-smi located via `findExeOnPath` (absolute PATH entries only); child processes started with an argv list, never a shell |
| V2/V3/V4/V6 | no | no auth, session, access or crypto changes |

| Pattern | STRIDE | Mitigation |
|---------|--------|------------|
| Planted `nvidia-smi.exe` in CWD | Tampering/EoP | `findExeOnPath`, not `findExe` |
| Env var injection of odd `HONEYCLIP_GPU` text into argv | Tampering | value is parsed to the enum first, only the canonical lowercase name goes into argv |
| Marker spoofed by a file name in output | Spoofing | harmless: worst case triggers one CPU retry |

## Assumptions Log

| # | Claim | Section | Risk if Wrong |
|---|-------|---------|---------------|
| A1 | Provider options `arena_extend_strategy=kSameAsRequested` and `cudnn_conv_use_max_workspace=0` will reduce VRAM by a measurable amount on YuNet | Pattern 4 | The spike finds no gain; GPU-07 needs user guidance (open question 1) |
| A2 | `UpdateCUDAProviderOptions` in 1.30.1 accepts the string `kSameAsRequested` (docs show the names; not exercised locally) | Pattern 4 | CUDA session creation raises `OrtProviderError`; caught by the spike before shipping |
| A3 | Default budget 768 MiB and reserve 1024 MiB are sensible | Pattern 2 | Cap is too low/high on other GPUs; both overridable via `--gpu-workers`; revisit after more hardware data |
| A4 | Native crashes of the CUDA provider surface as exit codes < 0 or > 255 on Windows | Pattern 3 | Crash not classified as GPU failure, file fails instead of retrying; low impact |
| A5 | `HONEYCLIP_GPU` should be batch-only | Pattern 1 | User may want it global; trivial to widen later but changes standalone D-04 semantics |
| A6 | Whole-GPU delta noise is about +/-50 MiB | Measured Data | If noisier, more runs needed to claim a reduction |

## Open Questions (RESOLVED)

1. **If the options do not beat the measurement noise, what does GPU-07 accept?** RESOLVED: D-07 (measure; ship only if parity holds; "no measurable change" is an acceptable recorded result; arena shrinkage deferred).
   - Known: before is roughly 260-350 MiB, much of it likely fixed CUDA context cost.
   - Unclear: how much `kSameAsRequested` + workspace clamp saves on YuNet.
   - Recommendation: run the spike first (Wave 0 / plan 1). If the gain is under the noise band, ship the options only if parity holds and record "no measurable change" honestly, or ask the user whether to accept `gpu_mem_limit` plus arena shrinkage RunOptions as a follow-up.
2. **Names for the cap override.** Recommend `--gpu-workers N` and `HONEYCLIP_GPU_WORKERS`; RESOLVED: D-03 (user accepted `--gpu-workers N` / `HONEYCLIP_GPU_WORKERS`, 0 = all CPU, no template key).
3. **Should `HONEYCLIP_GPU` apply to standalone commands?** Recommend no (A5). RESOLVED: D-02 (batch only).
4. **Count in-process `auto` recoveries as "fell back"?** Recommend yes, reported as a separate number from retried-on-CPU files. RESOLVED: D-06.

## Phase 29 Overlap (avoid conflicts)

Phase 29 will edit the same files. Keep Phase 28's footprint small and mechanical:

| File:lines | Phase 28 touches | Phase 29 will touch |
|------------|------------------|---------------------|
| `faces.nim:612-620` (open detector) | marker on the `BackendUnavailable` error only | add ArcFace embedder open, fallback notice |
| `faces.nim:623` (cache key via `toCacheArgs`, :521-530) | none | add ArcFace on/off to the key, bump cache version |
| `faces.nim:704-736` (detect + recover loop, `release(q, idx)`) | none | embed before `release`, TRACK-03 embedder CPU fallback |
| `faces.nim:771-772` (`fatalMsg` error) | marker on the message only | none expected |
| `detector.nim:203-236` `recoverFromFailure`, `openFaceDetectorWith` | emit `GpuFallbackMarker` line (or expose a `fellBack` getter used by faces/engage) | likely reuse for the embedder |
| `onnx.nim:301-312` `appendCuda` | option table + parameter | none (embedder inherits) |
| `embeddings.nim` (swallows exceptions, own `OrtEnv`, :44) | none | owns the rewrite |

To make this safe, put the marker constants and a tiny `gpuFailureMessage(msg): string` helper in `backend.nim`/`detector.nim`, so the `faces.nim` diff is two one-line call-site changes.

## Sources

### Primary (HIGH confidence)
- Local code read at the cited file:line (src/cmds/batch.nim, src/batch/{runner,exec,templates,validate,progress}.nim, src/ml/{backend,detector,onnx,yunet}.nim, src/analyze/faces.nim, src/cmds/engagement.nim, src/log.nim, tests/ml/*, honeyclip.nimble)
- Pinned header `build/include/onnxruntime/onnxruntime_c_api.h` and `onnxruntime_run_options_config_keys.h:19-27` (arena shrinkage key `memory.enable_memory_arena_shrinkage`, value format `"gpu:0"`)
- Local measurement 2026-12-15 (method and numbers above)
- ONNX Runtime CUDA EP docs: https://onnxruntime.ai/docs/execution-providers/CUDA-ExecutionProvider.html (fetched this session: `gpu_mem_limit`, `arena_extend_strategy`, `cudnn_conv_use_max_workspace`, `cudnn_conv_algo_search`)

### Secondary (MEDIUM confidence)
- `.planning/research/{SUMMARY,STACK,PITFALLS,ARCHITECTURE}.md` (milestone research; the "~1.2 GB per session" figure is contradicted by measurement)

### Tertiary (LOW confidence)
- Option effect sizes on YuNet (A1) and acceptance of exact value strings in 1.30.1 (A2) until the spike runs.

## Metadata

**Confidence breakdown:**
- Standard stack: HIGH (no new dependencies; probe pattern already in tree)
- Architecture: HIGH (call paths read; only engage uses the GPU in batch)
- Pitfalls: MEDIUM-HIGH (env and WDDM findings reproduced locally)
- ORT option effect: LOW until measured

**Research date:** 2026-12-15
**Valid until:** 2027-01-14 (ORT pinned at 1.30.1; code churn from Phases 29-30 may move line numbers)
