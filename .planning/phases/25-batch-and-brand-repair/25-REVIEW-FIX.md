---
phase: 25-batch-and-brand-repair
fixed_at: 2026-12-12T17:33:00Z
review_path: .planning/phases/25-batch-and-brand-repair/25-REVIEW.md
iteration: 1
findings_in_scope: 19
fixed: 19
skipped: 0
status: all_fixed
---

# Phase 25: Code Review Fix Report

**Source review:** .planning/phases/25-batch-and-brand-repair/25-REVIEW.md
**Iteration:** 1

The fixes were applied in two batches. Batch A covered CR-01..CR-03, WR-01..WR-05 and IN-01 (9 findings). Batch B covered WR-06..WR-15 (10 findings). The counts above cover both: 19 in scope, 19 fixed, none skipped. WR-12 and WR-15 change behaviour in ways a human should glance at (see their notes).

## Fix log (batch A)

**Scope:** CR-01, CR-02, CR-03, WR-01, WR-02, WR-03, WR-04, WR-05, IN-01. **Result:** all 9 fixed, none skipped.

### CR-01: Two inputs can map to the same output

**Commit:** 47cf2235
**Files:** `src/batch/validate.nim`, `tests/batch/t_validate.nim`
**Applied fix:** `checkOutputs` groups planned outputs by normalised path (lower-cased on Windows). Each collision is reported as `output: <first input> and <other input> would both write <path> (rename one, or change outputFormat/outputSuffix)`. Every extra input in a group gets its own line. These go into the existing problem list, so the run exits 2 before any file is processed. Video containers and NLE kinds are both covered. Brand temp and `.brandbak` names come from the output name, so unique outputs also mean unique temps.
**Test:** `checkOutputs rejects shared outputs (CR-01)`. It covers mov+mp4 to mp4, three-way collisions, `premiere` under an output dir, and different folders not colliding.

### CR-02: `.engage.json` keyed by stem

**Commit:** 2bddad5a
**Files:** `src/util/engagepath.nim` (new), `src/batch/runner.nim`, `src/cmds/engagement.nim`, `src/cmds/analyze.nim`, `src/edit.nim`, `src/palet/edit.nim`, `tests/batch/t_runner.nim`, `tests/batch_e2e/harness.py`, `tests/batch_e2e/test_fields.py`, `README.md`
**Applied fix:** Engagement data is now named after the full file name, still beside the input (D-22). For example, `talk.mp4` uses `talk.mp4.engage.json`.
- **Writers:** `honeyclip engage` uses the new name by default, and the batch pre-step passes it explicitly as `-o`. The clips/analyze cache also writes the new name.
- **Readers:** `--engage` (`src/edit.nim`), the `engagement` edit function (`src/palet/edit.nim`) and the clips/analyze cache all go through `resolveEngageJson`. It prefers the new name. It reads the old `<stem>.engage.json` only when no other video in the folder has the same stem, so an old file can never belong to a different input.
- **Batch:** `engageFresh` never trusts the old name. The old file just triggers one re-analysis.

**Test:** `engage JSON is per file, not per stem (CR-02)` covers both of these:
- a sibling's fresh JSON never makes this input fresh;
- the old name is ignored while a same-stem sibling exists, used once it is gone, and loses to the new name.

The E2E harness and `test_engage_prestep_creates_json` now use the new name.

### CR-03: `brand.captionStyle.fontPath` never applied

**Commit:** 0cf1bb7a
**Files:** `src/render/fontname.nim` (new), `src/render/captions.nim`, `src/cmds/caption.nim`, `src/brand/styles.nim`, `src/batch/validate.nim`, `tests/unit.nim`, `tests/batch/t_validate.nim`, `tests/batch_e2e/test_brand.py`
**Applied fix:** `--font` now sets `CaptionStyle.fontFile`. `prepareCaptionFilter` handles it like this:
- It copies that one file into a private `<ass temp>.fonts` directory. A private directory is needed because libass reads every file in a fonts dir.
- It passes `fontsdir='<dir>'` to the `ass` filter.
- It writes the font's family name, read from the OpenType `name` table (ID 1, else ID 4; .ttf/.otf/.ttc), into the `Style:` line.
- `cleanupCaptionTemp` removes the directory.

