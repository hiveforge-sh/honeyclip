# Phase 25: Batch and Brand Repair - Research

**Researched:** 2026-12-11
**Domain:** Nim CLI (honeyclip) - `honeyclip batch` subprocess orchestration, TOML templates, FFmpeg brand post-processing, whisper captions
**Confidence:** HIGH on code facts (read and run against `honeyclip.exe` on this machine); MEDIUM on the FFmpeg graph and thread-pool design (not compiled in the real tree)

<user_constraints>
## User Constraints (from CONTEXT.md)

### Locked Decisions

**Where brand is applied**
- **D-01:** Watermark and intro/outro are **batch-only**. Batch applies them after each file's edit subprocess succeeds, using the existing `applyWatermark` / `applyIntroOutro` code in `src/batch/runner.nim` and `src/brand/watermark.nim` / `src/brand/concat.nim`. `toArgs()` must stop emitting `--watermark*`, `--intro`, `--outro` and `--caption-*` to the edit subprocess.
- **D-02:** Missing brand files (logo, intro, outro, caption font) are detected when the template loads, and batch **refuses to start** with a clear message naming the field and path, before any file is processed.
- **D-03:** Order when both are set: **watermark the edited main clip only**, then join intro + clip + outro. Intro and outro are not watermarked.
- **D-04:** If intro/outro resolution, frame rate, pixel format or audio layout differ from the main clip, **re-encode the intro/outro to match the main clip** so the join always produces a valid file. Never fail or produce a broken file because of a mismatch.
- **D-05:** `[brand.watermark]`, `[brand.introOutro]` and `[brand.captionStyle]` table headers must load (generalise the Phase 24 `flattenPostSubtables` approach in `src/batch/templates.nim` to `brand.*`). The inline form `[brand]` + `watermark = { ... }` keeps working.

**Captions in batch**
- **D-06:** When a caption style is enabled, batch **transcribes each file with whisper and burns captions** in the brand style. Pipeline order per file: edit -> captions -> watermark -> intro/outro join.
- **D-07:** Captions need an explicit **`enabled = true`** in `[brand.captionStyle]`, the same as watermark. A style block without it does nothing, so editing a template never triggers slow transcription by surprise.
- **D-08:** **One shared caption preset list** used by both batch templates and `honeyclip caption --style`, including `tiktok`. Wire `src/brand/styles.nim` (currently imported only by tests) and the caption command's presets (`src/cmds/caption.nim`) to the same source, with no duplicate definitions.
- **D-09:** If captions are enabled and whisper or its model is unavailable, batch **refuses to start** (same up-front check as D-02). A transcription failure on one file fails that file only.

**Template fields**
- **D-10:** `noFaces` and `noTranscript` **are made to work**: when engage filtering runs, they skip face or transcript analysis. If set without `engage`, print a warning that they have no effect.
- **D-11:** **Validate the whole template up front** when batch starts. Check: export format names; action syntax; engage value; margin; brand paths; whisper when captions are on. List every problem by field name, and stop before any file runs.
- **D-12:** **Accept both old and correct syntax**: `cut()`/`cut`, `nil()`/`nil`, `engage = 50` or `"50"` (emitted as `--engage=50`), and outputFormat `"mp4"` meaning the normal video output. Print a one-line notice suggesting the correct form for old syntax. Existing templates keep working. Fix the unit test at `tests/unit.nim:3871-3885` that asserts the invalid `cut()` form is emitted.
- **D-13:** Add **`honeyclip batch --check`**. It loads and validates the template (fields, brand files, whisper if captions are on), prints the plan for the folder (files, output paths, steps per file, post targets if any), and exits without processing. Exit 0 if valid, 2 if not.
- **D-14:** Fix the output extension mapping so NLE export formats get their real extension (`premiere` -> `.xml`, and so on, matching `src/edit.nim`), never `.premiere` (audit W5).

**Robustness, failures and resume**
- **D-15:** **Quote the subprocess command correctly** (exe path, input, output, and any template-provided values), so folders and an exe path containing spaces work. Prefer passing an argument list over building a shell string, if Nim's process API allows it on all platforms.
- **D-16:** A failed file shows the **real error** from the edit subprocess, not a blank line swallowed by progress-bar carriage returns.
- **D-17:** **`--resume` retries failed files** as well as unfinished ones, and skips completed ones. No separate retry flag.
- **D-18:** A batch where any file fails **exits 1**, and one where all succeed exits 0. The run ends with a summary listing each failed file and its real error. Post-processing failures (watermark, captions, join) count as file failures and are no longer discarded.
- **D-19:** With `--post` and some failures: **post the successes** (after the single confirmation), list the failures, exit 1. A later `--resume --post` never re-posts. The post log already blocks duplicates, so a resume may consider all completed outputs and rely on the log to skip anything already posted (audit W1).
- **D-20:** Progress is **one overall line**: files done of total, percentage, elapsed time and ETA, plus a result line for each file as it finishes. Use or replace the unused `startBatch` / `batchSummary` in `src/util/bar.nim`. Output must stay readable when redirected to a log (no carriage-return spam when not a TTY).

### Claude's Discretion
- How the up-front validator is structured. Reuse the edit parser's own validation where possible, so batch and the editor cannot drift apart again.
- Whether brand steps run inside the worker or as a post-step per file. Correct ordering (D-06) and parallel safety are what matter.
- The exact `--check` output layout.
- Exactly how D-04 re-encoding is done (filter graph versus pre-normalising the clips).

### Deferred Ideas (OUT OF SCOPE)
- `--watermark`, `--intro` and `--outro` flags on single-file `honeyclip <file>` edit runs (user chose batch-only for now).
- Per-worker live progress lines (user chose one overall line).
</user_constraints>

<phase_requirements>
## Phase Requirements

| ID | Description | Research Support |
|----|-------------|------------------|
| BATCH-01 | TOML template defining processing settings | Field-to-flag map (Section "Template Field Map"); `toArgs` rewrite; validator; `--check`; field defaults are NOT honoured by toml_serialization |
| BATCH-02 | Process a folder with one command | Argv-list subprocess (no shell), spaces-safe; real-error capture; engage pre-step; exit codes |
| BATCH-03 | Progress (file X/N, percentage, ETA) | `BatchProgress` formatter + lock-protected per-file update; non-TTY rule; `cpuTime()` is wrong for wall time |
| BATCH-04 | Resume failed jobs without redoing completed ones | `pendingFiles` change, drop stale failure entries, verify output exists, `--resume --post` via recomputed output paths |
| BATCH-05 | Parallel workers (already works, must keep working) | `--jobs` currently only sizes chunks; malebolgia pool is fixed at 8; keep behaviour, honour `-j` exactly |
| BRAND-01 | Logo watermark with position | Existing `buildWatermarkFilter` ignores `scale`, defaults make opacity 0 (invisible); `.tmp` temp name breaks ffmpeg muxer |
| BRAND-02 | Intro/outro prepend/append | `-c copy` concat demuxer cannot join mismatched clips; recommended concat-filter graph with per-input normalisation |
| BRAND-03 | Caption styling presets | Presets already live in `render/captions.getPreset` (incl. `tiktok`); `extractTranscript` is broken against this FFmpeg's whisper output (blocker); caption burn works |
| BRAND-04 | Brand applies consistently across batch | Pipeline order, `enabled` flags, `[brand.*]` loading, up-front brand validation |
</phase_requirements>

## Summary

