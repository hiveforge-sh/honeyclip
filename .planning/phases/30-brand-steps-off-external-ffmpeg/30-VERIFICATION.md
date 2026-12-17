---
phase: 30-brand-steps-off-external-ffmpeg
verified: 2026-12-17T20:20:36Z
status: passed
score: 5/5 must-haves verified
overrides_applied: 1
overrides:
  - must_have: "Branded output matches the previous external-ffmpeg result in duration, frame count and a visual golden check on Windows, Linux and macOS"
    scope: "macOS caption-burn golden only (test_golden_caption_burn skipped on macos-latest); the batch-captions golden (whisper model) has run only on local Windows"
    reason: >
      Homebrew's ffmpeg has no 'ass' filter, so the previous external-ffmpeg caption path cannot run on
      macOS at all and there is no old result to compare against. Caption burn on macOS through ffmpeg-hc
      is exercised in CI by test_noffmpeg_caption_burn (caption pixels drawn, no ffmpeg on PATH) and
      BundledFontTests.test_default_font_is_bundled (default = bundled font), both ok in run 50143101120.
      The caption-burn golden is 1.00000 on Linux x64/arm and windows-native, and ffmpeg-hc is the same
      8.0.1 build on every OS. Watermark and join goldens pass on macOS.
    accepted_by: "Preston Farr (decision 'Recalibrate to 9.1' made knowing this skip; relayed by the orchestrator)"
    accepted_at: "2026-12-17T20:20:36Z"
re_verification:
  previous_status: gaps_found
  previous_score: 3/5
  gaps_closed:
    - "Docs list exactly which commands still need an external ffmpeg after this change (BRAND-09, SC5)"
    - "Branded output matches the previous external-ffmpeg result in duration, frame count and a visual golden check on Windows, Linux and macOS (BRAND-06, SC2)"
  gaps_remaining: []
  regressions: []
---

# Phase 30: Brand Steps Off External ffmpeg Verification Report

**Phase Goal:** Branded batches (watermark, intro/outro, burned captions) run with no ffmpeg on PATH and produce the same output as before, with honest docs on what still needs an external ffmpeg
**Verified:** 2026-12-17T20:20:36Z
**Status:** passed (one scoped override)
**Re-verification:** Yes. Follows gap closure (previous: gaps_found, 3/5, 2026-12-17T18:20:00Z)

## What changed since the previous verification

`git log` since the previous report shows three commits and **no `src/` changes**. The last source change, e4215e65 (exec.nim poll), came before the previous verification and was covered by it.

- a9edc75e `README.md` +1 line: `| \`preview\` | Yes (720p proxy render) |`
- dbf2449c `tests/batch_e2e/golden.py`: watermark ssim 0.9891 -> 0.9771, with the 9.1 calibration recorded in the comment. The join (0.9899) and caption (0.99) thresholds are unchanged.
- 66b7b82a 30-14-SUMMARY.md: the final run table.

## Goal Achievement

### Observable Truths

| # | Truth (ROADMAP SC) | Status | Evidence |
|---|--------------------|--------|----------|
| 1 | A branded batch (watermark, intro/outro, burned captions) completes on a machine with no ffmpeg on PATH | VERIFIED (regression check) | No source changes since the previous VERIFIED result. Run 50143101120 at dbf2449c: `test_batch -k noffmpeg` rc=0 on all 4 OS. On macOS, test_noffmpeg_caption_burn, _check, _introoutro and _watermark_png were all ok. The whisper-model caption tests were skipped in CI, as before. The full captions+watermark+join combo has run on local Windows only. |
| 2 | Branded output matches the previous external-ffmpeg result in duration, frame count and a visual golden check on Windows, Linux and macOS | VERIFIED (override for the macOS caption-burn golden) | Confirmed from the run log myself. ubuntu-24.04: caption-burn 1.00000, join 0.99994 (dframes 1, allowed 1), watermark 1.00000. ubuntu-24.04-arm: 1.00000 / 0.99991 / 1.00000. windows-native: 1.00000 / 0.99994 / **0.98713** (>= 0.9771). macOS: join 0.99991, watermark **0.98734**, caption-burn skipped (no `ass` in Homebrew). `test_batch -k golden` rc=0 everywhere. The recalibration follows the 30-01 rule: min(0.98713, 0.98734) - 0.01 = 0.97713, which rounds down to 0.9771 and is above the 0.95 floor. The local calibration logs agree. cal91.log: watermark ref-new 0.98713, ref-ref1/ref-ref2 1.00000. cal90.log: ref-new 0.99912, unchanged from before. `wmcmp/diff.png` shows the difference along colour-bar and circle edges across the whole frame, with nothing concentrated at the logo. That supports "reference moved in 9.1" rather than "honeyclip changed". |
| 3 | `batch --check` verifies the filters brand steps need instead of requiring ffmpeg on PATH, and a PNG logo works as a watermark | VERIFIED (regression check) | No source change. t_validate rc=0 on all 4 OS. test_noffmpeg_check and test_noffmpeg_watermark_png ok (the latter checks the logo pixel colour). |
| 4 | Asking for `.flv` in a brand step gives a clear error | VERIFIED (regression check) | No source change. t_validate (contains the D-06 .flv test) rc=0 on all 4 OS. |
| 5 | Docs list exactly which commands still need an external ffmpeg after this change | VERIFIED | `preview` row present (README.md:127). I re-audited every caller of `ffmpegBin()`, `ffprobeBin()`, `ffmpegCmd()`, `ffprobeCmd()` and `findFFmpegPath()` and traced each to its importing command (below). Every external-ffmpeg command has a row, and the two ffmpeg-hc commands are listed as "No". |