An unreadable font is refused in two places: by `caption burn` (`Error! could not read the font name ...`) and up front by batch validation (exit 2). The ffmpeg log confirms the selection, for example `fontselect: (Times New Roman, 700, 0) -> TimesNewRomanPSMT`.
**Test:**
- Unit tests: name reading for Arial and Times, a private dir that holds exactly one font, the family named in the Style line, cleanup, and refusal of a bad font.
- New E2E `CaptionFontTests`: no whisper needed, the transcript is written by hand. It burns Arial and Times and requires the pixels to differ (measured ~20 against a threshold of 8), while a repeat Arial run must match (< 3). Before the fix both rendered Arial Bold, so the test would have failed.

### WR-01: Caption bottom margin fixed at 150 px

**Commit:** e4052645
**Files:** `src/render/captions.nim`, `tests/unit.nim`, `tests/batch_e2e/test_brand.py`
**Applied fix:** `scaledMargin(margin, height) = round(margin * height / 1080)` now sets the ASS `MarginV` for bottom and top. The result is 150 at 1080, 100 at 720 and 33 at 240. The drawtext path uses `y=h-h*150/1080` and `y=h*marginTop/1080`. Font sizes are not scaled: explicit sizes stay in pixels, as documented.
**Test:**
- New unit test `caption-margins scale with frame height (WR-01)`, and the drawtext assertion was updated.
- `FullFieldBrandTests.test_brand_all_fields_populated` is back on a 320x240 clip. The caption must be in the lower third, and the scaled bottom margin (rows 222-240) must stay clear. The old comment explained that 240p failed before this fix.
- Note: at fontSize 48 on a 240-line frame, a long cue wraps into several lines that grow upward from the bottom margin. That is a size choice, not a position bug, so the test does not assert on the top band.

### WR-02: Any IOError opening the input reported as "doesn't exist"

**Commit:** cd2d437b
**Files:** `src/edit.nim`, `tests/batch_e2e/test_robust.py`
**Applied fix:** `Input file doesn't exist` is printed only when `fileExists` is false. Otherwise the message is `Could not open <file>: <av.open message>`, for example `Could not find stream information`.
**Test:** `test_failure_reported` now asserts the corrupt-file failure contains `Could not open` and not `doesn't exist`.

### WR-03: Caption overrides equal to CLI defaults dropped; booleans cannot turn off

**Commit:** 353ab4f6
**Files:** `src/cmds/caption.nim`, `src/batch/templates.nim`, `src/batch/brandsteps.nim`, `tests/unit.nim`, `tests/batch/t_brandsteps.nim`, `tests/batch/t_templates.nim`, `README.md`
**Applied fix:**
- `parseCaptionStyle` tracks `fontSizeSet` and `colorSet`, so `--fontsize 60` and `--color #ffffff` still override a preset.
- `--no-shadow` and `--no-box` were added next to `--no-outline`.
- The template fields `outline`, `shadow` and `backgroundBox` are now `Option[bool]` (toml_serialization supports it). Unset keeps the preset's value. `true` or `false` is passed as `--X` or `--no-X`.
- The README template example now leaves these keys commented out and explains the semantics. Before, it showed `outline = false` etc., which would now force them off.

**Test:**
- Unit: the tiktok preset with explicit `#ffffff`/60, and modern with `--no-box`/`--no-shadow`.
- `t_brandsteps`: explicit false emits `--no-*`.
- `t_templates`: TOML `outline = false` decodes to `some(false)` and an unset key to `none`, for both table shapes.

### WR-04: A failed brand step leaves an unbranded file at the final output path

**Commit:** 9e5861c2
**Files:** `src/batch/runner.nim`, `src/batch/brandsteps.nim`, `tests/batch/t_runner.nim`, `tests/batch_e2e/test_robust.py`
**Applied fix (decision: remove, do not keep):**
- When brand steps are configured, the editor writes `<name>.brand0<ext>`. Discovery already treats that as a brand temp name and skips it. Every brand pass works on that file.
- Only after all steps succeed is it moved to the planned output name (`replaceOutput`).
- On any failure (edit, captions, watermark, intro/outro, or the final move), the temp is **deleted**. Nothing is left at the output name, so `--resume` retries the file.
- The failed partial is not kept under a `.failed` name. Such a file would be rediscovered as a new input on the next in-place run.
- Runs without brand steps, and NLE exports, still write the output directly.
- An older successful output from an earlier run at the same path is left untouched.

**Test:** `t_runner` checks the intro/outro failure and a watermark failure with a bad logo: no output file and no `.brand*` leftovers. A successful watermark run checks that the output exists and no `.brand0` is left. The E2E `test_brand_step_failure_counts` asserts there is no `a_e.mp4` and no temps.