The audit named four batch blockers, but running the real binary shows more root causes than the audit lists. (1) `toArgs()` emits flags the editor rejects, as the audit says. (2) Even the "correct" `--engage=N` form breaks inside the editor: `src/main.nim:495-502` handles `--engage` and then falls through to `case expecting: of "": args.input = key`, so `--engage=50` overwrites the input path ("Option/Input file doesn't exist: --engage=50"). The batch argv puts the input first, so every engage template fails. (3) The editor's `--engage` does not compute anything: `src/edit.nim:27-58` only *loads* a pre-existing `<input>.engage.json`. `--no-faces` / `--no-transcript` are options of the separate `honeyclip engage` subcommand (`src/cmds/engagement.nim:182-185`), not of the editor. So D-10 means "batch runs `honeyclip engage` as a pre-step". (4) Captions need a working transcript, but `extractTranscript` (`src/transcript/extract.nim:112-143`) parses whisper.cpp-CLI JSON (`transcription` key) while the in-tree FFmpeg whisper filter emits NDJSON lines `{"start":ms,"end":ms,"text":...}`. `honeyclip transcript` crashes with `JsonParsingError ... EOF expected` on this machine. That parser must be fixed first or D-06 cannot work. (5) The watermark and concat steps would fail even if reached: temp files are named `*.tmp`, which gives ffmpeg no muxer ("Error initializing the muxer"), `buildWatermarkFilter` ignores `scale`, and TOML defaults are not applied so `opacity` is 0.0 (invisible watermark).

The fix is a bounded refactor of `src/batch/*`, `src/brand/*`, a small `main.nim` fix, a `log.nim` seam, an NDJSON parser fix in `extract.nim`, and new tests. No new packages are needed: everything uses std/osproc, std/locks, malebolgia and toml_serialization already in the tree, plus FFmpeg/ffprobe that honeyclip already locates through `src/util/exe.nim`.

**Primary recommendation:** Add `src/batch/{validate,exec,progress}.nim`, rewrite `toArgs` to emit only editor-valid argv (`--edit`, `--margin`, `--when-silent/normal`, `--engage=N`, `-ex <nle-name>` only for NLE formats), run `engage` / `transcript` / `caption burn` / ffmpeg as argv-list subprocesses (`startProcess`, no shell, `--progress none -q`), run brand steps sequentially per file inside the worker, and keep `malebolgia` with `workers` pulling from an atomic index so progress/checkpoint are updated per file.

## Architectural Responsibility Map

| Capability | Primary Tier | Secondary Tier | Rationale |
|------------|-------------|----------------|-----------|
| Template load/validate/defaults | `src/batch/templates.nim` + new `validate.nim` (in the batch process) | `src/main.nim` parsers (shared) | Must run before any worker starts; reuse editor parsers via a raising `error` seam |
| Edit | `honeyclip <file>` subprocess (editor) | - | Editor is the only place that understands `--edit`, actions, margin, export |
| Engage data | `honeyclip engage` subprocess (pre-step) | editor loads `.engage.json` | Editor cannot compute engagement |
| Transcription | `honeyclip transcript` subprocess | whisper filter inside the same exe | Process isolation avoids the shared `whisper_output_<pid>.json` temp file race in threads |
| Caption burn | `honeyclip caption burn` subprocess | ffmpeg `ass` filter | Already works; presets from `render/captions.getPreset` |
| Watermark / join | ffmpeg subprocess driven by batch worker | `initMediaInfo` for probing | Needs per-file probing of the edited clip |
| Progress / checkpoint / exit code | batch main thread + lock-protected sink | `src/cmds/batch.nim` | Single writer discipline for stdout and checkpoint JSON |
| Posting handoff | `src/social/batchpost.nim` (unchanged) | post log dedup | Batch only supplies output paths |

## Standard Stack

### Core (all already in the tree; no new dependencies)
| Library | Version | Purpose | Why Standard |
|---------|---------|---------|--------------|
| Nim std/osproc | Nim 2.2.2 `[VERIFIED: nim --version]` | `startProcess(exe, args=[...])` argv-list launch | `buildCommandLine` applies `quoteShell` per arg `[VERIFIED: .choosenim/toolchains/nim-2.2.2/lib/pure/osproc.nim:581-585]` |
| malebolgia | 1.3.2 `[VERIFIED: ~/.nimble/pkgs2/malebolgia-1.3.2-...]` | Parallel workers (`ThreadPoolSize` = 8 compile-time, `FixedChanSize` 16) | Already used by `runBatch` |
| toml_serialization | in tree | Template decode | Strict: unknown keys are errors; field defaults NOT honoured (verified below) |
| std/locks, std/atomics | Nim 2.2.2 | Lock-protected progress sink, atomic work index | Needed for per-file progress |
| FFmpeg 9.0 (gyan full build on PATH) | 9.0 `[VERIFIED: ffmpeg -version]` | overlay, ass, concat, whisper filters | `src/util/exe.nim` `ffmpegBin()` resolves it |

### Alternatives Considered
| Instead of | Could Use | Tradeoff |
|------------|-----------|----------|
| concat filter graph (recommended) | pre-normalise intro/outro to temp files then concat demuxer `-c copy` | Needs the main clip's exact codec params to match; extra temp files; copy-concat of independently encoded segments is fragile |
| keep chunked `awaitAll` | custom thread pool | Chunk loop gives only chunk-level progress; ignoring `-j` precision |
| `honeyclip transcript` + `caption burn` subprocesses | in-process `extractTranscript` in workers | `extractTranscript` writes `tempDir/whisper_output_<getCurrentProcessId()>.json` (`extract.nim:11`), so threads collide; subprocess = unique pid |

**Installation:** none. **Package Legitimacy Audit:** no external packages are added, so slopcheck was not run. `[VERIFIED: codebase]`

## Architecture Patterns

### Per-file pipeline (inside one worker)

```
template.toml --load--> flatten [post.*]/[brand.*] --decode--> BatchTemplate
   --applyDefaults(scale 0.1, opacity 1.0, offset 10)--> validateAll()  (main thread, before any worker)
        | problems -> list by field, exit 2 (--check or run)
        v
discover files -> checkpoint (resume: pending = not completed, output exists) -> workers N
   per file (worker):
     [engage?] honeyclip engage <in> [--no-faces] [--no-transcript] -q   (skip if .engage.json newer than input)
     honeyclip <in> --edit.. --margin.. --when-*.. [--engage=N] [-ex nle] -o <out> --no-open --progress none -q
        fail -> BatchResult(error = last "Error!" line)
     [captions?] honeyclip transcript <out> <model> --single-speaker --no-backup -o <tmpdir>
                 honeyclip caption burn -i <out> -t <tmpdir>/<stem>.json -o <tmp> --style .. ; replace <out>
     [watermark?] ffmpeg overlay on main only ; replace <out>
     [intro/outro?] ffmpeg concat-filter with per-input normalisation ; replace <out>
     progress.fileDone(lock)  -> prints result line + [done/total pct elapsed ETA]
   main: after each chunk (or each file under lock) save checkpoint
exit: any failed -> summary of failures, post successes (if --post, one confirmation), exit 1
```

