# Phase 31: Hands-On UAT - Research

**Researched:** 2026-12-17
**Domain:** UAT execution and bookkeeping for a Nim CLI (honeyclip v2.0 items, run against the v2.1 hardened build)
**Confidence:** HIGH on the inventory and counts (read from the files); MEDIUM on platform quotas and WSL feasibility (not exercised)

## Summary

No CONTEXT.md exists. The inventory below is built from the frontmatter and body of every `*-VERIFICATION.md` and `*-HUMAN-UAT.md` under `.planning/phases/`. Only phases 19-24 and 26 hold open human items. Phases 15-18, 25, 27, 28, 29 and 30 are `passed` with no human items (25: `human_verification: []`; 27-30: "None required"). Phases 27-30 add no new UAT.

**The audit tool's 20 reconcile exactly.** `gsd-sdk query audit-uat` now returns 0 items (`total_items: 0`), so it cannot reproduce the 20. The 20 are the frontmatter `human_verification` entries of the seven VERIFICATION files: 19:3 + 20:3 + 21:4 + 22:3 + 23:3 + 24:1 + 26:3 = 20. The granular count is **37** (24 expands one frontmatter entry to 14; 20 expands 3 to 6; 21 adds one). Those 37 sit in **11 files** (7 VERIFICATION + 4 HUMAN-UAT) in 7 phases. Using 26's 13 steps instead of its 3 sections gives 47 steps. Report 20 / 37 / 11 files, with the mapping table below.

**Classification of the 37** (primary class): 17 runnable by Claude here (a), 6 need the user's eyes or ears (b), 2 Mac-only (c), 12 live-account or paid (d), 0 fully obsolete (e). Of the 17 in (a), 2 are conditional on a Linux/WSL build (24-13, 26-3). Four items are partly superseded by v2.1 work and must be re-run on the new build, not rediscovered.

**Primary recommendation:** Rebuild first (`honeyclip.exe` is older than two `fix(30)` commits), run the 15 Windows-runnable items scripted in one wave, generate the visual/audio package for the user in a second wave, write exact hand-off commands for Mac and live accounts, and keep a gap-closure plan slot. Surface the open decisions (test accounts, spend cap, WSL Linux build) as `checkpoint:decision` tasks. Do not invent them.

## User Constraints