### WR-05: Cached `.engage.json` reused when `noFaces` / `noTranscript` changed

**Commit:** e0529f27
**Files:** `src/cmds/engagement.nim`, `src/cmds/analyze.nim`, `src/batch/runner.nim`, `tests/batch/t_runner.nim`, `tests/unit.nim`, `tests/batch_e2e/harness.py`
**Applied fix:** The engage JSON records `"analysis": {"no_faces": ..., "no_transcript": ...}`. `honeyclip engage` writes this to file and stdout, and the clips cache writes it too. The batch `engageFresh(input, tmpl)` reuses a cache only when two things hold:
- it is not older than the input;
- its recorded options match the template.

A file without the record (an older version or hand-made) is re-analysed. The seeded E2E JSON now carries a matching record, so the seeded tests still skip the pre-step.
**Test:** `engage cache must match noFaces / noTranscript (WR-05)` covers matching, mismatching, missing-record and non-JSON cases, plus the unit test `timelineToJson records analysis options (WR-05)`.

### IN-01: `-j` above the pool size clamped without notice

**Commit:** 30d32cc5
**Files:** `src/batch/runner.nim`, `tests/batch_e2e/test_robust.py`
**Applied fix:** `[batch] Notice: -j N limited to 8 workers` is printed when the requested `-j` is above `ThreadPoolSize` (8). The notice is not printed for auto (`-j 0`) or for clamping to the number of files.
**Test:** E2E `test_jobs_above_pool_prints_notice` (`-j 16`).

### Verification (batch A)

- Nim unit/batch tests, built with `-d:enable_vpx -d:enable_svtav1 -d:enable_hevc -d:enable_whisper`, all pass:
  - `tests/unit.nim`
  - `tests/batch/t_validate` (23)
  - `t_brandsteps` (7)
  - `t_runner` (9, including the real-exe integration tests)
  - `t_templates` (11)
  - `t_toargs` (7)
  - `t_presets` (8)
  - `t_batch_cli` (7)
  - `t_checkpoint` (6)
- `nimble make` was rebuilt after the last source change: `honeyclip.exe` at 08:59, 115,357,963 bytes.
- `python tests/test_batch.py`: 60 tests, OK. This includes the new `CaptionFontTests` and the 320x240 `FullFieldBrandTests`; the whisper model is present.

### Notes for batch B

- **WR-11:** `caption burn` still streams ffmpeg's full log through `poParentStreams`. This was seen while checking CR-03 and is untouched.
- **WR-15:** `FullFieldBrandTests` now runs at 320x240, and `CaptionFontTests` already covers the font. The colour and size assertions WR-15 asks for are still open.
- **IN-02:** `brand/styles.nim` `toCaptionStyle` now also sets `fontFile`, to keep it consistent if it is revived.

---

_Fixer: Claude (gsd-code-fixer), batch A_

## Fix log (batch B)

**Scope:** WR-06 through WR-15. **Result:** all 10 fixed, none skipped. WR-14 adds an opt-in timeout only; there is no default limit (reason below).

### WR-06: ffmpeg not checked up front for brand steps

**Commit:** d19157ad
**Files:** `src/batch/validate.nim`, `tests/batch/t_validate.nim`
**Applied fix:** `ValidateCtx` has a new `ffmpeg` field, set to `ffmpegBin()` by `defaultValidateCtx`, so tests can override it. When any brand step is on and no ffmpeg is found, validation adds `brand: captions/watermark/intro/outro need ffmpeg ... (set HONEYCLIP_FFMPEG)`. The run then exits 2 before any edit. Captions are covered too, because `caption burn` also runs ffmpeg.
**Test:** `brand steps need ffmpeg (WR-06)` covers watermark, outro and captions, and checks that a template with no brand steps is still fine without ffmpeg.

### WR-07: Checkpoint write failures silently discarded

**Commit:** fa899403
**Files:** `src/batch/runner.nim`, `src/batch/progress.nim`, `tests/batch/t_runner.nim`
**Applied fix:** Every checkpoint save goes through `trySaveCheckpoint`, after each file and at the end. The first failure prints `[batch] Warning: could not write checkpoint <path>: <msg>; --resume will not work`. A `cpWarned` flag, guarded by the progress lock and carried into the final save, stops it repeating. `progress.defaultWrite` is now the exported `stdoutWrite`.
**Test:** `checkpoint write failure warns once (WR-07)`. Every save fails because a directory sits at `<checkpoint>.tmp`. The test needs no honeyclip.exe, since a missing exe fails each file quickly. It checks that exactly one warning appears for 3 files.