### Recommended structure
```
src/batch/templates.nim   # flatten brand.* + post.*, decode, applyDefaults, toArgs (editor-valid only)
src/batch/validate.nim    # NEW: validateAll(tmpl, ctx) -> seq[Problem{field,msg}]; outputExt mapping
src/batch/exec.nim        # NEW: runCaptured(exe,args), errorTail(output), ffmpeg step builders
src/batch/progress.nim    # NEW: formatBatchStatus, BatchProgress (Lock), isatty handling
src/batch/runner.nim      # processOneFile pipeline, runBatch -> BatchReport
src/batch/checkpoint.nim  # pendingFiles retries failures
src/cmds/batch.nim        # --check, exit codes, resume+post wiring
src/exportkinds.nim       # NEW: shared (kind, ext) table + known list, used by edit.nim and validate.nim
src/util/editparse.nim    # NEW: parseActions/parseMargin moved out of main.nim (importable)
```

### Pattern 1: Raising `error` seam so batch reuses the editor's own parsers (D-11)
**What:** `error` in `src/log.nim:173` ends in `quit(1)`, so any parser that calls it (`parseActions`, `parseMargin`, `parseTime`, `parseEngageValue`, palet parser) would kill the batch process. `parseActions` and `parseMargin` also live in `src/main.nim:165,298`, which cannot be imported.
**Fix:** move those two procs into an importable module, and add to `log.nim`:
```nim
type HoneyclipError* = object of CatchableError
var errorRaises* = false          # set true only on the main thread during validation
proc error*(msg: string) {.noreturn.} =
  if errorRaises: raise newException(HoneyclipError, msg)
  # ... existing body unchanged
```
Validator wraps each call: `errorRaises = true; try: discard parseActions(v) except HoneyclipError as e: problems.add(("whenSilent", e.msg)); finally: errorRaises = false`. `parseActions` has an outer `except Exception as e: error &"Error parsing actions..."`, which re-wraps the message; acceptable, or narrow it to `ValueError`. `[ASSUMED]` compiles cleanly (effects of `raises` on callers annotated `{.raises:[].}`); compile-check first.
**Not reusable without extra work:** the `--edit` expression is only fully checked at run time with a container (`src/palet/edit.nim:213+`, `Unknown function` at `:428`). Validate syntax via the palet lexer/parser in raising mode and check the head symbol against the evaluator's list (`or and xor not audio motion subtitle regex word score face_count is_hook speaking_rate none all all/e`, `src/palet/edit.nim:243-422`); extract that list to a const so it cannot drift. Runtime failures still surface via D-16.

### Pattern 2: Argv-list subprocess with captured output (D-15, D-16)
```nim
# Source: Nim 2.2.2 osproc.nim:581 (buildCommandLine quotes every arg with quoteShell)
import std/[osproc, streams, strutils]
proc runCaptured*(exe: string, args: seq[string], workDir = ""): tuple[output: string, code: int] =
  # No poEvalCommand, no poUsePath: exe is an absolute path, nothing goes through cmd.exe.
  var p = startProcess(exe, workingDir = workDir, args = args, options = {poStdErrToStdOut})
  p.inputStream.close()                 # child must never wait on stdin
  result.output = p.outputStream.readAll()
  result.code = p.waitForExit()
  p.close()

proc errorTail*(output: string): string =
  ## Split on BOTH \r and \n; prefer the last "Error!" line; else last 5 non-empty lines.
  var lines: seq[string]
  for raw in output.replace('\r', '\n').splitLines():
    let l = raw.strip()
    if l.len > 0 and not l.startsWith("frame=") and not l.startsWith("size="): lines.add l
  for i in countdown(lines.high, 0):
    if lines[i].startsWith("Error!"): return lines[i]
  lines[max(0, lines.len - 5) .. ^1].join(" | ")
```
Pass `--progress none -q` to the editor, `-q` to `engage`, and `-hide_banner -loglevel error -nostdin -y` to ffmpeg. Verified on this build: with `--progress none` a bad action still prints `<80 spaces>\rError! Invalid action: cut()` (the `conwrite("")` blank line is what swallowed the message), and `-q`/`--progress none` do not change that. `[VERIFIED: ran honeyclip.exe]`. Exe is `getAppFilename()` (absolute, never CWD; matches `src/util/exe.nim` policy).

### Pattern 3: Per-file progress with ETA (D-20)
```nim
type BatchProgress = object            # allocated with createShared; passed as ptr to workers
  lock: Lock
  total, done, failed: int
  startedAt: float                    # epochTime()
  tty: bool                           # isatty(stdout)
proc formatBatchStatus*(done, total, failed: int, elapsed: float): string =
  let pct = if total == 0: 100 else: done * 100 div total
  let eta = if done == 0: "--:--" else: fmtDur(elapsed / done.float * (total - done).float)
  &"[batch] {done}/{total} {pct}% elapsed {fmtDur(elapsed)} ETA {eta}" & (if failed > 0: &" ({failed} failed)" else: "")
```
`fileDone(sink, name, ok, secs, errText)` takes the lock, increments counters, prints the result line prefixed by the status snapshot. Non-TTY: plain `echo` lines, never `\r`. TTY: optional trailing in-place status line (clear it before printing a result line). Make `formatBatchStatus` pure so it is unit-testable. Use `epochTime()` for wall time: the current `durationMs` uses `cpuTime()` (`runner.nim:~160`), which measures this process's CPU, not the subprocess wall time, so it reports ~0.
`src/util/bar.nim` `startBatch`/`batchSummary` wrap the single-operation threaded `Bar` (CR redraw thread, 16 ms loop); not suitable. Replace them (delete both, add the new module) and update any importer (grep shows none outside the file).

### Pattern 4: Workers honour `--jobs` and report per file
Today `workers` only sets `chunkSize = max(1, workers*2)` (`runner.nim` chunk loop), so `-j 1` actually runs 2 at once, and malebolgia's pool is a compile-time 8 (`ThreadPoolSize`). Replace with: `for w in 0 ..< workers: m.spawn workerLoop(ctx)` where `workerLoop` does `let i = ctx.next.fetchAdd(1); if i >= n: break` and writes `results[i]`-equivalent through the shared sink. Keep `awaitAll`. If `workers > 8` the extra spawns run inline on the main thread after earlier loops finish, which still terminates. Save the checkpoint under the same lock after every file (better granularity than per chunk). `[ASSUMED]` ORC/`gcsafe` acceptance of a `ptr` shared object holding a `Lock` plus ints; compile-check early. Fallback: keep chunks, set `chunkSize = workers`, print per-file lines at chunk end.

### Anti-Patterns to Avoid
- **`execCmdEx(string)` with `join(" ")`** (`runner.nim:~165`, `:55`, `:96`): `poEvalCommand` path; any space breaks it (B2). Use `runCaptured`.
- **`randomize()`/`rand()` in workers** (`runner.nim:49,84`, `concat.nim:19`, `render/captions.nim prepareCaptionFilter`): the global `Rand` state is shared across threads and seeded by time, so collisions are possible. Use `std/tempfiles.createTempDir/genTempPath` plus a per-file work dir.
- **Temp output named `<out>.wm_123.tmp`**: ffmpeg picks the muxer from the extension, so it fails (`Error initializing the muxer for ...tmp` `[VERIFIED: ran ffmpeg]`). Name temps `<stem>.brand<N><ext>` in the same directory so rename is same-volume.
- **Silently skipping brand steps** (`applyWatermark` returns `true` when ffmpeg or the logo is missing; results are `discard`ed at `runner.nim:~176`): every brand failure is a file failure (D-18) and missing tools/files are refused up front (D-02).

## Template Field Map (exact accepted syntax, verified by running the editor)