**Score:** 5/5 truths verified (1 with a scoped override)

### BRAND-09 caller audit (re-done)

| Caller module | Reached from command | README row |
|---------------|----------------------|------------|
| analyze/clips.nim (scene detect :231, export :703, :897) | analyze, chapters, clips, export | analyze/chapters, clips, export |
| render/previews.nim `findFFmpegPath` | export | export |
| render/proxy.nim:253 | preview | preview (new) |
| cmds/exportcmd.nim:457 `ffmpegCmd` | export | export |
| cmds/chapters.nim:344 | chapters | chapters |
| cmds/meta.nim:209 | meta | meta |
| cmds/reframe.nim:464 | reframe | reframe |
| broll/fitting.nim, broll/render.nim (`ffmpegCmd`, `ffprobeCmd`) | broll | broll (ffmpeg + ffprobe) |
| analyze/audio_enhance, audio/ffmpeg_chain, audio/render, cmds/enhance | enhance (voiceover imports audio_enhance) | enhance |
| voice/mix, voice/timing, cmds/voiceover | voiceover | voiceover |
| batch/runner.nim:218, batch/validate.nim:158, cmds/caption.nim:261 (`bundledFfmpegBin`) | batch brand steps, caption burn | listed as "No" (ffmpeg-hc) |

No unlisted caller remains.

### Required Artifacts

| Artifact | Expected | Status | Details |
|----------|----------|--------|---------|
| `src/util/exe.nim`, `src/batch/brandsteps.nim`, `src/cmds/caption.nim`, `src/render/captions.nim`, `src/batch/validate.nim`, `src/util/videocodec.nim` | Brand path on ffmpeg-hc, probe, container list | VERIFIED (unchanged) | No diffs since the previous verification |
| `assets/fonts/LiberationSans-Bold.ttf`, `honeyclip.nimble`, `.github/workflows/build.yml` | Bundled font, ffmpeg-hc build and ship | VERIFIED (unchanged) | |
| `README.md` external-ffmpeg section | Exact list | VERIFIED | `preview` row added; previously PARTIAL |
| `tests/batch_e2e/golden.py` | Thresholds calibrated against the CI references, with the rationale recorded | VERIFIED | Comment records the reference (gyan 9.1 essentials, sha256 prefix and suffix), the measured values and the 9.0 vs 9.1 finding. Parses cleanly |
| `tests/batch_e2e/test_brand_golden.py`, `test_brand_noffmpeg.py` | A/B goldens and tripwire | VERIFIED | Unchanged; pass on 4 OS |

### Key Link Verification

Unchanged from the previous verification (no source changes), and all WIRED. CI run 50143101120 exercises each link end to end on 4 OS: batch runner -> ffmpeg-hc, caption burn -> ffmpeg-hc, `--check` -> probe, and container refusal.

### Behavioral Spot-Checks / CI evidence

| Behavior | Command | Result | Status |
|----------|---------|--------|--------|
| Phase 30 CI block, 4 OS | `gh run view 50143101120 --repo hiveforge-sh/honeyclip --log \| grep -E "GOLDEN\|PHASE30"` | headSha dbf2449c; `PHASE30 failed=0` on ubuntu-24.04, ubuntu-24.04-arm, macos-latest and windows-native; every PHASE30 line rc=0 | PASS |
| Remaining job failures are outside Phase 30 | grep `[FAILED]` in the same log | Linux/macOS: `t_post_cli` "openssl dll". windows-native: `windows icacls owner only` (t_tokens). Both test files were last changed in Phase 24 (2026-12-11). Phase 30 touches neither | Pre-existing, not a regression |
| golden.py valid | `python -I -c "ast.parse(...)"` | ok | PASS |