### WR-08: Resume matched raw path strings and ignored template/input changes

**Commits:** 37292e07, e08a5cb3 (unit-suite expectations)
**Files:** `src/batch/checkpoint.nim`, `src/batch/runner.nim`, `tests/batch/t_checkpoint.nim`, `tests/unit.nim`
**Applied fix:**
- **Stored form:** the checkpoint stores paths absolute and normalised (`canonPath`): the template path, the input path, and the completed and failed entries.
- **Matching:** `pathKey` compares them, case-insensitively on Windows. So `vids`, `.\vids\` and an absolute path resume each other. Old checkpoints with relative entries still resolve.
- **Report:** `result.completed` is built from this run's `allFiles`, so earlier successes reach the post handoff whatever spelling was used.
- **Foreign checkpoints:** on `--resume`, `checkpointMismatch` compares the template and input. A checkpoint from another template or input is ignored with `[batch] Warning: ignoring checkpoint ...: it was made with template X, not Y; starting from scratch.` Empty values never count as a mismatch.
- **Single-file runs:** they use `.honeyclip-batch.<file name>.json`, so they no longer overwrite the directory run's `.honeyclip-batch.json`.
- **Limit:** editing the template in place (same path) is not detected.

**Test:** `t_checkpoint` "checkpoint paths (WR-08)" covers:
- spellings: `.`/`..`, upper case and relative-from-cwd all match;
- mismatch detection;
- the single-file checkpoint name;
- a real `runBatch` resume through `root/../run/`, which reprocesses nothing and still reports the completed file;
- resuming with another template, which redoes the file.

### WR-09: Posting errors skipped the summary and masked failures

**Commit:** 94b2e639
**Files:** `src/cmds/batch.nim`, `tests/social_e2e/test_e2e_batch.py`
**Applied fix:**
- **Up front:** platform problems (`planBatchPosts` with no outputs) are checked before any file is processed and exit 2.
- **Summary first:** after processing, the `Done:` line and `formatFailureSummary` always print before posting starts.
- **Post failures:** a post-planning error or a `ConfigError` no longer calls `quit`. It sets the post code to 1, and the rest of the run still finishes. If posting fails while files also failed, one extra line says so.
- **Exit code:** 1 if any file failed or any post failed. A post code above 1 wins. 2 is used only for problems found before processing.

**Test:** two new social E2E tests:
- `test_post_failure_keeps_failure_summary`: a bad file plus no `--yes` without a TTY gives rc 1, the Done line and the failed-file list.
- `test_bad_post_platform_refused_before_processing`: rc 2, no output written, mock never contacted.

All 8 batch-post E2E tests pass.

### WR-10: Missing input path crashed with a traceback

**Commit:** 0e4204d4
**Files:** `src/cmds/batch.nim`, `tests/batch_e2e/test_robust.py`
**Applied fix:** discovery is wrapped. Any `OSError` or `IOError` prints `Error! <msg>` and exits 2. That covers a missing path and `walkDirRec` permission errors.
**Test:** E2E `test_missing_input_is_usage_error`: rc 2, `Error! Path does not exist`, no `unhandled exception`.

### WR-11: Blank failure text; caption-burn ffmpeg error hidden

**Commit:** c5d906b5
**Files:** `src/batch/exec.nim`, `src/batch/runner.nim`, `src/batch/brandsteps.nim`, `src/render/captions.nim`, `src/cmds/caption.nim`, `tests/batch/t_exec.nim`, `tests/unit.nim`
**Applied fix:**
- **Blank failures:** new `failureText(output, code)` returns `errorTail`, or `exited with exit code N and no output` when there is nothing to show. NTSTATUS crashes are shown in hex, e.g. `0xC0000005`. Every engage, edit, captions, watermark and intro/outro failure uses it.
- **Missing output:** "edit: no output produced" no longer ends with an empty `()`.
- **Caption burn:** the new `burnCaptionsCaptured` runs ffmpeg with `-hide_banner -loglevel error -nostdin -y` through `runCaptured` and returns its output. `caption burn` prints `Error! FFmpeg failed: <ffmpeg's last lines>`, which batch's `errorTail` picks up. `burnCaptions` is kept as a wrapper.
- **Trade-off:** `caption burn` no longer streams ffmpeg's progress to the terminal.