| BatchTemplate field | Becomes | Accepted values | Notes |
|---|---|---|---|
| `edit` | `--edit <v>` | palet expression: `audio`, `audio:threshold=0.05`, `none`, `motion`, `word:...`, `(or ...)` | `none` keeps everything. A threshold that cuts everything fails at run time: `Error! Timeline is empty, nothing to do.` |
| `margin` | `--margin <v>` (`main.nim:165`) | `0.2s`, `5` (frames), `1sec`, `0.5secs`, `2min`, `0.2s,0.5s` | `200ms` and `0.2` are REJECTED (units s/sec/secs/second(s)/min(s)/minute(s)/hour; bare number must be an integer) `[VERIFIED: ran]`. Reuse `parseMargin` |
| `whenSilent` / `whenNormal` | `--when-silent/--when-normal <v>` (`main.nim:298-330`) | `nil`, `cut`, `speed:N`, `varispeed:N`, `volume:N`, comma-combined (`cut,speed:2`) | `cut()`/`nil()` rejected (`Invalid action: cut()`); D-12 maps `cut()`->`cut`, `nil()`->`nil` (strip a trailing `()`); other values pass through unchanged |
| `engage` | `--engage=<v>` | number (`50`) or preset in `Presets` (`viral podcast tutorial interview tiktok youtube instagram`, `src/analyze/presets.nim:17-65`) | `--engage 50` form is wrong (50 becomes the input). Must emit `=`. Unknown preset: `Error! Unknown engagement preset` |
| `noFaces` / `noTranscript` | flags on the **`engage` pre-step**, never on the editor | bool | If `engage == ""` print the "no effect" warning (D-10). `--no-transcript` also removes the whisper-model requirement |
| `outputFormat` | video container -> output extension only; NLE name -> `-ex <name>` + real extension | video: `mp4 mov mkv avi m4v ...`; NLE kinds below | `"mp4"` must NOT emit `-ex` (`Error! Unknown export format: mp4` is raised only AFTER processing, `edit.nim:357`). `webm` can fail at run time on 44.1 kHz audio (opus allows 48000 24000 16000 12000 8000) |
| `outputSuffix`, `outputDir` | output path | any | If result path equals the input path the editor would overwrite its source; validate `outputPath != input` |

NLE export kinds and the extension `setOutput` assigns (`src/edit.nim:136-166`): `premiere`/`resolve-fcp7` -> `.xml`; `final-cut-pro`/`resolve` -> `.fcpxml`; `shotcut` -> `.mlt`; `kdenlive` -> `.kdenlive`; `v1` -> `.v1` (or `.json` if the given ext is `.json`); `v2` -> `.v2`; `v3` -> `.v3`. An optional `:name=...,version=...` suffix is parsed by `parseExportString` (`edit.nim:59`). `default` and `clip-sequence` are valid editor values but `clip-sequence` writes `x-0.mp4`, `x-1.mp4` (multiple files, verified), so exclude it from batch. Verified runs: `-ex premiere -o a.xml`, `-ex resolve -o a.fcpxml`, `-ex final-cut-pro:version=10`, `-ex kdenlive`, `-ex shotcut`, `-ex v3`, `-ex resolve-fcp7` all rc=0.
Put the `(kind, ext)` table in a new `src/exportkinds.nim`; make `setOutput` exported or add a unit test that asserts the table equals `setOutput` for every kind (anti-drift for W5). Brand/caption steps require a video output; if `outputFormat` is an NLE kind and any brand step is enabled, report a validation problem.

`toArgs()` after the change emits only: `--edit`, `--margin`, `--when-silent`, `--when-normal`, `--engage=N`, `-ex <nle>`; the batch runner appends `-o <out> --no-open --progress none -q` and passes the input as the **last** positional (defensive against the engage input-clobber, though the main.nim fix below is still required for `--engage` alone).

### Required `src/main.nim` fix
In `main.nim:494-501` the `--engage` branch must not fall into `case expecting: of "": args.input = key`. Smallest change: restructure to `if key == "--engage" or key.startsWith("--engage="): ... ; continue` inside the `for` loop (verify `continue` placement vs the `else:` branch) or guard the `case expecting` with `if not (key == "--engage" or key.startsWith("--engage=")):`. `[VERIFIED: ran]` `honeyclip t.mp4 --engage=50` fails; `honeyclip --engage=50 t.mp4` works only because input comes last.

## The engage pre-step (D-10)

`honeyclip engage <input> [--no-faces] [--no-transcript] -q` writes `<dir>/<stem>.engage.json` next to the input (`engagement.nim:226-228`, same path the editor reads). Behaviour on this machine:
- `engage resources/testsrc.mkv --no-faces --no-transcript` -> `Created: k.engage.json` `[VERIFIED: ran]`.
- `engage resources/testsrc.mp4 ...` fails: `Error! Could not allocate read buffer` (`src/analyze/audio.nim:67`), a pre-existing bug unrelated to this phase. So E2E for the pre-step should use `testsrc.mkv` (or a muxed speech clip), and E2E for `--engage=N` in the editor should pre-seed a fixture `.engage.json` (`{"segments":[{"start_ms":0,"end_ms":2000,"score":80.0},{"start_ms":2000,"end_ms":4000,"score":10.0}]}` works with the editor `[VERIFIED: ran]`).
- Without `--no-transcript`, engage needs a whisper model (`findWhisperModel()` -> `~/.cache/whisper/*.bin`; this machine has `ggml-base.en.bin`) and the transcript parser fix below. Up-front rule: `engage` set and `noTranscript` false -> require whisper (same check as D-09).
- Reuse an existing `.engage.json` if its mtime is newer than the input (avoid re-transcribing on resume). It is written into the input folder, which must be writable; document it. Remove the `validateTemplate` warning "Both 'edit' and 'engage' are set ... may conflict" because the editor intentionally ANDs them (`edit.nim:277-286`).
- Engage face detection is stubbed on Windows (project CLAUDE.md); `--no-faces` is the safe path in tests.

## Captions in batch (D-06..D-09)

**Blocker found:** `extractTranscript` expects `jsonData["transcription"]` (`transcript/extract.nim:119`), but the FFmpeg whisper filter with `format=json` writes NDJSON `{"start":260,"end":350,"text":"Hello"}` per line `[VERIFIED: honeyclip whisper sp.mp4 <model> --format json --split-words]`. `honeyclip transcript sp-like.mp4 --single-speaker` aborts with `parsejson.nim(518) ... input(2, 1) Error: EOF expected [JsonParsingError]` `[VERIFIED: ran on k.mkv and c.mp3]`. This also affects `engage` (with transcript) and `caption`. First task of the phase: make `extractTranscript` accept both shapes: try whole-document parse and read `transcription` (legacy); otherwise parse each non-empty line and use `start`/`end`/`text` (ms), with a fixed default confidence (NDJSON has none). Add a unit test with a recorded NDJSON fixture.
Note timestamps: an mp3 input gave nonsense offsets (32 s start on a 6.6 s file); a muxed mp4 gave correct ones (`260 ms ...`). Use video fixtures for captions.

**Availability check (D-09), no process needed:** `avfilter_get_by_name("whisper") != nil` (`ffmpeg` import as in `cmds/whisper.nim:110`) and `findWhisperModel() != ""` (`util/fun.nim:15`). Note `findWhisperModel` uses `getHomeDir()`; the Phase 24 E2E harness points HOME/USERPROFILE at a temp dir (`tests/social_e2e/mocks.py:227-229`), so caption E2E must run with the real home (and `skipUnless` model exists).

