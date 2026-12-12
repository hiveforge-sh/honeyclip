---
phase: 25-batch-and-brand-repair
reviewed: 2026-12-12T12:00:00Z
depth: standard
files_reviewed: 32
files_reviewed_list:
  - src/batch/brandsteps.nim
  - src/batch/checkpoint.nim
  - src/batch/discover.nim
  - src/batch/exec.nim
  - src/batch/progress.nim
  - src/batch/runner.nim
  - src/batch/templates.nim
  - src/batch/validate.nim
  - src/brand/concat.nim
  - src/brand/styles.nim
  - src/brand/watermark.nim
  - src/cmds/batch.nim
  - src/cmds/caption.nim
  - src/edit.nim
  - src/exportkinds.nim
  - src/log.nim
  - src/main.nim
  - src/palet/edit.nim
  - src/render/captions.nim
  - src/transcript/extract.nim
  - src/util/bar.nim
  - src/util/editparse.nim
  - honeyclip.nimble
  - tests/batch/*.nim
  - tests/batch_e2e/harness.py
  - tests/batch_e2e/test_brand.py
  - tests/batch_e2e/test_fields.py
  - tests/batch_e2e/test_robust.py
  - tests/batch_e2e/test_harness.py
  - tests/test_batch.py
  - tests/social_e2e/test_e2e_batch.py
  - tests/unit.nim
findings:
  critical: 3
  warning: 15
  info: 8
  total: 26
status: issues_found
---

# Phase 25: Code Review Report

**Reviewed:** 2026-12-12
**Depth:** standard, with cross-file checks of runner -> brand steps -> `caption` / `engage` / `transcript` subprocesses -> CLI
**Files Reviewed:** 32 (diff base `945eb2ce`)
**Status:** issues_found

## Summary

The argv-list subprocess runner, lock discipline around checkpoint and progress, and the validator are generally sound. Brand temp files are cleaned up and filtered, and nothing goes through a shell. No ffmpeg filter-graph injection path from template values was found: colours are hex-validated, positions are whitelisted, and numbers are typed. The serious problems sit at the edges between modules:

- **Two inputs can share one output path, or one `.engage.json`.** Parallel workers then race on the same file. The batch reports success with wrong or clobbered output.
- **`brand.captionStyle.fontPath` is validated but never used.** The ASS burn path ignores it. `color` / `fontSize` overrides that equal the CLI's sentinel defaults are also dropped. The "every caption field set" E2E cannot detect either.
- **Several runtime failure paths lose the real error or the run summary.** The verification claimed these were closed.

Thread safety: shared `SharedCtx` state is mutated only under `progress.lock`, and `fileDone` takes the same lock without nesting. `errorRaises` is a plain global, but it is written only during validation on the main thread, before any worker exists, and workers never call the `error` path. No data race was found there.

## Critical Issues

### CR-01: Two inputs can map to the same output; parallel workers then write one file

**File:** `src/batch/validate.nim:205-211`, `src/batch/discover.nim:60-62, 81-97`, `src/batch/runner.nim:60-92`
**Issue:** `checkOutputs` only rejects output == own input. Nothing rejects two inputs whose `plannedOutput` is equal. Take `clip.mov` and `clip.mp4` in one folder with `outputFormat = "mp4"`, or any NLE format: both map to `clip_edited.mp4` (or `clip_edited.xml`). With `-j >= 2`:
- two editor processes write the same `-o` path at once;
- the brand steps of both use the same `clip_edited.brand1/2/3.mp4` temp and `.brandbak` names, so one worker's `replaceOutput` can move the other's half-written temp into place;
- both results are reported `OK`, and `BatchReport.completed` lists the same output twice, so `--post` uploads one file under two inputs' metadata.

With `-j 1` the second silently overwrites the first.
**Fix:** In `checkOutputs`, group by normalised planned output and report each collision before any file runs:
```nim
var seen = initTable[string, string]()
for f in files:
  let k = normKey(plannedOutput(f, inputRoot, outputDir, tmpl.outputSuffix, tmpl.outputFormat))
  if k in seen:
    result.add(("outputFormat", &"{seen[k]} and {f} would both write {k}"))
  else: seen[k] = f
```
Also add `samePath`-style keys for the brand temp names, or derive temps with `createTempFile` in the output dir.

### CR-02: `.engage.json` is keyed by stem; same-stem inputs share (and race on) engagement data

**File:** `src/batch/runner.nim:47-55, 74-77`, `src/cmds/engagement.nim:120-125`, `src/edit.nim:30`, `src/palet/edit.nim:101`
**Issue:** The pre-step writes `<dir>/<stem>.engage.json` (D-22), and the editor reads `changeFileExt(input, ".engage.json")`. For `talk.mp4` and `talk.mov` in the same folder:
- `engageFresh("talk.mov")` returns true as soon as the other worker's JSON is newer than `talk.mov`. The pre-step is skipped, and `talk.mov` is edited with `talk.mp4`'s engagement scores.
- If both pre-steps run at once, they write the same file concurrently, and an editor may read a truncated JSON.

The batch reports success, and the output is cut against the wrong video. Camera `.MOV` next to an exported `.mp4` of the same name is common.
**Fix:** At minimum, detect same-stem collisions up front when `engage` is set and refuse with a problem naming both files. Better: have the engage pre-step write `<stem>.<ext>.engage.json` (or pass `-o` to a per-input path) and teach the editor to prefer that name.

### CR-03: `brand.captionStyle.fontPath` is validated but never applied

**File:** `src/render/captions.nim:209` (ASS style uses `style.fontName`), `src/render/captions.nim:431-446` (`burnCaptions` uses the ASS filter with no `fontsdir`), `src/batch/brandsteps.nim:29`, `src/batch/validate.nim:161`
**Issue:** Batch passes `--font <path>`, and `parseCaptionStyle` stores it in `style.fontPath`. But the burn path renders through an ASS file whose `Style:` line names `fontName` ("Arial Bold") and gives libass no font directory. `fontPath` is read only by `buildDrawtextFilter`, which the burn path does not use. A template with `fontPath = "brand font.ttf"` is therefore refused when the file is missing (D-02), yet ignored when it exists. BRAND-03 "caption style reaches batch output" is not met for the font. `FullFieldBrandTests.test_brand_all_fields_populated` only checks that pixels differ in the bottom band, so it passes regardless (see WR-15).
**Fix:** When `style.fontPath != ""`, give the `ass` filter the directory (`ass=filename='...':fontsdir='<escaped dir>'`) and write the font's family name (read from the TTF `name` table, or require a `fontName` field) into the ASS `Style:` line. Add an E2E that compares against a render with a visibly different font.

## Warnings

### WR-01: Caption bottom margin fixed at 150 px; "bottom" captions land near the top on small frames (known issue 1)

**File:** `src/render/captions.nim:117` (also `fontSize: 60` at :103, `y=h-{marginBottom}` at :360, `marginV` at :259-262)
**Issue:** The traditional preset uses `marginBottom: 150` and `fontSize: 60` in absolute pixels, while `PlayResY` is the real frame height. On a 320x240 clip, `position = "bottom"` puts the baseline 150 px up a 240 px frame, in the upper half, over a top-anchored watermark. This affects `honeyclip caption` and batch captions. The E2E deliberately uses 1280x720 to avoid it.
**Fix:** Scale with frame height in `generateASS` / `buildDrawtextFilter`, e.g. `marginV = round(style.marginBottom * height / 1080)` and the same for `fontSize` and `outlineWidth`, using 1080 as the reference the presets were designed for.

### WR-02: Any IOError opening the input is reported as "Input file doesn't exist" (known issue 2)

**File:** `src/edit.nim:257`
**Issue:** `try: av.open(args.input) except IOError: error &"Input file doesn't exist: ..."`. `av.open` raises `IOError` for "Could not open input file" (missing, locked, permission denied) and for "Could not find stream information" (corrupt or truncated). A corrupt file in a batch is reported as `edit: Error! Input file doesn't exist: ...` while the file plainly exists. D-16 shows *a* message, but not the real one.
**Fix:**
```nim
var container = (try: av.open(args.input)
  except IOError as e:
    if not fileExists(args.input): error &"Input file doesn't exist: {args.input}"
    else: error &"Could not open {args.input}: {e.msg}")
```

### WR-03: Caption overrides equal to the CLI sentinel defaults are silently dropped

**File:** `src/cmds/caption.nim:112-119`, `src/batch/brandsteps.nim:29-35`
**Issue:** `parseCaptionStyle` applies `--fontsize` only if `!= 60` and `--color` only if `!= "#ffffff"`. With `preset = "tiktok"` (default black text, size 72), a template's `color = "#ffffff"` gives black captions and `fontSize = 60` gives size 72. Separately, batch emits only `--outline` / `--shadow` / `--box` when true and never `--no-outline`. So `outline = false` (documented in `templates.nim:29` as "default false") cannot turn off the traditional preset's outline.
**Fix:** Track "was set" booleans (as already done for `positionSet`) for fontsize and colour. In `captionBurnArgs`, emit `--no-outline` when the template sets `outline = false` explicitly, or document the field as "force on" only.

### WR-04: A failed brand step leaves an unbranded file at the final output path

**File:** `src/batch/runner.nim:79-89`, `src/batch/brandsteps.nim:80-130`
**Issue:** The edit writes the final `output`, and brand steps then replace it in place. If captions, watermark or join fail, the file is marked FAIL but the plain edited video (or a captioned but unwatermarked one) stays at the planned output path with the normal name. Users and downstream tools (a manual `post`, the NLE, a sync folder) cannot tell it apart from a good output. `test_brand_step_failure_counts` does not check this.
**Fix:** Run the editor to a temp path (`brandTempPath(output, 0)`) and move it to `output` only after every brand step succeeds. Otherwise, delete or rename the output (e.g. `.failed.mp4`) on failure.

### WR-05: Cached `.engage.json` reused even when `noFaces` / `noTranscript` changed

**File:** `src/batch/runner.nim:47-55, 74`
**Issue:** `engageFresh` checks only mtime against the input. Suppose a first run used `noFaces = true` and the template is then changed to analyse faces, or the JSON came from a manual `honeyclip engage --no-transcript`. The stale analysis is reused on every later run, so the new template setting has no effect, and no notice is printed.
**Fix:** Record the flags in the JSON (or in a sidecar) and re-run the pre-step when they differ. Otherwise, always re-run the pre-step when `noFaces` / `noTranscript` are set, and print `[batch] Notice: reusing <file>` when the cache is reused.

### WR-06: ffmpeg availability not checked up front for watermark / intro-outro

**File:** `src/batch/validate.nim:132-185`, `src/batch/runner.nim:87`, `src/util/exe.nim:36-42`
**Issue:** `ffmpegBin()` returns `""` when no ffmpeg is beside the exe or on PATH. Validation never checks it, so a batch with a watermark runs every (possibly long) edit and then fails every file with an OS "file not found" message. D-02/D-09 require refusing up front for missing brand prerequisites.
**Fix:** In `validateBrand`, when the watermark is enabled or an intro/outro is set, add `("brand", "watermark/intro/outro need ffmpeg (set HONEYCLIP_FFMPEG)")` if `ffmpegBin() == ""`. Put the path in `ValidateCtx` so tests can override it.

### WR-07: Checkpoint write failures are silently discarded

**File:** `src/batch/runner.nim:115-118, 205-208`
**Issue:** `saveCheckpoint` errors are swallowed in the worker and at the end, for example on a read-only input folder, an input on a network share, or AV software locking `.tmp`. The run then looks resumable, but `--resume` later prints "No checkpoint found. Starting from scratch." and reprocesses everything (and posts again only because of the post log).
**Fix:** Warn once (`[batch] Warning: could not write checkpoint <path>: <msg>; --resume will not work`). Keep a flag in `SharedCtx` so the warning is not repeated per file.

### WR-08: Resume matches files by raw path string and ignores template/input mismatches

**File:** `src/batch/checkpoint.nim:101-113`, `src/batch/runner.nim:142-161, 200-203`
**Issue:** `completed` holds paths exactly as `walkDirRec(inputPath)` produced them. Running `batch vids ...` and then `batch .\vids\ --resume`, or an absolute path, gives different strings. Every file is then "pending" and reprocessed, and `result.completed` (`p in allFiles`) drops all earlier successes from the post handoff. Also, `state.templatePath` / `inputPath` are never compared: resuming with a different template keeps outputs made by the old one whenever the suffix matches. A single-file run (`batch dir\a.mp4`) also overwrites the directory run's checkpoint in `dir`.
**Fix:** Store and compare `normKey`-style paths, or paths relative to the input root. On resume, warn or refuse when `templatePath` or the normalised `inputPath` differ from the checkpoint. Use a per-input checkpoint name for single-file runs.

### WR-09: Posting errors exit without the run summary and mask failures

**File:** `src/cmds/batch.nim:199-211, 213-218`
**Issue:** If `planBatchPosts` returns `err`, the code does `quit 2`; a `ConfigError` does `quit 1`. Both happen after every file was processed, but before the "Done: N succeeded, M failed" line and `formatFailureSummary`, so the D-18 failure list is never printed. Exit 2 is the usage-error code, yet here it reports a runtime post-planning problem after real work and failures. `if postCode != 0: quit postCode` likewise overrides the failure exit code with whatever the post runner returns.
**Fix:** Print the Done line and failure summary first, in a `defer` or by moving the block above the posting. Then exit with `1` if any file or post failed, and keep `2` for problems found before processing.

### WR-10: Nonexistent input path crashes with an unhandled exception

**File:** `src/cmds/batch.nim:138`, `src/batch/discover.nim:8-9`, `src/main.nim:352`
**Issue:** `findVideoFiles` raises `IOError("Path does not exist")`, and neither `batch.main` nor the dispatcher catches it. `honeyclip batch missing --template t.toml` prints a Nim traceback (`Error: unhandled exception ... [IOError]`) and exits 1. The CLI convention is a single `Error!` line and exit 2 for bad arguments. The same applies to `walkDirRec` permission errors.
**Fix:** Wrap discovery: `try: ... except OSError, IOError as e: echo &"Error! {e.msg}"; quit 2`.

### WR-11: Real error text still lost in two paths (empty output; caption burn)

**File:** `src/batch/exec.nim:35-45`, `src/batch/runner.nim:80-83`, `src/cmds/caption.nim:252`, `src/render/captions.nim:449-455`
**Issue:**
1. If a child exits non-zero with no output, for example a crash (`0xC0000005`) or a missing DLL, `errorTail("")` is `""`. The failure line then reads `edit: ` with nothing after it, which is the blank error D-16 was meant to remove.
2. `caption burn` runs ffmpeg with `poParentStreams` and no `-loglevel error`, then prints `Error! FFmpeg failed with exit code: 1`. `errorTail` prefers the last `Error!` line, so batch shows `captions: Error! FFmpeg failed with exit code: 1` and hides ffmpeg's real reason, such as a bad font or an unsupported container.

**Fix:** In `runCaptured`'s callers, fall back to `&"exit code {c}"` when `errorTail` is empty. In `burnCaptions`, add `-hide_banner -loglevel error`, capture the output, and include its last line in the `error` message.

### WR-12: A clip with no speech (or no audio) fails the whole file when captions are on

**File:** `src/transcript/extract.nim:68, 86-87`, `src/cmds/caption.nim:226`
**Issue:** For music-only or silent clips, the whisper filter writes nothing. `parseWhisperOutput` then raises "unrecognised whisper output", or `caption burn` errors "No captions found in transcript". An edited clip without an audio stream raises "No audio stream found". Each of these turns a valid video into a batch FAIL with exit 1, and the clip is never watermarked or joined.
**Fix:** Treat an empty NDJSON or a missing audio stream as an empty transcript. In `runBrandSteps`, skip the burn (leave the clip unchanged and add a notice) when the transcript has no words.

### WR-13: Brand ffmpeg passes ignore the output container

**File:** `src/batch/brandsteps.nim:118-119, 154`, `src/batch/validate.nim:107-113`
**Issue:** The join always uses `-c:v libx264 -pix_fmt yuv420p -c:a aac` into `tmp`, which has the output's extension. For `outputFormat = "webm"` (accepted by `VideoContainers`) every intro/outro join fails, because WebM accepts only VP8/VP9/AV1 and Vorbis/Opus. The watermark pass sets no `-c:v` or quality options, so ffmpeg falls back to its container defaults: `mpeg4` for `.avi` and `mpeg2video` for `.ts`, both at about 200 kb/s. Avi/ts batch output is visibly degraded, and nothing reports it.
**Fix:** Pick the codecs per container (libvpx-vp9 + libopus for webm, libx264 + aac otherwise) and set an explicit quality (`-crf 18` or the editor's bitrate). Alternatively, reject brand steps for containers you do not support.

### WR-14: Subprocesses have no timeout; one hung child stalls the batch forever

**File:** `src/batch/exec.nim:8-33`
**Issue:** `runCaptured` reads until EOF and then `waitForExit()` with no limit. A whisper or ffmpeg hang (a corrupt stream that loops, or a network-mounted input that stalls) blocks that worker indefinitely. With `-j 1` the whole batch never finishes, and the checkpoint never records the file as failed.
**Fix:** Add an optional `timeoutMs` (generous by default, e.g. based on input duration). Kill the process on expiry and return `(output & "\n(timed out)", 124)`.

### WR-15: Full-field brand test cannot detect font, colour or size regressions, and skips silently

**File:** `tests/batch_e2e/test_brand.py:207-253`
**Issue:** `test_brand_all_fields_populated` sets `fontPath`, `fontSize = 48`, `color = "#ffff00"`, outline, shadow and box, but only asserts `caption_diff(...) > 25` in the bottom band. That passes whether or not the font, size or colour is applied (it passes today with CR-03 and WR-03 present). The class is `skipUnless(whisper_model() and find_font())`, so on a machine without a model the only caption-style E2E is skipped, and the suite still reports green.
**Fix:** Assert that the colour is yellow inside the caption bbox (high R and G, low B) and compare text height against a `fontSize = 96` run. For the font, diff against a run with a different TTF. Make missing prerequisites fail loudly in CI (an env var such as `HONEYCLIP_REQUIRE_WHISPER=1`) instead of skipping.

## Info

### IN-01: `-j` above the pool size is clamped without notice (known issue 3)

**File:** `src/batch/runner.nim:166-168`
**Issue:** `min(workers, min(pending.len, ThreadPoolSize))` silently lowers `-j 16` to 8. The "with N worker(s)" line shows the effective count but not that the request was cut. (malebolgia has `ThreadPoolSize-1` pool threads; the 8th spawn runs inline on the master thread, so 8 is the true maximum.)
**Fix:** `if config.jobs > ThreadPoolSize: echo &"[batch] Notice: -j {config.jobs} limited to {ThreadPoolSize} workers"`.

### IN-02: Dead code left after the rewrite

**File:** `src/batch/validate.nim:44` (`needsWhisper`), `src/batch/checkpoint.nim:115` (`printSummary`), `src/brand/concat.nim:44-89` (`validateConcatFiles`, `buildConcatList`, `cleanupConcatList`), `src/brand/watermark.nim:44-62` (`buildWatermarkFilter`, which also ignores `scale`), `src/batch/progress.nim:14, 54` (`tty` set, never read)
**Fix:** Remove them, or move them to tests if they are still used there.

### IN-03: "No checkpoint found" printed twice on `--resume`

**File:** `src/cmds/batch.nim:175-176`, `src/batch/runner.nim:144-148`
**Fix:** Drop the message in `batch.nim`; `runBatch` already reports it, and distinguishes unreadable from missing.

### IN-04: Template `outputDir` resolves against the CWD, unlike brand paths (D-21)

**File:** `src/cmds/batch.nim:135`, `src/batch/templates.nim:193-201`
**Issue:** Relative `outputDir = "out"` lands in a different place depending on where `batch` is run, while logo/intro paths resolve against the template. This is surprising, but not covered by D-21.
**Fix:** Document it, or resolve against the template dir the same way the brand paths are resolved.

### IN-05: `replaceOutput` reports failure when only the backup cleanup failed

**File:** `src/batch/brandsteps.nim:49-58`
**Issue:** If `removeFile(bak)` raises after the move succeeded, the step returns an error and the file is marked FAIL, although the output is correct. The `.brandbak` file is left behind.
**Fix:** Wrap the `removeFile(bak)` in its own try and ignore or warn.

### IN-06: `test_parallel_matches_serial` does not prove parallel execution

**File:** `tests/batch_e2e/test_robust.py:129-144`
**Issue:** It compares names and durations for `-j 1` vs `-j 2`, which would pass if `-j` were ignored entirely.
**Fix:** Check the "with 2 worker(s)" line and/or overlapping `startedAt`/`endedAt` intervals (expose them in the checkpoint or progress output).

### IN-07: Legitimate inputs named like brand temps are silently skipped

**File:** `src/batch/discover.nim:69-89`
**Issue:** A real file such as `promo.brand2.mp4` or `x.brandbak.mov` is dropped from discovery with no message.
**Fix:** Print `[batch] Skipping leftover brand temp <file>` so the user can see it.

### IN-08: Edit validation duplicates the evaluator's function list

**File:** `src/palet/edit.nim:17-19`, `src/batch/validate.nim:53-87`
**Issue:** `EditFunctionNames` is a hand-kept mirror of `interpretEdit`'s `case`. A unit test guards it, but CONTEXT asked for reusing the editor's own validation so the two cannot drift.
**Fix:** Have `interpretEdit` dispatch through the same table, or validate by running the evaluator in a dry mode.

---

_Reviewed: 2026-12-12_
_Reviewer: Claude (gsd-code-reviewer)_
_Depth: standard_