**Test:**
- `failureText (WR-11)`: empty output, progress-only output, a 0xC0000005 crash code, and the real error taking precedence.
- Unit `burnCaptionsCaptured returns ffmpeg's real error (WR-11)`: no banner, and the "No such file" reason is present.

### WR-12: No speech / no audio failed the file when captions were on

**Commits:** a7e9f5b7, 8775b546
**Files:**
- `src/transcript/extract.nim`, `src/transcript/types.nim`, `src/cmds/transcript.nim`
- `src/batch/brandsteps.nim`, `src/batch/runner.nim`, `src/batch/progress.nim`
- `tests/batch/t_extract.nim`, `tests/batch/t_progress.nim`, `tests/batch/t_brandsteps.nim`, `tests/batch_e2e/test_brand.py`

**Applied fix (decision: skip captions, keep the file):**
- **Empty output:** `parseWhisperOutput("")` returns an empty transcript. Non-empty garbage still raises.
- **Captions skipped instead of failing the file**, in these cases:
  - the edited clip has no audio stream: `captions skipped: no audio`;
  - `honeyclip transcript` fails only with `NoTranscriptContent` ("No transcript content extracted", now a shared const): `captions skipped: no speech found`;
  - the transcript contains only whisper's non-speech markers (`isNonSpeechOnly`): same notice.
- **Rest of the file:** watermark and intro/outro still run.
- **Result line:** the notice travels through `StepResult.notice`, then `BatchResult.notice`, then the result line: `[batch] OK   tone.mp4 (5.6s) [captions skipped: no speech found]`.
- **Why the marker check exists:** checking against the real binary showed that whisper rarely writes nothing. A silent clip transcribed as `BL ANK AUD IO` (`[BLANK_AUDIO]` split by `max_len=1`) and a 440 Hz tone as `( ch imes )`. Both were being burned as captions. The marker check:
  - drops `[...]`, `(...)` and `*...*` spans and `♪`;
  - removes BLANKAUDIO/SILENCE/MUSIC/NOSPEECH/INAUDIBLE/NOISE from the joined letters;
  - treats an empty result as no speech.

**Human check:** a clip whose only spoken word is "music" or "silence" would also be skipped. That trade-off seemed acceptable.
**Test:**
- `t_extract`: empty output.
- `t_progress`: notice in the OK line.
- `t_brandsteps`:
  - a real no-audio clip with captions and a watermark gives ok, the notice, and the watermark applied;
  - `captionSkipReason`;
  - `isNonSpeechOnly` on the real whisper outputs above, plus speech counter-examples.
- E2E `test_captions_skipped_without_speech`: a no-audio clip and a tone clip both come out OK, both watermarked, each with its notice.

### WR-13: Brand passes ignored the output container

**Commit:** eda3c490
**Files:** `src/util/videocodec.nim` (new), `src/batch/brandsteps.nim`, `src/render/captions.nim`, `src/batch/validate.nim`, `tests/batch/t_brandsteps.nim`, `tests/batch/t_validate.nim`
**Applied fix:** `videoEncodeArgs` and `audioEncodeArgs` pick the encoder from the output extension:
- `.webm`: `libvpx-vp9 -crf 30 -b:v 0 -row-mt 1` and `libopus 128k`.
- mp4/mov/m4v/mkv/ts/avi/flv: `libx264 -crf 18 -preset medium` and `aac 192k`.
- Every video pass also gets `-pix_fmt yuv420p`.

Where they apply:
- the watermark pass, which keeps `-c:a copy`;
- the intro/outro join;
- the caption burn. That burn had the same container-default problem, though the review did not list it.

With brand steps on, `checkOutputs` refuses any other planned extension, once per extension and naming the first input. An example is `.wmv` kept from the input when `outputFormat` is default: `outputFormat: brand steps cannot write '.wmv' files (...); set outputFormat to ...`.
**Test:**
- Builder test for each container.
- Validation test: `.wmv`/`.WMV` give one problem; the other containers and `outputFormat = mp4` are OK.
- Real ffmpeg:
  - `.avi` watermark plus outro comes out `h264,aac`, where the old default was mpeg4;
  - `.ts` watermark comes out `h264`, where the old default was mpeg2video;
  - `.webm` watermark plus outro comes out `vp9,opus`. This part runs only when the ffmpeg has libvpx-vp9 and libopus; it ran here.

### WR-14: Subprocesses have no timeout