**Invocation (per file, subprocesses, no shared temp files):**
1. `honeyclip transcript <edited> <model> --single-speaker --no-backup -o <workdir>` writes `<workdir>/<stem>.{srt,vtt,json}` (`cmds/transcript.nim:262-277`); `--single-speaker` avoids the pyannote check. `-o` is a directory.
2. `honeyclip caption burn -i <edited> -t <workdir>/<stem>.json -o <tmp.ext> --style <preset> [--font F] [--fontsize N] [--color #hex] [--position bottom|center|top] [--outline] [--shadow] [--box]`. `caption burn` on a bare video errors ("Input video transcript extraction not supported", `caption.nim:122`), so the `-t` JSON is mandatory. `[VERIFIED: ran]` caption burn with `--style traditional|modern|tiktok` on a muxed clip returned rc=0 and produced output (ffmpeg `ass` filter present).
3. Replace the edited output with the burned file; delete `<workdir>`.

**Template `outline`/`shadow`/`backgroundBox` booleans** default to false (unset is indistinguishable), so only emit `--outline`/`--shadow`/`--box` when true and never `--no-outline`. `fontSize` 0 and empty strings mean "preset default".

**D-08 merge plan:** There is only one preset source already: `getPreset` in `src/render/captions.nim:85-137` defines `traditional` and `modern`/`tiktok` (tiktok is an alias of modern, identical output verified by equal file sizes). `src/brand/styles.nim` and `src/cmds/caption.nim` both call `getPreset`; nothing is duplicated. What is missing: (a) `caption.nim` help text lists only `traditional, modern`; (b) `getPreset` silently falls back to `traditional` for unknown names. Add `const CaptionPresetNames* = ["traditional","modern","tiktok"]` plus `isKnownCaptionPreset` in `render/captions.nim`, make `getPreset` use it, make `caption --style bogus` an error, and have batch validation use the same const. Extend `styles.nim` `CaptionOverrides` with `outline/shadow/backgroundBox` or drop `styles.nim` (it is only imported by `tests/unit.nim:31`); recommended: keep it and wire batch to call `toCaptionStyle` only if captions are rendered in-process, otherwise leave it as the tested preset-override helper and add a test that its presets equal `caption.nim` results.

## Brand post-processing (D-01..D-05)

**Verdict: `applyWatermark`/`applyIntroOutro` do not work as-is.** Defects: `.tmp` temp extension (muxer error, verified), shell-string command, `randomize()` in threads, failures return `true`/are discarded, concat uses `-c copy`, watermark `scale` is accepted by `buildWatermarkFilter` but never used (`watermark.nim:44-82`; `buildWatermarkScaleFilter` is dead and uses deprecated `scale2ref`), concat list uses Windows backslash paths in demuxer syntax.

**Defaults:** toml_serialization does not apply Nim field defaults (`scale: float = 0.1` decodes to 0.0, `offsetX` to 0, `opacity` to 0.0; `[VERIFIED: compiled and ran a probe]`). Result today: `opacity < 1.0` is true for 0.0, so `colorchannelmixer=aa=0.0` makes the logo invisible. Add `applyBrandDefaults(var BrandConfig)` after decode: `scale<=0 -> 0.1`, `opacity<=0 -> 1.0`, offsets 0 -> 10 (document that 0 cannot be requested; acceptable, or use a sentinel). Unit-test it.

**Watermark (main clip only, D-03):** probe the edited clip width with `initMediaInfo(path)` (`src/media.nim`, in-process, already used by `social/probe.nim`), then
`-i main -i logo -filter_complex "[1:v]scale=<W*scale>:-1,format=rgba,colorchannelmixer=aa=<op>[wm];[0:v][wm]overlay=<x>:<y>:format=auto" -c:a copy <tmp><ext>`
(round the pixel width to even; keep the existing x/y expressions; omit `colorchannelmixer` when opacity is 1.0). `[VERIFIED: ran]` the overlay form works with `-c:a copy`; the earlier `.tmp` name is the only failure.

**Intro/outro join - recommendation: one concat FILTER pass, normalising every input to the main clip's properties** (D-04 satisfied for resolution, fps, pixel format, sample rate and layout; no failure on mismatch). Probe main, intro and outro with `initMediaInfo` (`v[0].width/height/avg_rate`, `a.len`, `a[0].sampleRate/channels`, `duration`).
```
# k = input index; W,H,FPS,SR,L come from the MAIN clip; L = mono if main channels==1 else stereo
[k:v:0]scale=W:H:force_original_aspect_ratio=decrease,pad=W:H:(ow-iw)/2:(oh-ih)/2,setsar=1,fps=FPS,format=yuv420p[vk];
[k:a:0]aresample=SR,aformat=sample_fmts=fltp:channel_layouts=L[ak]          # input has audio
anullsrc=r=SR:cl=L:d=<that input's duration>[ak]                              # input has NO audio
[v0][a0][v1][a1][v2][a2]concat=n=3:v=1:a=1[v][a]   ->  -map [v] -map [a]
```
Rules: include the audio branch for every input (`a=1`) when ANY of the three has audio, synthesising silence with `anullsrc` for those without; use `a=0` when none has audio. Intro/outro absent -> `n=2`. If main has no audio but intro/outro do, synthesise silence for main with its own duration. Leave codecs to the container default (mp4/mov/mkv -> libx264+aac). This re-encodes video once per brand pass. Rejected alternative: pre-normalise then `concat -f concat -c copy` (needs identical SPS/timebase, more temp files). Optional optimisation (planner discretion): captions + watermark + join can be one filter graph (single re-encode generation); recommended default stays sequential passes for isolated failures and simple tests.
`buildConcatList` / `cleanupConcatList` become unused by batch; keep or delete, but fix the `std/tempfiles` import. `validateConcatFiles` in `concat.nim` is reusable for D-02.

**D-05 flatten generalisation.** Current `flattenPostSubtables` (`templates.nim:80-130`) hard-codes the `post.` prefix and the `[post]` anchor. Parameterise it: `flattenSubtables(text, parent)` and apply for `post` then `brand`; the placed anchor is `[brand]` (append `[brand]` at the end if absent). Failure reproduced: `[brand.watermark]` -> `Unexpected field 'brand.watermark' while deserializing 'T'` `[VERIFIED: probe]`. Shapes that must load:
```toml
# A: headers
[brand.watermark]
enabled = true
imagePath = "logo.png"
position = "bottom-right"
scale = 0.15
opacity = 0.8
[brand.introOutro]
introPath = "intro.mp4"
outroPath = "outro.mp4"
[brand.captionStyle]
enabled = true            # NEW field, D-07 (add `enabled*: bool` to CaptionStyleConfig)
preset = "tiktok"

# B: inline (keeps working)
[brand]
watermark = { enabled = true, imagePath = "logo.png" }
introOutro = { introPath = "intro.mp4" }
captionStyle = { enabled = true, preset = "modern", fontSize = 64 }

# C: mixed with [post.youtube] sub-tables in one file
```
Note unknown keys are hard errors (`Unexpected field 'bogusKey'`), so the loader message already reports typos; keep that and surface it as exit 2. `CaptionStyleConfig` needs the new `enabled` field. The existing `[post]` flatten must keep passing `tests/social/t_template_post.nim`.

## Output extension fix (D-14) and output paths
`processOneFile` builds `outputExt = "." & tmpl.outputFormat` (`runner.nim:~130`), producing `.premiere`. Replace with `outputExtFor(fmt)` from `src/exportkinds.nim`. Extract the output-path computation into a pure `plannedOutput(input, tmpl, inputRoot, outputDir)` used by the runner, `--check`, and resume+post. Also: with no `outputDir` and no suffix the output equals the input (overwrite); a batch run twice with `outputDir` inside the input tree re-discovers prior outputs (`findVideoFiles` walks recursively). Validate and warn for both.

