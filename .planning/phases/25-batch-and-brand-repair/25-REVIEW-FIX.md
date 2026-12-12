---
phase: 25-batch-and-brand-repair
fixed_at: 2026-12-12T09:20:00Z
review_path: .planning/phases/25-batch-and-brand-repair/25-REVIEW.md
iteration: 1
findings_in_scope: 9
fixed: 9
skipped: 0
status: all_fixed
---

# Phase 25: Code Review Fix Report

**Source review:** .planning/phases/25-batch-and-brand-repair/25-REVIEW.md
**Iteration:** 1

The fixes are applied in two batches. Batch A covers CR-01..CR-03, WR-01..WR-05 and IN-01, and the counts above are batch A's. Batch B (WR-06..WR-15) appends its own log below.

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