**Commit:** 4297113f
**Files:** `src/batch/exec.nim`, `src/batch/brandsteps.nim`, `src/batch/runner.nim`, `tests/batch/t_exec.nim`, `tests/batch/t_runner.nim`, `README.md`
**Applied fix (decision: opt-in, no default):**
- `runCaptured(..., timeoutMs = 0)`. With a positive value it polls (`hasData`/`running`). At the deadline it kills the child and returns code 124 with a final `Error! timed out after <n> and was stopped` line, which `errorTail` and the result line pick up. With 0 it keeps the old blocking read.
- Batch reads `HONEYCLIP_BATCH_STEP_TIMEOUT` (minutes, decimals allowed). It applies the limit to engage, edit, captions (transcript + burn), watermark and intro/outro through `BrandCtx.timeoutMs`.
- `BatchConfig.stepTimeoutMs` overrides the variable: 0 reads the env, a negative value means none.
- A set limit is announced as `[batch] Notice: each step is stopped after 90 min (HONEYCLIP_BATCH_STEP_TIMEOUT)`. A bad value gets a warning and no limit. The README documents it.

**Why no default:**
- A default based on duration cannot be safe. Edit time depends on codec, resolution, CPU and `-j`. Whisper on CPU can run many times slower than real time.
- A wrongly killed multi-hour encode is worse than a hang the user can see and stop.
- The opt-in limit covers unattended runs.

**Limit:** killing a honeyclip child does not kill an ffmpeg that child started (for example in caption burn).
**Test:**
- t_exec: a real ffmpeg reading a 30 s source with `-re` and printing nothing is stopped after 1.5 s with code 124 and the timeout line, and no ffmpeg is left running. A child that finishes under a timeout returns exactly the same output as without one. Also `timeoutText`.
- t_runner: env parsing, the notice, and no notice with `stepTimeoutMs = -1`.

### WR-15: Full-field brand test could not detect font, colour or size regressions

**Commit:** 758ff2aa
**Files:** `tests/batch_e2e/harness.py`, `tests/batch_e2e/test_brand.py`
**Applied fix:** `test_brand_all_fields_populated` now also checks three things:
- **Colour:** at least 40 #ffff00 pixels (high R and G, low B) at the cue times, and fewer than 5 in the watermark-only render.
- **Size:** fontSize 48 covers more than 1.4x the text rows of a fontSize 24 run. Comparing against 96, as the review suggested, does not work at 240p. 48 already wraps into the lower half: 274 rows against 280 for 96.
- **Font:** the glyph mask of a run with another TTF (Times/DejaVu Serif) differs by more than max(60, 4x) the mask difference of a same-font repeat run.

`harness.requires(cond, reason)` replaces `skipUnless` on `CaptionBrandTests` and `FullFieldBrandTests`. Without whisper or a font it still skips locally. Under `HONEYCLIP_REQUIRE_WHISPER=1` every test in the class fails with `missing prerequisite: ...`. This was checked with a stub class: skip by default, fail with the variable set. The `test_harness.py` method-level `skipUnless` was left alone.
**Docs:** 14aa2c61 updates the README batch section for:
- resume path matching, foreign checkpoints and single-file checkpoint names (WR-08);
- skipped captions (WR-12);
- brand containers (WR-13);
- exit codes and the summary printed before posting (WR-09).

### Verification (batch B)

- **Nim tests** pass, built with `-d:enable_vpx -d:enable_svtav1 -d:enable_hevc -d:enable_whisper`, after the last source change:
  - `tests/unit.nim`: 416 OK.
  - `tests/batch/` (all 14 files): `t_runner` 12 (real-exe integration included), `t_checkpoint` 10, `t_exec` 12, `t_brandsteps` 11, `t_validate` 25, `t_templates` 11, `t_toargs` 7, `t_presets` 8, `t_editparse` 5, `t_exportkinds` 6, `t_extract` 7, `t_progress` 6, `t_batch_cli` 7, `t_brand_graphs` 8.
- **Build:** `nimble make` was rebuilt after the last source change: `honeyclip.exe` at 10:11, 115,384,088 bytes.
- `python tests/test_batch.py`: 62 tests OK, none skipped. The whisper model and fonts are present.
- `python tests/test_social.py`: 46 tests OK, 1 skipped (`test_tokens_file_mode_0600`, POSIX only). This includes all 8 `batch --post` tests.

---

_Fixer: Claude (gsd-code-fixer), batch B_