## Resume, exit codes, post (D-17..D-19)
- `pendingFiles` (`checkpoint.nim:88`) excludes failed files; change to exclude only completed paths, and treat a "completed" entry as done only if its planned output file exists. When retrying, remove the old failure entry for that path so the summary does not double count (otherwise `state.failed` grows). Recompute `totalFiles = allFiles.len`.
- `loadCheckpoint` raises on a corrupt/partial JSON file (`to(parseJson(...))`); wrap and fall back to a fresh run with a notice.
- Checkpoint stores only input paths; output paths are deterministic, so `--resume --post` recomputes `plannedOutput` for all completed inputs, filters `fileExists`, and hands them to `planBatchPosts`. The post log (`social/runner.nim:94`, `findPosted(log, fileHash, platform, account)`) already skips duplicates, so no extra state is needed.
- `runBatch` today returns only this run's results and returns `@[]` early when nothing is pending (`runner.nim` early return), so `--resume --post` would print "Nothing to post". Change the return to a `BatchReport {results, completed: seq[BatchResult], failedCount}`; keep `{.discardable.}` consistent with `24-17`.
- `cmds/batch.nim` must exit non-zero: after posting, `quit(1)` when `report.failedCount > 0` (post failures already `quit(code)`); `--check` invalid exits 2; template/usage problems exit 2 per the CLI convention (existing code uses `error` = exit 1 for these; align at least for validation). Value flags with no value (`--template`, `-o`, `-j`) are silently ignored today (`cmds/batch.nim` arg loop) and `parseInt(cArgs[i])` is unguarded; make them usage errors.
- The summary prints each failed file with its real error (`errorTail`), including brand-step failures.

## Don't Hand-Roll

| Problem | Don't Build | Use Instead | Why |
|---------|-------------|-------------|-----|
| Command-line quoting | string concatenation + `quoteShell` by hand | `startProcess(exe, args=...)` | Nim quotes each argv item (`osproc.nim:581`) |
| Temp names | `randomize()`+`rand()` | `std/tempfiles` (`createTempDir`, `genTempPath`) | Thread-safe-ish uniqueness, no shared RNG |
| Edit/margin/action/engage validation | a second grammar in `validate.nim` | the editor's own `parseActions`/`parseMargin`/`parseEngageValue` via the raising `error` seam | Prevents drift (the root cause of B1) |
| NLE extension logic | a new `case` | shared `exportkinds.nim` + anti-drift test vs `setOutput` | W5 |
| ffmpeg/ffprobe location | `findExe` / bare names | `ffmpegBin()`, `ffprobeBin()` in `src/util/exe.nim` (commit 5c404276) | Never resolves from CWD |
| Caption rendering / presets | new ASS code | `render/captions.getPreset`, `honeyclip caption burn` | Already works |
| Atomic checkpoint write | new scheme | existing `saveCheckpoint` | Already temp+rename |
| Post duplicate protection | batch-side ledger | post log `findPosted` | Already enforced by sha256 |

## Common Pitfalls

### Pitfall 1: `--engage` clobbers the input
`main.nim:495-501` falls through to `args.input = key`. Fix in `main.nim` and add an editor-level regression test; also keep input as the last argv in batch.

### Pitfall 2: Editor `--engage` needs a pre-existing `.engage.json`
Without the pre-step every engage template fails with "Engagement data required for --engage flag". Seed a fixture in E2E; E2E for the pre-step uses `testsrc.mkv` (testsrc.mp4 hits the pre-existing read-buffer bug).

### Pitfall 3: Progress/error text hides the message
The error line is preceded by ~80 spaces and `\r`; `execCmdEx`+`$output` printed as one line shows blank. Split on `\r` and `\n` before choosing the line.

### Pitfall 4: whisper transcript parser (blocker for D-06)
See Captions. Without the NDJSON fix there is no transcript and nothing to burn. Treat as Wave 0.

### Pitfall 5: HOME redirection in E2E hides the whisper model
`findWhisperModel` reads `~/.cache/whisper`. Harness sets HOME/USERPROFILE to a temp cfg. Use the real home for caption/engage-with-transcript tests and skip when the model is absent; do not copy the 148 MB model.

### Pitfall 6: Watermark invisible / wrong size by default
Defaults not applied by TOML decode (see Brand). Test the decoded default values and verify pixels in an E2E.

### Pitfall 7: ffmpeg temp name without extension
`.tmp` fails the muxer; name `<stem>.brand<N><ext>`. Replacing the output: `removeFile` then `moveFile` is non-atomic on Windows; acceptable inside a per-file work area, but never leave the original deleted after a failed move (rename the new file first to a backup name, or move to the final name only when ffmpeg succeeded).

### Pitfall 8: Shared state between workers
`Rand` globals, `getTempDir()` collisions, `whisper_output_<pid>.json` (in-process transcript), `.ass` temp names, one checkpoint writer. Use per-file work dirs, subprocess isolation and a single locked writer. `echo` from several threads can interleave: print only under the progress lock.

### Pitfall 9: Windows specifics
Paths with spaces are safe once argv lists are used; ffmpeg `-filter_complex`/`ass=filename=` paths need `escapeFilterPath` (`render/captions.nim:309`), already used by `burnCaptions`; the caption burn temp `.ass` lives in `getTempDir()` and worked on this machine. `getAppFilename()` is correct for the batch's own re-invocation. The E2E must run with a folder containing spaces (the test dir in this research used `a b` and the editor handled it). webm outputs fail for 44.1 kHz sources (opus); not a batch bug, but the real error must show.

### Pitfall 10: `--jobs` semantics
`-j 1` currently runs two files concurrently. Changing this to exact `-j` is a behaviour change that can slow runs previously running 2x; mention in the summary. `-j 0` means CPU count (`cpuinfo.countProcessors()`), which can exceed the 8-thread malebolgia pool.

## Code Examples

### Engage pre-step + editor argv (batch worker)
```nim
# Source: src/cmds/engagement.nim (engage flags), src/main.nim (editor flags); verified by running honeyclip.exe
var eng = @["engage", inputFile, "-q"]
if tmpl.noFaces: eng.add "--no-faces"
if tmpl.noTranscript: eng.add "--no-transcript"
if not engageFresh(inputFile): discard runCaptured(exePath, eng)      # check exit code; failure fails the file
let edit = tmpl.toArgs() & @["-o", outputPath, "--no-open", "--progress", "none", "-q"]
let r = runCaptured(exePath, @[inputFile] & edit)   # input first is safe once main.nim is fixed
```

### D-12 normalisation helpers (accept old and new syntax, emit a notice)
```nim
proc normaliseAction(v: string): tuple[val: string, note: string] =
  let s = v.strip()
  if s.endsWith("()"):
    let fixed = s[0 .. ^3]
    (fixed, "'" & v & "' is old syntax; use '" & fixed & "'")
  else:
    (s, "")
# engage: accept 50 or "50" (TOML int or string) and emit "--engage=" & value
# outputFormat "mp4" (and mov/mkv/avi/...) -> no -ex, extension only
```

### Watermark ffmpeg argv (no shell)
```nim
let args = @["-hide_banner","-loglevel","error","-nostdin","-y","-i",mainClip,"-i",logo,
             "-filter_complex", graph, "-c:a","copy", tmpOut]   # tmpOut keeps the container extension
let (o, code) = runCaptured(ffmpegBin(), args)
```