No CONTEXT.md (user chose to continue without discuss-phase). Binding constraints come from ROADMAP, REQUIREMENTS and STATE:
- UAT is tracked at the granular item level and reports both counts (audit tool's 20 and the file-level items). Includes a gap-closure slot. [CITED: ROADMAP.md Phase 31, STATE.md v2.1 Decisions]
- Live posts use private, unlisted or test accounts; paid API runs have a spend cap (UAT-03).
- Blockers fixed in-milestone; cosmetic findings deferred (UAT-04).
- Research task constraints: no paid APIs, no posting, no downloads during research.

<phase_requirements>
## Phase Requirements

| ID | Description | Research Support |
|----|-------------|------------------|
| UAT-01 | Every check runnable on Windows + WSL (RTX 3090 Ti) is run and recorded | Class (a) list: 15 Windows items plus 2 WSL-conditional, with commands and expected results |
| UAT-02 | Visual/audio checks have prepared commands and a results sheet; user results recorded | Class (b) list: 6 items; sheet layout in "Report shape" |
| UAT-03 | Mac and live-account checks handed off with exact commands; private/test accounts; spend cap | Class (c) 2 and (d) 12; commands copied from 24/26/23/22/21 files; env-var override hooks listed |
| UAT-04 | Blockers fixed in-milestone, cosmetic deferred, both counts reported | 20/37/11 reconciliation, triage rule, gap-closure flow |
</phase_requirements>

## Environment Availability (probed 2026-12-17, read-only)

| Dependency | Required By | Available | Detail | Fallback |
|------------|------------|-----------|--------|----------|
| `honeyclip.exe`, `ffmpeg-hc.exe` | all CLI items | yes, but stale | exe built 2026-12-16 14:13; `e4215e65` and `cb965285` (POSIX `runCaptured` timeout) landed after. Not Windows-relevant, but UAT must run on a current build | `nimble make` first (one Nim compile at a time; spurious "Failed to execute task" is normal, check the exe timestamp) |
| ONNX Runtime + CUDA providers | face/GPU items | yes | `onnxruntime.dll`, `onnxruntime_providers_cuda.dll`, `_shared.dll` beside exe; `build/ort/` | - |
| RTX 3090 Ti | CUDA/NVENC | yes | driver 621.47 | - |
| System `ffmpeg`/`ffprobe`/`ffplay` | preview, enhance, voiceover | yes | WinGet links; `h264_nvenc`, `hevc_nvenc`, `av1_nvenc` present | - |
| Python | `tests/test_*.py`, social e2e | 3.14.2; module `av` missing | `tests/test.py` needs `pip install av` (not needed for UAT items) | - |
| Piper | 23-1, 23-2 | no | `piper` not on PATH | `pip install piper-tts` or `HONEYCLIP_PIPER`; this is a download: ask first |
| DeepFilterNet venv | 22-3 neural listen | no (gone, per 22-HUMAN-UAT) | needs Python 3.11 venv, torch 2.2.2, `soundfile` | Skip neural listen, record as deferred |
| ComfyUI on 127.0.0.1:8188 | 21-3 | no (no response) | `tests/fixtures/comfyui_workflow.json` exists but is a mock workflow | Install is heavy: decision checkpoint (install / mock server / defer) |
| Whisper models | engage/transcript | yes | `~/.cache/whisper/ggml-base.en.bin`, `large-v3-turbo.pt` | - |
| Face test media | face items | yes | `build/test-media/*.mp4` (gitignored; regenerate with `tests/ml/make_test_media.sh`, which downloads two public-domain images) | - |
| Brand/other media | brand, preview | `resources/testsrc.mp4`, `testsrc-hevc.mp4` etc. | logo PNG and intro/outro clips are not in `resources/`; `tests/batch_e2e/harness.py` makes its own | Generate a logo and intro/outro with system `ffmpeg` (lavfi) |
| WSL2 Ubuntu | 24-13, 26-3 | partial | GPU visible via `nvidia-smi -L`; Python 3.12, nim, cmake, nasm present; **no ffmpeg, no CUDA toolkit (`/usr/local/cuda*`), no cuDNN**, no honeyclip checkout (only unrelated runner dirs) | Linux build is a 1-2 h FFmpeg source build; offer Windows stand-in or hand off |
| Social accounts/keys | class (d) | none | no `~/.config/honeyclip`, no `%APPDATA%\honeyclip` token store seen; env: only `GOOGLE_CLOUD_PROJECT` is set (no ELEVENLABS/GEMINI/TikTok/Meta vars) | Hand off |

**Blocking, no fallback:** none. Everything missing has a defer or hand-off path.

## Architectural Responsibility Map

| Capability | Primary Tier | Secondary | Rationale |
|------------|-------------|-----------|-----------|
| Running CLI checks and capturing evidence | Executor (Claude) on Windows | WSL | Deterministic, scriptable, logged |
| Visual/audio judgement | User | Claude pre-checks objective parts | Eyes/ears required |
| Mac, live accounts, paid APIs | User | Claude writes exact commands | No access/credentials/consent |
| Result recording | `31-UAT.md` (single source) | per-phase HUMAN-UAT files updated | One report reconciles both counts |
| Blocker fixes | Gap-closure plan(s) | existing phase tests | Fix, add regression test, re-run item |

## Standard Stack

No new libraries. Tools used: `honeyclip.exe` (rebuilt), system `ffmpeg/ffprobe/ffplay`, `python tests/test_*.py` and `tests/social_e2e` mocks, `tests/ml/*.sh` (Git Bash), `nimble test`. Nothing to install in this phase except optional Piper and DeepFilterNet (both user-approval downloads). No package legitimacy audit needed beyond those two, which are tagged [ASSUMED] by name (`piper-tts`, `deepfilternet` are named in honeyclip's own docs and prior UAT; 22-HUMAN-UAT records a real DeepFilterNet 0.5.6 run).

## Inventory

Key: **a** agent runs here; **a-WSL** agent runs in WSL only if a Linux build exists; **b** user must see/hear (Claude prepares command + sheet); **c** Mac; **d** live account or paid.
Audit# = which of the audit tool's 20 it maps to (`F19-1` = Phase 19 frontmatter entry 1, in file order). "extra" = in the body but not among the 20.

### Phase 19 (3 items; file `19-VERIFICATION.md`) - brand templates

| ID | Check | Audit# | Class | Command and expected | Notes |
|----|-------|--------|-------|----------------------|-------|
| 19-1 | Watermark position/scale/opacity | F19-1 | b | TOML template with `[watermark]`, `honeyclip batch t.toml`, open output | **Superseded in part**: brand steps now run in-process / `ffmpeg-hc` (Phase 30). Re-run with no ffmpeg on PATH. Objective pre-check: pixel colour at logo spot (as `test_noffmpeg_watermark_png`). |
| 19-2 | Intro, main, outro order | F19-2 | a (+b optional glance) | Same batch with intro/outro; extract frames at known times (`ffmpeg -ss`) and compare colours; duration = sum | Order is checkable by frame colour. Use solid-colour intro/outro. |
| 19-3 | Caption preset font/size/colour/position | F19-3 | b | Template `[caption]` preset with subtitles input | Known: bottom margin fixed at 150 px (record, not a finding). Uses bundled Liberation Sans Bold. |

### Phase 20 (6 items; frontmatter 3) - preview

| ID | Check | Audit# | Class | Command and expected | Notes |
|----|-------|--------|-------|----------------------|-------|
| 20-1 | Proxy created at `<name>_proxy.mp4`, 1280x720, smaller | F20-1 | a | `honeyclip preview resources/testsrc.mp4`; `ffprobe` width/height, size | |
| 20-2 | Speed 2-3x realtime | F20-2 | a | Time a 60 s clip (`build/test-media/face4k_60s.mp4`) | **Already measured 2026-12-15 (8.5x CPU).** Re-measure on final build, then tick PREV-02 in REQUIREMENTS.md (still Pending) |
| 20-3 | Live single-line progress | F20-3 | b | `honeyclip preview clip.mp4` in a real terminal | Claude's Bash has no TTY. One command for the user. |
| 20-4 | Encoder selection by backend | extra | a / c | Windows with CUDA backend: log should name `h264_nvenc` (code picks NVENC on CUDA backend, system ffmpeg has `h264_nvenc`); CPU backend: `libx264`. VideoToolbox part is Mac | The file says "Windows uses libx264", code says by backend. Record the real behaviour; fix doc if wrong (cosmetic). Mac part joins 26-1 hand-off. |
| 20-5 | `-o` custom path | extra | a | `preview x.mp4 -o out\dir\p.mp4` | Test a missing parent dir too |
| 20-6 | `-q` quiet | extra | a | `preview x.mp4 -q`; stdout empty | |

### Phase 21 (4 frontmatter, 5 distinct) - broll

| ID | Check | Audit# | Class | Command and expected | Notes |
|----|-------|--------|-------|----------------------|-------|
| 21-0 | No backend exits non-zero naming ComfyUI/GEMINI_API_KEY | F21-1 | a | `honeyclip broll resources/testsrc.mp4 --backend auto` with no key and no server | |
| 21-1 | `broll --help` lists the flags, exit 0 | F21-4 | a | Help now also lists `--allow-insecure-comfy`, `--gpu`, `--no-faces` (v2.1). Update the expectation: the original "7 flags" is a subset | |
| 21-2 | `python tests/test_broll.py` (3 OK, 1 skipped) | extra | a | After `nimble make` | |
| 21-3 | Live ComfyUI render: audio kept, `_broll.json` sidecar | F21-2 | a* | `honeyclip broll v.mp4 --workflow wf.json --render -o out.mp4` | ComfyUI is not installed. **Decision checkpoint**: install locally (free, heavy), run against a small mock server, or defer. Re-run with `-q` to prove faces still run (Phase 27). |
| 21-4 | Veo run; no API key text in output/logs | F21-3 | d | `GEMINI_API_KEY=... honeyclip broll v.mp4 --backend veo --yes` then grep outputs for the key | Paid. Spend cap. Keep a 4 s clip. Cost-gate alone (`--backend veo` without `--yes`, answer `n`) is a free partial: record it as run. |

### Phase 22 (3 items; 22-HUMAN-UAT.md) - enhance

| ID | Check | Audit# | Class | State | Notes |
|----|-------|--------|-------|-------|-------|
| 22-1 | Local DeepFilterNet | F22-1 | a | passed 2026-10-28 (measured) | Re-run only if venv rebuilt. Record "carried: passed" |
| 22-2 | ElevenLabs Voice Isolator + cost prompt | F22-2 | d | skipped, no key | Pair with 23-3 in one session |
| 22-3 | Listening test, long-file chunking | F22-3 | b | ffmpeg backend passed 2026-12-11 (synthetic); neural listen and a real >1 h file still open | Neural listen needs DeepFilterNet venv (decision). Two documented observations (fixed -30 dB silence threshold; -17.4 vs -16 LUFS, the latter fixed by G-1) are not blockers |

### Phase 23 (3 items; 23-HUMAN-UAT.md, all pending) - voiceover

| ID | Check | Audit# | Class | Command | Notes |
|----|-------|--------|-------|---------|-------|
| 23-1 | Piper install, `--download-voice en_US-lessac-medium` (size shown, md5), `--list-voices`, WAV | F23-1 | b (install/download is a) | `honeyclip voiceover --download-voice en_US-lessac-medium`; `honeyclip voiceover tests/fixtures/voice_sample.txt` | Needs `pip install piper-tts` and a voice download: ask first. Claude can verify WAV exists, duration, md5; the user listens |
| 23-2 | Audible ducking | F23-2 | b | `honeyclip voiceover tests/fixtures/voice_sample.srt --video resources/testsrc.mp4 --mix duck` | Claude can measure the dip with `volumedetect` per interval as a pre-check |
| 23-3 | ElevenLabs live TTS; wait at cost prompt before `y` (WR-01 keep-alive) | F23-3 | d | `--backend elevenlabs` with a key | One-sentence script. Spend cap |

### Phase 24 (14 items; 24-HUMAN-UAT.md, all pending; 1 frontmatter entry) - social

Override hooks exist for mocks: `HONEYCLIP_INSTAGRAM_URL`, `HONEYCLIP_INSTAGRAM_UPLOAD_URL`, `HONEYCLIP_TIKTOK_URL`, `HONEYCLIP_<PLATFORM>_AUTH_URL`, and mock servers in `tests/social_e2e/mocks.py`. Tokens go to `social-tokens.json` beside `config.toml` (`%APPDATA%\honeyclip` on Windows). Use a throwaway config dir so real tokens are never touched. [VERIFIED: grep of src/social, README line 811]

| ID | Check | Class | Notes |
|----|-------|-------|-------|
| 24-1 | YouTube login | d | Own Google client id/secret (`HONEYCLIP_YOUTUBE_CLIENT_ID/_SECRET`). Test channel |
| 24-2 | YouTube private upload with metadata | a (dry-run) / d (real) | Dry run: run here, no network. Real: private, delete after |
| 24-3 | Scheduled publish `--at`, time zone | d | Needs `--privacy public` to flip; use a throwaway channel; delete |
| 24-4 | TikTok login (ASSUMED endpoints) | d | Developer app. Record exact errors |
| 24-5 | TikTok Direct Post and link format (ASSUMED) | d | Unaudited app forces self-only |
| 24-6 | TikTok unknown-status message | d (optional) | Hard to force |
| 24-7 | Instagram login, `/me/accounts` (ASSUMED) | d | Business/Creator plus Facebook Page |
| 24-8 | Instagram publish rules, permalink | d | **No private Reels via API; it publishes.** Throwaway account or record "not run" |
| 24-9 | Queue: `--at`, `post list`, `queue run` idempotent, cancel, past time rejected | a (mock) | Run the binary against local mock endpoints via the override env vars; `python -m unittest tests.social_e2e.test_e2e_queue` is the existing proxy. Live confirmation optional |
| 24-10 | Windows Task Scheduler every 5 min, late-run report | a (mock) / d | Create a real scheduled task (the PC runs it) against the mock; delete the task afterwards. Elevation not needed for a current-user task |
| 24-11 | Clean-folder HTTPS: exe plus listed DLLs plus `cacert.pem`, Git/Nim off PATH; rename `cacert.pem` -> hint | a | Folder on this PC with scrubbed PATH approximates a 2nd PC. Login reaching consent needs only a client id (a fake id still reaches the consent/error page; no account needed) |
| 24-12 | Phase 21-23 HTTPS features on fresh binary | a | ElevenLabs voice list / Gemini request without a key: a 401/403 auth error counts as pass; a TLS/DLL error is a blocker. Piper voice download is the same download as 23-1 |
| 24-13 | POSIX token mode 600; `python tests/test_social.py` POSIX test | a-WSL | Needs a Linux honeyclip build (none in WSL now). On `/mnt/c` modes are meaningless; use ext4 |
| 24-14 | Logout and revoke at Google | d | Follows 24-1 |

### Phase 26 (3 sections / 13 steps; 26-HUMAN-UAT.md, all pending)

| ID | Check | Class | Notes |
|----|-------|-------|-------|
| 26-1 | CoreML on Apple Silicon (5 steps) | c | Hand off with exact commands from the file |
| 26-2 | Intel Mac notice (3 steps) | c | Low priority. Hand off |
| 26-3 | Linux NVIDIA (5 steps) | a-WSL / hand-off | **Windows stand-in can run now** (same checks, different OS): `honeyclip reframe <face clip> --gpu cuda --strategy largest-face` expects `[gpu] backend: cuda (NVIDIA GeForce RTX 3090 Ti)`; `A=cpu B=cuda bash tests/ml/compare_backends.sh` expects `BACKENDS: PASS`; `GPU=cuda bash tests/ml/peakmem_4k.sh` expects `PEAKMEM: PASS`. Phases 26 and 28 already proved CUDA on Windows, so re-run on the hardened build and label it "Windows, not Linux". True Linux needs CUDA 12.8 + cuDNN 9 in WSL (not installed) and a 1-2 h build: decision checkpoint (do it or hand off). Step 5 (`engage` with whisper, `HONEYCLIP_ORT_DIR=/nonexistent` fallback) needs no GPU but still a Linux build |

### Class totals

| Class | Count | IDs |
|-------|-------|-----|
| a (Windows, agent) | 15 | 19-2, 20-1, 20-2, 20-4, 20-5, 20-6, 21-0, 21-1, 21-2, 21-3*, 22-1, 24-9, 24-10, 24-11, 24-12 |
| a-WSL (conditional) | 2 | 24-13, 26-3 |
| b (user eyes/ears) | 6 | 19-1, 19-3, 20-3, 22-3, 23-1, 23-2 |
| c (Mac) | 2 | 26-1, 26-2 (plus the Mac part of 20-4) |
| d (live account / paid) | 12 | 21-4, 22-2, 23-3, 24-1, 24-2, 24-3, 24-4, 24-5, 24-6, 24-7, 24-8, 24-14 |
| e (obsolete) | 0 | none fully obsolete |
| **Total** | **37** | |

(*21-3 is conditional on a ComfyUI decision. 24-2 is class d with an agent-run dry-run part; 20-4, 19-2, 23-1 and 26-3 are split-class, assigned to their dominant part.)

### Reconciliation: audit's 20 to granular 37 to 11 files

| Phase | Files holding items | Audit tool (frontmatter) | Granular | Extra items beyond the 20 |
|-------|--------------------|--------------------------|----------|---------------------------|
| 19 | `19-VERIFICATION` | 3 | 3 | 0 |
| 20 | `20-VERIFICATION` | 3 | 6 | +3 (20-4, 20-5, 20-6) |
| 21 | `21-VERIFICATION` | 4 | 5 | +1 (21-2 test_broll.py) |
| 22 | `22-VERIFICATION`, `22-HUMAN-UAT` | 3 | 3 | 0 |
| 23 | `23-VERIFICATION`, `23-HUMAN-UAT` | 3 | 3 | 0 |
| 24 | `24-VERIFICATION`, `24-HUMAN-UAT` | 1 | 14 | +13 |
| 26 | `26-VERIFICATION`, `26-HUMAN-UAT` | 3 | 3 (13 steps) | 0 |
| **Total** | **11 files, 7 phases** | **20** | **37** (47 if 26 is counted by step) | **+17** |

20 + 17 = 37. File-level counting caveat: for 22, 23, 24, 26 the VERIFICATION frontmatter entry and the HUMAN-UAT item are the same check, counted once. 22 is `status: complete` and 23/24/26 are `partial`/`pending`. No other phase in 1-30 has open human items. Phase 25's `human_verification: []` and 27-30 "None" are the confirmation.

## Already covered by Phases 27-30 (re-run, do not rediscover)

| Phase | Gives UAT |
|-------|-----------|
| 27 | `broll -q` keeps faces, `--no-faces`, ComfyUI URL rule with `--allow-insecure-comfy` (affects 21-1 expectations and 21-3) |
| 28 | `--gpu` control in batch, safe CPU retry; real-GPU run recorded in 28-05-SUMMARY (basis for the 26-3 Windows stand-in) |
| 29 | ArcFace re-id in reframe (no human items; the audit's ArcFace deferred override is now closed) |
| 30 | Brand steps without external ffmpeg; goldens on 4 OS; `smoke.yml` always-run brand step. 19-1/19-2/19-3 must run on this path. Open carried warnings (not UAT items): `caption burn` container check, no-VP9 build, Linux `ffmpeg-hc` link note |

## Architecture Patterns

### Execution waves
```
Wave 0  rebuild + environment check + create 31-UAT.md skeleton with all 37 rows and both counts
Wave 1  (a) Windows runnable items, scripted, log each to .planning/phases/31-.../evidence/
Wave 2  (b) package for user: output files + one command block + results sheet; (c)(d) hand-off sheet
Wave 3  gap-closure plan(s) created only if Wave 1/2 found blockers; then re-run affected items
Wave 4  record user results, reconcile counts, update REQUIREMENTS.md/ROADMAP, close
```
Checkpoints (`checkpoint:decision`, do not pre-answer): which test/private accounts per platform; spend cap value in USD for ElevenLabs/Veo (suggest a provider-side limit plus a one-sentence TTS and a 4 s clip, as in PITFALLS 24); build ComfyUI locally or defer 21-3; install Piper and DeepFilterNet (downloads); do the Linux WSL build or hand off 26-3/24-13; allow a real Task Scheduler entry for 24-10.

### Report shape: `.planning/phases/31-hands-on-uat/31-UAT.md`
- Frontmatter: `status`, counts (`audit_tool_items: 20`, `granular_items: 37`, `files: 11`), per-class totals, per-result totals (pass / fail-fixed / fail-deferred / handed / deferred / not-run).
- Section 1 counts and the reconciliation table above (must be re-derived from the rows by a script, not typed).
- Section 2 results table, one row per ID: Audit#, class, status (`pass | fail | blocked | handed-off | deferred | n/a`), date, evidence path, build (`honeyclip --version`/commit), notes. Mark WSL or Windows-stand-in runs explicitly.
- Section 3 user results sheet (b): per item, exact command, what to look for, `Result: ____`, `Notes: ____`.
- Section 4 hand-off sheet (c)(d): exact commands, account/spend rules, cleanup steps (delete posts, cancel queue), "record results here" blanks.
- Section 5 findings: ID, severity (`blocker | cosmetic`), disposition (`fixed in plan 31-NN | deferred to <milestone>`).
Also update the source files (22/23/24/26 HUMAN-UAT result lines) so a later `audit-uat` is consistent. Close PREV-02 in REQUIREMENTS.md (Pending since the 12-15 audit).

### Blocker triage and gap closure
Blocker = wrong or destructive output, crash, TLS/DLL error on a clean machine, key leakage, wrong result vs documented behaviour. Cosmetic = wording, doc mismatches, known limits (150 px margin, `-30 dB` silence threshold). Blockers become `31-NN-PLAN.md` gap-closure plans (planner `--gaps` style): fix, regression test, re-run the failing item, record. Cosmetic goes to a "Deferred" table with reason. Expected candidates: ASSUMED endpoints/fields in TikTok and Instagram (24-4/5/7/8); the doc/code mismatch on preview encoder (20-4); Piper/Windows quirks. These arise from the user's live runs, which may come after the phase's agent work: the plan must allow results to arrive late (status `handed-off` until recorded).

### Anti-patterns
- Marking a hardware item pass because the stand-in passed (PITFALLS 25): label "Windows CUDA" distinct from "Linux CUDA".
- Running live UAT with production tokens or the default config dir. Use a throwaway config dir and `--dry-run` first.
- Running `--yes` on a paid backend without a cap, or letting a retry loop run.
- Committing keys or unscrubbed logs; keys come from env vars only; scrub evidence before commit.
- Two parallel Nim compiles; ASCII-only README edits; trusting `nimble make` output (check the exe).

## Don't Hand-Roll

| Problem | Use instead |
|---------|-------------|
| Mock social endpoints | `tests/social_e2e/mocks.py` and the `HONEYCLIP_*_URL` overrides |
| Face/GPU parity and memory | `tests/ml/compare_backends.sh`, `peakmem_4k.sh`, `cli_gpu_smoke.sh` |
| Brand goldens | `tests/batch_e2e/harness.py`, `golden.py` |
| Face media | `tests/ml/make_test_media.sh` (already generated in `build/test-media/`) |
| Count reconciliation | script over `31-UAT.md` rows, not hand arithmetic |

## Common Pitfalls

1. **Audit tool reports 0.** `gsd-sdk query audit-uat` finds nothing now; do not cite it as the live source of "20". The 20 is a frontmatter count (above). Re-derive with a grep so the report is reproducible.
2. **Stale binary.** Test only after `nimble make`. Verify with the exe timestamp, since the task prints a false failure.
3. **Original expectations are out of date.** 21-1 says 7 flags; the help has more. 20-4 says Windows uses libx264; code keys on backend. Record "expectation updated" instead of failing.
4. **Brand checks pass for the wrong reason.** With ffmpeg on PATH an old external path might run; run with ffmpeg off PATH and confirm `ffmpeg-hc` or the in-process path (Phase 30 harness does this).
5. **Instagram cannot be private**; TikTok and YouTube force private on unaudited apps (honeyclip says so). YouTube upload costs about 1600 quota units of a default 10,000/day [ASSUMED, PITFALLS research]: do not exhaust it with retries.
6. **Claude's shell has no TTY**: 20-3 progress and any cost prompt (`y/n`) must be run by the user; use `--dry-run` or piped `n` for cost gates.
7. **WSL false confidence**: GPU is visible in WSL, but there is no CUDA toolkit, cuDNN or ffmpeg and no repo checkout; do not claim Linux coverage without a real Linux build.
8. **GOOGLE_CLOUD_PROJECT is set** in this environment but no OAuth client id was seen. Ask before assuming a usable YouTube client.

## Assumptions Log

| # | Claim | Section | Risk if wrong |
|---|-------|---------|---------------|
| A1 | YouTube upload ~1600 quota units of 10,000/day; platform private-only behaviour for unaudited apps | Pitfalls | Hand-off sheet under- or over-warns |
| A2 | A fake/placeholder Google client id still reaches the consent or error page for 24-11 | Inventory 24-11 | May need a real client id (user decision) |
| A3 | `h264_nvenc` is chosen on Windows when the CUDA backend is active (from `proxy.nim` code, not run) | 20-4 | Doc fix needed either way |
| A4 | Mock endpoints via env overrides can drive the real binary for 24-9/24-10 | 24-9/10 | Those would shift to class d |
| A5 | `piper-tts` / `deepfilternet` package names (from project docs) | Stack | Verify with slopcheck or user before any install |

## Open Questions

1. **Which accounts and what spend cap?** Unknown. Surface as checkpoints; propose provider-side hard limits plus minimal inputs.
2. **Linux coverage:** build in WSL (1-2 h plus CUDA/cuDNN install) or hand off 26-3 and 24-13? Recommend: run the Windows stand-in now and hand off the Linux items, unless the user wants the WSL build.
3. **ComfyUI:** install or defer 21-3?
4. **Does the user want listening items split across one results sheet or a small HTML page?** Default: markdown sheet in `31-UAT.md` plus a `user-package/` folder with the media and a single `.cmd`.

## Validation Architecture

Nyquist validation is enabled (config has no `nyquist_validation: false`).

### Test Framework
| Property | Value |
|----------|-------|
| Framework | Nim `nimble test` (unit), Python `unittest` e2e (`tests/test_*.py`, `tests/batch_e2e`, `tests/social_e2e`), shell scripts in `tests/ml` |
| Config file | `honeyclip.nimble`; none for Python |
| Quick run | `python tests/test_broll.py` (about 2 s), `python -m unittest tests.social_e2e.test_e2e_queue` |
| Full suite | `nimble test` plus the Python e2e modules; do not run two Nim compiles at once |

### Phase Requirements to Verification Map
| Req | Behavior | Verification | Automated command |
|-----|----------|--------------|-------------------|
| UAT-01 | Every (a) item has a recorded result with evidence | Script parses `31-UAT.md`: all class-a rows have status pass/fail/blocked/deferred and an existing evidence path | `python .planning/phases/31-hands-on-uat/check_uat.py --class a` (Wave 0 creates it) |
| UAT-02 | Every (b) item has a command, a sheet row and a recorded user result | Same script: class-b rows have `command`, and `Result` filled (or status `handed-off` with date) | `check_uat.py --class b` |
| UAT-03 | Every (c)/(d) item is `handed-off` with an exact command; each live item names a private/test account; each paid item names a cap | Script rejects rows missing command, account type, or cap; grep for secret patterns in the file | `check_uat.py --class cd` |
| UAT-04 | Both counts stated and reconcile; each finding is fixed or deferred; no blocker left open | Script recomputes 20 / 37 / 11 from the rows and the source files; checks findings table | `check_uat.py --counts --findings` |

### Sampling Rate
- Per task commit: `check_uat.py` on the edited rows
- Per wave: re-run all class-a commands for the items touched by any fix
- Phase gate: `check_uat.py` green plus full `nimble test` and Python e2e green after any gap-closure fix

### Wave 0 Gaps
- [ ] `31-UAT.md` skeleton with all 37 rows
- [ ] `check_uat.py` (counts, status completeness, secret scan)
- [ ] `evidence/` folder convention; `.gitignore` check so raw logs with paths or tokens are scrubbed
- [ ] Fresh `nimble make`, then record `git rev-parse HEAD` and exe timestamp in the report

## Security Domain

| ASVS | Applies | Control |
|------|---------|---------|
| V2/V3 (auth, session) | yes, live OAuth | Throwaway config dir; revoke at the end (24-14); never commit `social-tokens.json` |
| V5 input | limited | Verify ComfyUI URL rules (27) still hold when run |
| V6 crypto/TLS | yes | 24-11/24-12: TLS reaches services with the bundled `cacert.pem`; missing bundle fails with the hint |
| Secrets | yes | Keys only in env vars; grep evidence for key text (21-4 leak check); scrub before commit |

Threats: leaked API key in logs (Information disclosure) -> grep captured output; public irreversible posts (Repudiation/harm) -> private defaults, `--dry-run`, delete afterwards, cancel queued posts; runaway paid calls (DoS on budget) -> provider-side cap, minimal inputs.

## Sources

### Primary (HIGH)
- `.planning/milestones/v2.0-MILESTONE-AUDIT.md`, `ROADMAP.md` Phase 31, `REQUIREMENTS.md` UAT-01..04, `STATE.md`
- `.planning/phases/19..26/*-VERIFICATION.md`, `22/23/24/26-HUMAN-UAT.md`, `27..30-VERIFICATION.md` (human sections)
- `.planning/research/FEATURES.md` section 5, `PITFALLS.md` 23-26, `SUMMARY.md`
- Local probes 2026-12-17: `gsd-sdk query audit-uat` (0 items), `honeyclip.exe` help for preview/broll/enhance/voiceover/post, build and tool availability, WSL contents, `src/render/proxy.nim`, `src/social/*` override env vars

### Tertiary (LOW)
- Platform quota and private-mode claims (A1): not re-verified this session

## Metadata
**Confidence:** inventory and counts HIGH; classification MEDIUM-HIGH; WSL/mock feasibility MEDIUM
**Research date:** 2026-12-17. **Valid until:** about 2026-12-31 (build state changes with each commit)
