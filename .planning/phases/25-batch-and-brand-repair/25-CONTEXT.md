# Phase 25: Batch and Brand Repair - Context

**Gathered:** 2026-12-12
**Status:** Ready for planning

<domain>
## Phase Boundary

Gap closure from the v2.0 milestone audit (`.planning/v2.0-MILESTONE-AUDIT.md`, blockers B1, B2, B4 and warnings W1, W2, W5). Make `honeyclip batch` templates and brand settings work end to end:

- every template field produces a run the editor accepts;
- brand watermark, intro/outro and caption style actually reach batch output;
- batch works with paths containing spaces and shows real errors;
- progress shows percentage and ETA;
- resume retries failures, and failures exit non-zero.

Requirements: BATCH-01..04, BRAND-01..04. BATCH-05 (parallel workers) already works and must keep working.

Not in scope: new brand capabilities on single-file edit runs, Phase 26 GPU/memory work, and anything in `post` beyond how batch hands outputs to it.

</domain>

<decisions>
## Implementation Decisions

### Where brand is applied
- **D-01:** Watermark and intro/outro are **batch-only**. Batch applies them after each file's edit subprocess succeeds, using the existing `applyWatermark` / `applyIntroOutro` code in `src/batch/runner.nim` and `src/brand/watermark.nim` / `src/brand/concat.nim`. `toArgs()` must stop emitting `--watermark*`, `--intro`, `--outro` and `--caption-*` to the edit subprocess.
- **D-02:** Missing brand files (logo, intro, outro, caption font) are detected when the template loads, and batch **refuses to start** with a clear message naming the field and path, before any file is processed.
- **D-03:** Order when both are set: **watermark the edited main clip only**, then join intro + clip + outro. Intro and outro are not watermarked.
- **D-04:** If intro/outro resolution, frame rate, pixel format or audio layout differ from the main clip, **re-encode the intro/outro to match the main clip** so the join always produces a valid file. Never fail or produce a broken file because of a mismatch.
- **D-05:** `[brand.watermark]`, `[brand.introOutro]` and `[brand.captionStyle]` table headers must load (generalise the Phase 24 `flattenPostSubtables` approach in `src/batch/templates.nim` to `brand.*`). The inline form `[brand]` + `watermark = { ... }` keeps working.

### Captions in batch
- **D-06:** When a caption style is enabled, batch **transcribes each file with whisper and burns captions** in the brand style. Pipeline order per file: edit → captions → watermark → intro/outro join.
- **D-07:** Captions need an explicit **`enabled = true`** in `[brand.captionStyle]`, the same as watermark. A style block without it does nothing, so editing a template never triggers slow transcription by surprise.
- **D-08:** **One shared caption preset list** used by both batch templates and `honeyclip caption --style`, including `tiktok`. Wire `src/brand/styles.nim` (currently imported only by tests) and the caption command's presets (`src/cmds/caption.nim`) to the same source, with no duplicate definitions.
- **D-09:** If captions are enabled and whisper or its model is unavailable, batch **refuses to start** (same up-front check as D-02). A transcription failure on one file fails that file only.

### Template fields
- **D-10:** `noFaces` and `noTranscript` **are made to work**: when engage filtering runs, they skip face or transcript analysis. If set without `engage`, print a warning that they have no effect.
- **D-11:** **Validate the whole template up front** when batch starts. Check:
  - export format names;
  - action syntax;
  - engage value;
  - margin;
  - brand paths;
  - whisper when captions are on.

  List every problem by field name, and stop before any file runs.
- **D-12:** **Accept both old and correct syntax**: `cut()`/`cut`, `nil()`/`nil`, `engage = 50` or `"50"` (emitted as `--engage=50`), and outputFormat `"mp4"` meaning the normal video output. Print a one-line notice suggesting the correct form for old syntax. Existing templates keep working. Fix the unit test at `tests/unit.nim:3871-3885` that asserts the invalid `cut()` form is emitted.
- **D-13:** Add **`honeyclip batch --check`**. It loads and validates the template (fields, brand files, whisper if captions are on), prints the plan for the folder (files, output paths, steps per file, post targets if any), and exits without processing. Exit 0 if valid, 2 if not.
- **D-14:** Fix the output extension mapping so NLE export formats get their real extension (`premiere` → `.xml`, and so on, matching `src/edit.nim`), never `.premiere` (audit W5).

### Robustness, failures and resume
- **D-15:** **Quote the subprocess command correctly** (exe path, input, output, and any template-provided values), so folders and an exe path containing spaces work. Prefer passing an argument list over building a shell string, if Nim's process API allows it on all platforms.
- **D-16:** A failed file shows the **real error** from the edit subprocess, not a blank line swallowed by progress-bar carriage returns.
- **D-17:** **`--resume` retries failed files** as well as unfinished ones, and skips completed ones. No separate retry flag.
- **D-18:** A batch where any file fails **exits 1**, and one where all succeed exits 0. The run ends with a summary listing each failed file and its real error. Post-processing failures (watermark, captions, join) count as file failures and are no longer discarded.
- **D-19:** With `--post` and some failures: **post the successes** (after the single confirmation), list the failures, exit 1. A later `--resume --post` never re-posts. The post log already blocks duplicates, so a resume may consider all completed outputs and rely on the log to skip anything already posted (audit W1).
- **D-20:** Progress is **one overall line**: files done of total, percentage, elapsed time and ETA, plus a result line for each file as it finishes. Use or replace the unused `startBatch` / `batchSummary` in `src/util/bar.nim`. Output must stay readable when redirected to a log (no carriage-return spam when not a TTY).