## State of the Art

| Old Approach | Current Approach | Impact |
|--------------|------------------|--------|
| `scale2ref` for relative logo scaling | probe width and use plain `scale=W*s:-1` | scale2ref is deprecated in recent FFmpeg; FFmpeg 9.0 here `[ASSUMED]` still has it, but avoid |
| whisper.cpp CLI JSON (`transcription`) | FFmpeg whisper filter NDJSON | `extract.nim` must parse NDJSON (FFmpeg 9.0 filter, `[VERIFIED: ran]`) |

**Deprecated/outdated in this repo:** `bar.startBatch/batchSummary` (dead), `buildWatermarkScaleFilter` (dead), `applyWatermark`/`applyIntroOutro` as written, `validateTemplate`'s `knownFormats` (lists video containers as "export formats", misses `v1/v2/v3/resolve-fcp7`).

## Assumptions Log

| # | Claim | Section | Risk if Wrong |
|---|-------|---------|---------------|
| A1 | `log.error` can raise (when `errorRaises`) without breaking callers annotated `{.raises:[].}` | Pattern 1 | Compile errors in callers; fallback: duplicate small validators sourced from shared consts |
| A2 | A `ptr` shared object with a `Lock` is accepted by malebolgia `spawn` under ORC/gcsafe | Pattern 4 | Fall back to chunk loop with `chunkSize = workers` |
| A3 | Intro/outro concat-filter with `anullsrc` silence works for inputs without audio exactly as written | Brand | Needs one ffmpeg run in Wave 1 to confirm syntax (`cl=` vs `channel_layout=`) |
| A4 | Treating offset 0 / opacity 0 / scale 0 as "unset" is acceptable to the user | Brand | User may want offset 0; alternative: `Option` fields |
| A5 | Relative brand paths keep resolving against CWD (unchanged); template-dir resolution is not added | D-02 | User may expect template-relative paths; ask or support both |
| A6 | Exit 2 for invalid template on a normal run (not just `--check`) | Resume/exit | Existing scripts may expect 1 |
| A7 | NDJSON confidence default of ~0.5 is fine for captions | Captions | Only affects `[?]` markers in SRT/VTT |

## Open Questions (RESOLVED)