I did not re-run any local binary spot-checks: there are no source changes since the previous run, which passed them.

### Probe Execution

Step 7c: no `scripts/*/tests/probe-*.sh` declared or present for this phase.

### Requirements Coverage

| Requirement | Source Plan | Description | Status | Evidence |
|-------------|-------------|-------------|--------|----------|
| BRAND-05 | Phase 30 plans | Branded batch completes with no ffmpeg on PATH | SATISFIED | Truth 1; noffmpeg E2E passes on 4 OS |
| BRAND-06 | 30-01, 30-14 | Output matches the external-ffmpeg path on Windows, Linux and macOS | SATISFIED (override: macOS caption-burn golden) | Goldens pass on all 4 OS; the watermark threshold was recalibrated by the documented rule |
| BRAND-07 | Phase 30 plans | `batch --check` verifies filters, PNG logos work | SATISFIED | Truth 3 |
| BRAND-08 | Phase 30 plans | `.flv` refused with a clear error | SATISFIED | Truth 4 (standalone `caption burn -o x.flv` warning still applies) |
| BRAND-09 | Phase 30 plans | Docs state exactly which commands need an external ffmpeg | SATISFIED | Truth 5; full caller audit |

No orphaned requirements. REQUIREMENTS.md still shows BRAND-05..09 as unchecked "Pending". Updating that is the orchestrator's job; I did not edit it.

### Anti-Patterns Found

| File | Line | Pattern | Severity | Impact |
|------|------|---------|----------|--------|
| README.md, tests/batch_e2e/golden.py (changed files) | - | TBD/FIXME/XXX/TODO/HACK | none found | Debt-marker gate passes |
| `tests/batch_e2e/golden.py` | 49 | Watermark SSIM floor lowered to 0.9771 | Info | The golden compares whole frames, so it is now less sensitive to a small watermark change. Logo presence and position are still checked separately by `test_noffmpeg_watermark_png` (pixel colour at the logo, top-left untouched), which passes on all 4 OS. Against FFmpeg 6.1 and 9.0 references the measured value stays at 0.99912-1.00000, well above the floor |
| `src/cmds/caption.nim` | ~261 | No container check before burning | Warning (carried) | `caption burn -o x.flv` gives a raw ffmpeg error |
| `src/util/videocodec.nim` | webm args | No-VP9 build | Warning (carried) | Cryptic "row-mt" error with DISABLE_VPX ffmpeg-hc |
| Linux release ffmpeg-hc | - | WR-06 | Warning (carried) | CUDA 12 runtime + libgomp link; reported up front by the probe |
| Windows honeyclip.exe | - | pcre64.dll | Info (pre-existing) | Not Phase 30 |
| `src/render/proxy.nim` | 255 | Stale "FFmpeg not found in build/bin or PATH" message | Info (carried) | Lookup also covers HONEYCLIP_FFMPEG and beside-app |

### Human Verification Required

None. The macOS caption-burn golden skip is recorded as an override, not an open human item. Its `accepted_by` was relayed by the orchestrator, so the user should confirm the wording if they want it on record verbatim.

### Gaps Summary

Both previous gaps are closed:

1. **BRAND-09:** the `preview` row was added, and the full caller re-audit finds no other unlisted external-ffmpeg command.
2. **BRAND-06:** the user chose to recalibrate rather than pin the reference ffmpeg. The new watermark threshold follows the existing 30-01 rule exactly and is backed by:
   - local calibration logs: 0.98713 against 9.1 versus 0.99912 against 9.0, with ref-vs-ref 1.00000 for both;
   - a diff image that shows reference-side edge changes, not changes at the logo;
   - a CI run at dbf2449c in which every golden on all 4 OS passes.

   The one remaining hole, the macOS caption-burn A/B golden, cannot be closed with Homebrew's ffmpeg because it has no `ass` filter, so the old path produced no output to compare. It is accepted as an override; macOS caption burn is still covered functionally in CI.

Carried, non-blocking follow-ups:
- an FFmpeg 9.1 join-graph hang, which only matters if ffmpeg-hc moves to 9.1;
- a cryptic webm error in no-VP9 builds;
- WR-06 (the Linux release ffmpeg-hc links CUDA 12 runtime and libgomp);
- `caption burn -o x.flv` gives a raw ffmpeg error instead of a clear refusal;
- the batch-captions golden has run on local Windows only, because it needs a whisper model;
- the pre-existing t_post_cli and t_tokens CI failures.

---

_Verified: 2026-12-17T20:20:36Z_
_Verifier: Claude (gsd-verifier)_