- **D-21:** Relative brand paths (watermark image, intro, outro, caption font) resolve against the **template file's directory**, not the current directory. Absolute paths are used as-is. (Decided after research, 2026-12-12.)
- **D-22:** Engage filtering in batch runs `honeyclip engage` as a pre-step that writes `<input>.engage.json` **beside the input file** (where the editor reads it); writing into the source folder is acceptable. `noFaces`/`noTranscript` map to that pre-step's flags.
- **D-23:** Brand steps run as **sequential ffmpeg passes** (captions -> watermark -> join), each writing a temp file with a real media extension. `outputFormat = "clip-sequence"` is rejected by batch validation (multi-file output); `""`, `"default"` and `"mp4"` mean normal video output.

### Claude's Discretion
- How the up-front validator is structured. Reuse the edit parser's own validation where possible, so batch and the editor cannot drift apart again.
- Whether brand steps run inside the worker or as a post-step per file. Correct ordering (D-06) and parallel safety are what matter.
- The exact `--check` output layout.
- Exactly how D-04 re-encoding is done (filter graph versus pre-normalising the clips).

</decisions>

<canonical_refs>
## Canonical References

**Downstream agents MUST read these before planning or implementing.**

### Gap source
- `.planning/v2.0-MILESTONE-AUDIT.md`: blockers B1, B2, B4 and warnings W1, W2, W5, with file:line evidence and reproduction notes.
- `.planning/REQUIREMENTS.md`: BATCH-01..05 and BRAND-01..04 wording.
- `.planning/ROADMAP.md` § Phase 25: goal and success criteria.

### Prior phase work being repaired
- `.planning/phases/16-batch-processing-foundation/16-RESEARCH.md`, `16-0*-SUMMARY.md`, `16-VERIFICATION.md`: original batch design. Its "ETA verified" claim was wrong.
- `.planning/phases/19-brand-templates/19-RESEARCH.md`, `19-0*-SUMMARY.md`, `19-VERIFICATION.md`: brand design. Its claim that `[brand.*]` works end to end was wrong.
- `.planning/phases/24-social-posting/24-17-SUMMARY.md`: `batch --post`, the `runBatch` return type change, and the trimmed E2E template that hid B1.
- `.planning/phases/24-social-posting/24-CONTEXT.md`: post-log duplicate blocking and the confirmation rules that batch posting must keep.

</canonical_refs>

<code_context>
## Existing Code Insights

### Reusable Assets
- `src/batch/runner.nim`:
  - `applyWatermark` and `applyIntroOutro` post-processing work but are currently unreachable;
  - per-file subprocess, checkpoint integration and `--no-open`, added in `af98d823`.
- `src/brand/watermark.nim` and `src/brand/concat.nim`: FFmpeg overlay and concat-demuxer helpers.
- `src/brand/styles.nim`: caption presets; currently no importer outside tests.
- `src/cmds/caption.nim`: caption burning and `--style` presets (traditional, modern).
- `src/batch/templates.nim`:
  - `flattenPostSubtables` is the model for flattening `[brand.*]`;
  - `toArgs` is the source of B1.
- `src/batch/checkpoint.nim`: `pendingFiles` currently excludes failed files (W1).
- `src/util/bar.nim`: `startBatch` and `batchSummary`, both unused.
- `src/social/batchpost.nim`: `planBatchPosts` / `runBatchPosts` take `seq[BatchResult]`.

### Established Patterns
- **Edit parser:** `src/main.nim` (options ~410-510, actions ~298-330). It accepts `--engage` / `--engage=N`, actions `cut`, `nil`, `speed:N`, `varispeed:N`, `volume:N`, and the export names in `src/edit.nim:167-170, 341-357`.
- **CLI conventions:** usage errors exit 2, a single `Error!` line plus exit 1 for runtime errors, and a value flag with no value is a usage error.
- **Tests:**
  - Nim unit tests in `tests/unit.nim` (batch template tests around line 3867);
  - Python E2E in `tests/social_e2e/test_e2e_batch.py`, with the harness in `tests/test_social.py`.
  - A batch E2E suite should exercise every template field (Phase 25 success criterion 1).

### Integration Points
- `src/cmds/batch.nim`: flag parsing, where `--check`, the exit code and the summary land.
- Batch → `post` handoff via `BatchResult.outputPath`.

### Windows build and test notes
- Tests need `-d:ssl -d:sslVersion=3-x64` and the choosenim mingw gcc. `tests/unit.nim` also needs `-d:enable_vpx -d:enable_svtav1 -d:enable_hevc -d:enable_whisper`.
- Pipe build output through `tail`; redirecting it to a file can lose output.

</code_context>

<specifics>
## Specific Ideas

- The pipeline order is fixed: edit → captions → watermark → intro/outro join.
- Fail fast and loudly: problems with the template, brand files or whisper stop the batch before any file runs. Per-file failures are summarised with real errors and give exit 1.
- Templates written against the old syntax must keep working, with a notice.

</specifics>

<deferred>
## Deferred Ideas

- `--watermark`, `--intro` and `--outro` flags on single-file `honeyclip <file>` edit runs (user chose batch-only for now).
- Per-worker live progress lines (user chose one overall line).

</deferred>