1. **Relative brand paths** - RESOLVED (user, D-21): resolve relative brand paths (logo, intro, outro, caption font) against the **template file's directory**; absolute paths unchanged.
2. **`.engage.json` side effect in the input folder** - RESOLVED (user, D-22): acceptable; batch's engage pre-step writes `<input>.engage.json` beside the input, same location `honeyclip engage` uses, and the editor reads it there.
3. **Single-pass brand graph** - RESOLVED (Claude's discretion, D-23): sequential passes (captions -> watermark -> join), each a separate ffmpeg run with a real-extension temp file; single-pass is a later optimisation, not this phase.
4. **`clip-sequence`/`default` as outputFormat** - RESOLVED (D-23): `clip-sequence` rejected by batch validation (multi-file output); `default`/`mp4`/empty mean normal video output.

## Environment Availability

| Dependency | Required By | Available | Version | Fallback |
|------------|------------|-----------|---------|----------|
| honeyclip.exe (repo root) | all E2E | yes | 29.5.0, built 2026-12-11 | `nimble make` |
| Nim + MinGW gcc (choosenim) | unit tests | yes | Nim 2.2.2 | - |
| ffmpeg / ffprobe | brand steps, E2E fixtures | yes (PATH, WinGet) | 9.0 gyan full build with `ass`, `subtitles`, `whisper` filters | `HONEYCLIP_FFMPEG` |
| whisper model | captions, engage w/ transcript | yes, `~/.cache/whisper/ggml-base.en.bin` (also a `.pt` that is not usable) | base.en | tests `skipUnless` |
| `new-commentary.mp3` speech | caption fixture | yes (`resources/`) | 6.6 s speech | mux onto `testsrc.mp4` with `-shortest` to get a 2 s speech clip with correct timestamps |
| Python 3 | E2E | yes (existing harness) | - | - |
| Network / keys | none | not used | - | - |

**Missing with no fallback:** none. **Note:** `honeyclip engage` on `testsrc.mp4` and `honeyclip transcript` (any file) currently fail on this machine (read-buffer bug; NDJSON parser).

## Validation Architecture

### Test Framework
| Property | Value |
|----------|-------|
| Unit | Nim `unittest` (`tests/unit.nim` for template tests; new `tests/unit_batch.nim` mirroring `tests/unit_voice.nim`, run from `nimble test` with `--path:src`) |
| E2E | Python `unittest` in new `tests/test_batch.py` (standalone, mirrors `tests/test_voice.py`/`test_social.py`; hook into `tests/test.py` after the social block at ~line 778) |
| Config | `honeyclip.nimble` `task test` (add `unit_batch` lines for windows and posix) |
| Unit command (Windows) | `nim c -d:ssl -d:sslVersion=3-x64 -d:enable_vpx -d:enable_svtav1 -d:enable_hevc -d:enable_whisper --gcc.exe:"$HOME/.choosenim/toolchains/mingw64/bin/gcc.exe" --gcc.linkerexe:"$HOME/.choosenim/toolchains/mingw64/bin/gcc.exe" --path:src -r tests/unit_batch.nim \| tail -30` |
| E2E command | `python tests/test_batch.py` (`-k name` to filter) |
| Full suite | `nimble test` then `python tests/test.py` |

Build `honeyclip.exe` before E2E (`nim c ... --path:src src/main.nim` with the Windows flags). Tests must create their own fixtures in a temp dir that contains a space (`"in dir"`).

### Phase Requirements -> Test Map
| Req / Decision | Behavior | Type | Automated Command | File Exists? |
|----------------|----------|------|-------------------|-------------|
| BATCH-01 (SC1: edit) | `edit="audio"` and `edit="none"` produce output rc=0 | e2e | `python tests/test_batch.py -k test_field_edit` | no, Wave 0 |
| BATCH-01 (margin, D-11) | `margin="0.2s"` ok; `"200ms"` fails validation naming `margin`, exit 2 | e2e + unit | `... -k test_field_margin` / `-r tests/unit_batch.nim` | no |
| BATCH-01 (actions, D-12) | `cut`, `nil`, `cut()`, `nil()`, `speed:2`, `volume:0.8` all run; old form prints notice | e2e + unit | `... -k test_field_actions` | no |
| BATCH-01 (engage, D-10/12) | `engage=50` and `"50"` and `viral` with seeded `.engage.json`; output exists | e2e | `... -k test_field_engage` | no |
| D-10 pre-step | `engage` + `noFaces` + `noTranscript` on `testsrc.mkv` creates `.engage.json` then edits; set without engage prints warning | e2e | `... -k test_engage_prestep` | no |
| BATCH-01 (outputFormat, D-12/14) | `mp4`, `mov`; `premiere` -> `x.xml`, `resolve` -> `.fcpxml`, never `.premiere` | e2e + unit | `... -k test_field_outputformat` | no |
| unit: ext table vs `setOutput` | every kind matches | unit | `-r tests/unit_batch.nim` | no |
| BATCH-01 (outputSuffix/Dir) | suffix + dir applied; output==input rejected | e2e | `... -k test_field_output` | no |
| BRAND-01 / D-05 | `[brand.watermark]` header, inline and mixed shapes load; defaults applied (scale 0.1, opacity 1.0, offset 10) | unit | `-r tests/unit_batch.nim` | no |
| BRAND-01 (SC2) | watermark pixels present at bottom-right of output (ffmpeg crop+rawvideo check, red logo) | e2e | `... -k test_brand_watermark` | no |
| BRAND-02 / D-04 | intro/outro of different res/fps/audio (and one with no audio) join; duration ~= sum, res = main | e2e | `... -k test_brand_introoutro` | no |
| D-03 order | watermark absent in intro frame, present in main frame | e2e | `... -k test_brand_order` | no |
| BRAND-03 / D-06,07,08 | `enabled=true` + `tiktok` preset burns captions (frame differs in caption region vs no-caption run); without `enabled` nothing runs (no transcribe) | e2e (needs model; `skipUnless`) | `... -k test_brand_captions` | no |
| D-08 | preset names shared; `caption --style bogus` errors; `tiktok` accepted | unit + e2e | `-r tests/unit_batch.nim` | no |
| extract.nim NDJSON | parse legacy and NDJSON fixtures | unit | `-r tests/unit_batch.nim` (or `tests/unit.nim`) | no |
| D-02 / D-09 / D-11 | missing logo/intro/outro/font -> exit 2, message names field+path, no file processed; captions with no whisper -> refuse | e2e | `... -k test_refuse_` | no |
| D-13 | `--check` prints plan, exit 0; invalid exit 2; no outputs created | e2e | `... -k test_check` | no |
| BRAND-04 | brand applied to all files of a 2-file batch | e2e | `... -k test_brand_all_files` | no |
| BATCH-02 / D-15 | input dir and `-o` dir with spaces succeed | e2e | `... -k test_spaces` | no |
| D-15 (exe with spaces) | copy honeyclip.exe (+ dlls) into `bin dir/` and run batch | e2e | `... -k test_exe_with_spaces` | no (may need DLL copy; skip if not feasible) |
| D-16 / D-18 | corrupt file: summary lists failed file + `Error!` text (not blank), exit 1; brand-step failure counts | e2e | `... -k test_failure_reported` | no |
| BATCH-03 / D-20 | piped stdout has `N/M`, `%`, `ETA`, and no `\r`; formatter unit tests incl. done=0 | e2e + unit | `... -k test_progress` | no |
| BATCH-04 / D-17 | good+bad file; fix bad; `--resume` retries only it (completed output mtime unchanged), exit 0 | e2e | `... -k test_resume_retries` | no |
| D-19 | `--post --yes` with one failure posts successes, exit 1; `--resume --post` posts nothing new (mock YouTube from `social_e2e`) | e2e | `... -k test_post_partial` (reuse `SocialTestBase`/`MockYoutube`) | no |
| BATCH-05 | `-j 2` runs, results match `-j 1`, `-j 1` exact | e2e | `... -k test_parallel` | no |
| main.nim fix | `honeyclip t.mp4 --engage=50` accepts input first | e2e | `python tests/test.py` style or in `test_batch.py -k test_engage_flag_order` | no |
| regression | `cut()` test at `tests/unit.nim:3871-3885`, `--engage viral` at `:3899-3904`, `--no-faces` at `:3906-3913`, brand `toArgs` tests at `:4470-4520` rewritten | unit | `nimble test` | exists, must change |

### Sampling Rate
- **Per task commit:** unit run of `tests/unit_batch.nim` (and the relevant `-k` E2E).
- **Per wave merge:** `python tests/test_batch.py` + `nimble test` + `python tests/test_social.py -k batch`.
- **Phase gate:** full `nimble test` and `python tests/test.py` green before `/gsd:verify-work`.

### Wave 0 Gaps
- [ ] `tests/test_batch.py` - E2E harness (fixture builder: speech clip via `ffmpeg -i testsrc.mp4 -i new-commentary.mp3 -map 0:v -map 1:a -c:v libx264 -c:a aac -shortest`; solid-colour intro/outro via `lavfi color=...`; red logo PNG; seeded `.engage.json`; corrupt-video file)
- [ ] `tests/unit_batch.nim` + `task test` entries
- [ ] Fix `extract.nim` NDJSON parsing + fixture
- [ ] Fix `main.nim` `--engage` fall-through + `log.nim` raising seam
- [ ] Update `tests/unit.nim` batch/brand `toArgs` tests

## Security Domain

### Applicable ASVS Categories
| ASVS Category | Applies | Standard Control |
|---------------|---------|-----------------|
| V5 Input Validation | yes | Template values reach subprocesses only as argv items (no shell); validate enums (preset, position, export kind), numbers, hex colours before building ffmpeg filter strings |
| V12 Files and Resources | yes | Brand paths must be existing local files (reject URL-style inputs such as `http:`/`concat:` by requiring `fileExists` on an absolute path before passing to `-i`); outputs stay under the requested dir; refuse output==input |
| V6 Cryptography / V2 / V3 / V4 | no | Not touched (posting auth is Phase 24) |

### Known Threat Patterns
| Pattern | STRIDE | Standard Mitigation |
|---------|--------|---------------------|
| Command injection via template string reaching a shell | Tampering | `startProcess` argv list; remove all `execCmdEx(string)` in batch |
| FFmpeg filter-graph injection through `position`/`color`/`fontPath` | Tampering | Whitelist `position` (5 values), regex `#[0-9a-fA-F]{6}` for colour, numeric parse for sizes; never interpolate user text into the graph except via `escapeFilterPath` |
| ffmpeg protocol input (`-i concat:...`, `http:`) from a path field | Info disclosure | Require `fileExists`; pass absolute paths |
| Executing `ffmpeg.exe` planted in CWD | Elevation | `ffmpegBin()`/`getAppFilename()` only |
| Overwriting the source file | Tampering | Reject `outputPath == inputPath` |

## Sources

### Primary (HIGH confidence)
- Repo code read and cited by file:line: `src/batch/{templates,runner,checkpoint,discover}.nim`, `src/brand/{watermark,concat,styles}.nim`, `src/cmds/{batch,caption,engagement,transcript,whisper}.nim`, `src/main.nim`, `src/edit.nim`, `src/analyze/presets.nim`, `src/util/{exe,fun,bar}.nim`, `src/log.nim`, `src/render/captions.nim`, `src/transcript/extract.nim`, `src/social/batchpost.nim`, tests and harness files.
- Executed `honeyclip.exe` 29.5.0 and ffmpeg 9.0 on this machine (all `[VERIFIED: ran]` items).
- Nim 2.2.2 stdlib source: `osproc.nim` `buildCommandLine`, `execCmdEx` defaults (`poEvalCommand` path).
- malebolgia 1.3.2 source (`ThreadPoolSize`=8, `FixedChanSize`=16).
- Probe program compiled and run to confirm toml_serialization behaviour (defaults not applied; `[brand.watermark]` and unknown keys rejected).

### Secondary (MEDIUM)
- `.planning/v2.0-MILESTONE-AUDIT.md` B1/B2/B4/W1/W2/W5 (extended by this research with the `--engage` clobber, engage JSON dependency and transcript parser findings).

### Tertiary (LOW)
- FFmpeg filter syntax for `anullsrc`/`aformat` in the join graph, from experience (not run in this session): see A3.

## Metadata

**Confidence breakdown:**
- Standard stack: HIGH - no new packages, all tools present and exercised.
- Architecture: MEDIUM - threading/graph design reasoned and partly probed, not compiled in tree.
- Pitfalls: HIGH - each reproduced by running the real binary.

**Research date:** 2026-12-11
**Valid until:** 2027-01-10 (tree changes only through this phase and Phase 26)
