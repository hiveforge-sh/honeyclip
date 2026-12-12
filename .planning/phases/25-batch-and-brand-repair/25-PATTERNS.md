# Phase 25: Batch and Brand Repair - Pattern Map

**Mapped:** 2026-12-11
**Files analyzed:** 22 (9 new, 13 modified)
**Analogs found:** 21 / 22

All paths are relative to the repo root `C:\Users\Preston\git\honeyclip`. Line numbers are from the current tree (clean master).

## File Classification

| New/Modified File | Role | Data Flow | Closest Analog | Match Quality |
|---|---|---|---|---|
| `src/batch/templates.nim` (mod: flatten `brand.*`, defaults, `enabled`, `toArgs` trim) | config/parser | transform | itself (`flattenPostSubtables`, lines 80-151) | exact |
| `src/batch/validate.nim` (new) | utility | transform (validate) | `validateTemplate` in `src/batch/templates.nim:229-288` + `parseActions`/`parseMargin` in `src/main.nim` | role-match |
| `src/batch/exec.nim` (new) | utility | request-response (subprocess) | `startProcess` use in `src/analyze/clips.nim:745`; `execCmdEx` in `src/batch/runner.nim:~165` (anti-pattern) | role-match |
| `src/batch/progress.nim` (new) | utility | event-driven (formatter + lock sink) | `startBatch`/`batchSummary` in `src/util/bar.nim:203-212` (to be replaced) | partial |
| `src/batch/runner.nim` (mod: pipeline, workers, report) | service | batch / file-I/O | itself (`processOneFile`, `runBatch`, lines 1-262) | exact |
| `src/batch/checkpoint.nim` (mod: `pendingFiles`, safe load) | model/store | file-I/O | itself (lines 51-107) | exact |
| `src/cmds/batch.nim` (mod: `--check`, exit codes, resume+post) | controller (CLI) | request-response | itself; arg-error style from `src/cmds/voiceover.nim` `parseArgs` (exit 2) | exact |
| `src/brand/watermark.nim` (mod: honour `scale`, drop dead scale2ref) | utility | transform (ffmpeg filter string) | itself (lines 44-82) | exact |
| `src/brand/concat.nim` (mod: filter-graph join, drop `.tmp`/rand) | utility | transform | itself; `validateConcatFiles` reusable (lines 9-17) | exact |
| `src/brand/styles.nim` (mod: wire to shared preset list) | utility | transform | itself (lines 1-51) | exact |
| `src/render/captions.nim` (mod: `CaptionPresetNames`, `isKnownCaptionPreset`) | utility | transform | itself (`getPreset`, lines 85-137) | exact |
| `src/cmds/caption.nim` (mod: help text, bogus `--style` is an error) | controller (CLI) | request-response | itself (`parseCaptionStyle`, line 50+) | exact |
| `src/transcript/extract.nim` (mod: NDJSON parse) | service | transform / file-I/O | itself (lines 112-152) | exact |
| `src/exportkinds.nim` (new: `(kind, ext)` table) | utility | transform | `setOutput` in `src/edit.nim:136-166` | role-match |
| `src/util/editparse.nim` (new: move `parseActions`/`parseMargin` out of main.nim) | utility | transform | `src/main.nim:165-175, 298-330` (moved verbatim) | exact |
| `src/log.nim` (mod: raising `error` seam) | utility | transform | `error` at `src/log.nim:173-185` | exact |
| `src/main.nim` (mod: `--engage` input-clobber fix) | controller (CLI) | request-response | itself (lines ~494-515) | exact |
| `src/util/bar.nim` (mod: delete `startBatch`/`batchSummary`) | utility | event-driven | itself | exact |
| `tests/unit_batch.nim` (new) + `honeyclip.nimble` task entries | test | unit | `tests/unit_voice.nim` (aggregator) + `tests/voice/t_cli.nim` | exact |
| `tests/test_batch.py` (new) | test | E2E | `tests/test_voice.py` (standalone harness), `tests/social_e2e/test_e2e_batch.py` | exact |
| `tests/unit.nim` (mod: rewrite batch/brand `toArgs` tests at ~3867-3913 and ~4470-4520) | test | unit | itself | exact |
| `tests/social_e2e/test_e2e_batch.py` (mod: remove trimmed-template comment, add full fields) | test | E2E | itself | exact |

No file lacks an analog. The only partial matches are the new progress module (the only existing batch progress code is dead) and the new ffmpeg subprocess helper (no existing argv-list capture helper; `clips.nim` is the closest `startProcess` user).

## Pattern Assignments

### `src/batch/templates.nim` (config/parser, transform)

**Analog:** itself. Generalise `flattenPostSubtables` (lines 80-151) to `flattenSubtables(text, parent)`; apply for `post` then `brand` (D-05).

**Current hard-coded parts to parameterise** (lines 107-111, 143-150):
```nim
if hdr.startsWith("post.") and hdr.len > 5 and line.endsWith("]"):
  inSub = true
  curName = hdr[5 .. ^1].strip()
  continue
...
    if not placed and l.strip() == "[post]":
      out2.add(inlines)
      placed = true
  if not placed:
    out2.add("[post]")
    out2.add(inlines)
```
Replace `"post."`/`5`/`"[post]"` with `parent & "."`/`parent.len+1`/`"[" & parent & "]"`. Keep a `flattenPostSubtables*` wrapper if `tests/social/t_template_post.nim` imports it (it must keep passing).

**Load pattern** (lines 153-159), chain both flattens:
```nim
proc loadTemplate*(path: string): BatchTemplate =
  try:
    let raw = readFile(path)
    result = Toml.decode(flattenPostSubtables(raw), BatchTemplate)
  except CatchableError as e:
    raise newException(IOError, &"Failed to load template: {path}: {e.msg}")
```
After decode add `applyBrandDefaults` (toml_serialization does NOT honour field defaults: scale 0 -> 0.1, opacity 0 -> 1.0, offsets 0 -> 10) and resolve relative brand paths against `parentDir(path)` (D-21; use `absolutePath`/`/`).

**Type change:** add `enabled*: bool` to `CaptionStyleConfig` (lines 21-29, same style as `WatermarkConfig.enabled` at line 7).

**`toArgs` change** (lines 161-232): keep only the `--edit`, `--margin`, `--when-silent`, `--when-normal` blocks (shape below); change engage to `--engage=N`; emit `-ex` only for NLE kinds; delete the `--no-faces`, `--no-transcript`, watermark, intro/outro, caption blocks. Keep this idiom:
```nim
if tmpl.margin != "":
  result.add("--margin")
  result.add(tmpl.margin)
```

---

### `src/batch/validate.nim` (utility, transform) NEW

**Analog:** `validateTemplate` in `src/batch/templates.nim:229-288` for the shape (returns `seq[string]`, one entry per problem, `&"..."` interpolated, `const xxOk = [...]` whitelists, a local `checkBlock` helper):
```nim
const privacyOk = ["", "private", "unlisted", "public"]
...
proc checkBlock(label, privacy, tagsMode: string, warns: var seq[string]) =
  if privacy.toLowerAscii() notin privacyOk:
    warns.add(&"{label}: privacy '{privacy}' is not valid (use private, unlisted or public)")
```
Differences to apply: return `seq[tuple[field, msg: string]]` (D-11 "list every problem by field name"), call the editor's own `parseActions`/`parseMargin`/`parseEngageValue` from `src/util/editparse.nim` wrapped with the raising `error` seam (see `src/log.nim` below), check brand paths with `fileExists` (reuse `validateConcatFiles`, `src/brand/concat.nim:9-17`), whitelist `position` values from `src/brand/watermark.nim:23-37`, preset names from the shared `CaptionPresetNames`. Remove the old `knownFormats` list and the "Both 'edit' and 'engage'" warning (templates.nim:231-241).

**Whisper availability check (D-09)** (RESEARCH, caption section): `avfilter_get_by_name("whisper") != nil` (import style in `src/cmds/whisper.nim:110`) and `findWhisperModel() != ""` (`src/util/fun.nim:15`).

---

### `src/batch/exec.nim` (utility, request-response) NEW

**Analog:** `src/analyze/clips.nim:745-747` (only argv-list `startProcess` user in the tree):
```nim
let process = startProcess(ffmpegPath, args = args,
                            options = {poUsePath, poStdErrToStdOut})
```
Differences: use an absolute exe (`getAppFilename()` / `ffmpegBin()` from `src/util/exe.nim`, never `poUsePath`), close `inputStream`, `readAll` then `waitForExit`. Full helper is given in RESEARCH Pattern 2 (`runCaptured`, `errorTail` splitting on `\r` and `\n`, preferring the last `Error!` line). Ffmpeg arg prefix: `-hide_banner -loglevel error -nostdin -y`.

**Anti-pattern to delete** (`src/batch/runner.nim:~165`, and lines 55 and 96): `execCmdEx(exePath & " " & fullArgs.join(" "))` and `&"\"{ffmpegPath}\" -y -i ..."`; these are B2 (spaces in paths).

**Exe lookup** (copy convention from `src/util/exe.nim:42-50`): `ffmpegBin()` / `ffprobeBin()`; they honour `HONEYCLIP_FFMPEG`, then the build tree, then absolute PATH entries only.

---

### `src/batch/progress.nim` (utility, event-driven) NEW

**Analog (to replace):** `src/util/bar.nim:203-212`:
```nim
proc startBatch*(bar: Bar, totalFiles: int, currentFile: int, filename: string, total: float) = ...
proc batchSummary*(totalFiles, completed, failed: int, elapsed: float) =
  let elapsedMin = elapsed / 60.0
  echo &"\n[batch] Complete: {completed + failed}/{totalFiles} files ({completed} succeeded, {failed} failed) in {elapsedMin:.1f} min"
```
Keep the `[batch]` line prefix convention (used throughout `runner.nim` and `checkpoint.nim:printSummary`). Use `epochTime()` for wall time (the runner's `cpuTime()` at `runner.nim:~120,~170` is the bug). Make `formatBatchStatus(done,total,failed,elapsed)` pure; non-TTY prints plain lines with no `\r` (`isatty(stdout)` from `std/terminal`, already imported in `bar.nim:1`). Full sketch in RESEARCH Pattern 3. Delete `startBatch`/`batchSummary` (no importers).

---

### `src/batch/runner.nim` (service, batch)

**Analog:** itself. Keep these existing pieces:

**Imports/types** (lines 1-24): `BatchConfig`, `BatchResult` shapes; extend with `BatchReport {results, completed, failedCount}` (RESEARCH "Resume" section; keep `{.discardable.}` as in `runBatch` at line 161).

**Output path** (lines 112-121): keep `generateOutputPath(inputFile, inputRoot, outputDir, tmpl.outputSuffix, outputExt)` from `src/batch/discover.nim:24-57`; replace `outputExt = "." & tmpl.outputFormat` with `outputExtFor(fmt)` from `src/exportkinds.nim` (D-14). Extract to a pure `plannedOutput` also used by `--check` and `--resume --post`.

**Per-file result pattern** (lines 143-180): `try: ... except CatchableError as e:` building `BatchResult(path:, success:, error:, durationMs:, outputPath:)`. Keep the shape; change `error` to `errorTail(output)`, `durationMs` from `epochTime`, and stop `discard`ing brand results (lines 154-157): any brand failure -> `success: false`.

**Spawn pattern** (lines 234-241):
```nim
var m = createMaster()
m.awaitAll:
  for i, file in chunk:
    m.spawn processOneFile(file, config.tmpl, inputRoot, outputDir) -> results[i]
```
Replace with `workers` loops pulling from an atomic index and reporting each file under the progress lock (RESEARCH Pattern 4); fallback is this chunk loop with `chunkSize = workers`.

**Checkpoint/resume wiring** (lines 195-212): keep `hasCheckpoint`, `loadCheckpoint`, `pendingFiles`, `newCheckpoint`, `saveCheckpoint`.

**Pipeline order (D-06, D-23):** engage pre-step -> editor -> `caption burn` -> watermark -> intro/outro join, each a separate subprocess writing `<stem>.brand<N><ext>` temps in the output dir (the `.tmp` name at lines 49/84 is why ffmpeg fails with no muxer). Remove `randomize()`/`rand()` (lines 49, 84; also `concat.nim:19`).

**Editor invocation** (lines 124-141): keep `-o <out> --no-open`, add `--progress none -q`, pass argv as a `seq[string]` to `runCaptured`; input goes last.

---

### `src/batch/checkpoint.nim` (store, file-I/O)

**Analog:** itself. Change `pendingFiles` (lines 88-102): current code excludes both lists:
```nim
for f in state.completed:
  processed.incl(f)
for f in state.failed:
  processed.incl(f.path)
```
Drop the `state.failed` loop (D-17); also drop stale `FileResult` entries for retried paths so the summary does not double count. Wrap `to(parseJson(jsonData), CheckpointState)` in `loadCheckpoint` (line 58) so a corrupt file falls back to a fresh run. `saveCheckpoint` (lines 36-49, temp+rename with Windows fallback) is reused unchanged.

---

### `src/cmds/batch.nim` (controller, request-response)

**Analog:** itself plus `src/cmds/voiceover.nim` `parseArgs` (returns `(opts, code)`; usage errors are code 2; tested in `tests/voice/t_cli.nim`).

**Arg loop** (lines 24-62): existing style is `case arg: of "--x": inc i; if i < cArgs.len: ...`. Add `--check`; make missing values a usage error (the existing `--post-to` branch at lines 52-60 already does it right):
```nim
of "--post-to":
  inc i
  if i < cArgs.len:
    try:
      postTo = parsePlatformList(cArgs[i])
    except ValueError as e:
      error &"Invalid --post-to: {e.msg}"
    postFlag = true
  else:
    error "--post-to requires a platform list"
```
Apply the same `else: error ...` to `--template`, `-o`, `-j` (and guard `parseInt`). Note `error` exits 1 (`src/log.nim:185`); CLI convention and D-13 want exit 2 for usage/validation, so use `echo "Error! ..."; quit 2` as at lines 140-141 (`echo &"Error! {planned.err}"` / `quit 2`).

**Post handoff + exit code** (lines 120-153): keep the structure; change the source of outputs to `report.completed` (all completed, resume-safe, the post log dedups) and end with `quit(1)` when `report.failedCount > 0` after posting (D-18/D-19).

**Usage block** (lines 66-77): add `--check` line in the same column format.

---

### `src/brand/watermark.nim` (utility, transform)

**Analog:** itself. `buildWatermarkFilter` (lines 44-82) accepts `scale` but never uses it (dead `buildWatermarkScaleFilter` uses deprecated scale2ref). New form per RESEARCH: probe main width via `initMediaInfo` then
`[1:v]scale=<W*scale>:-1,format=rgba,colorchannelmixer=aa=<op>[wm];[0:v][wm]overlay=<x>:<y>:format=auto` (omit the mixer when opacity is 1.0). Keep the position switch (lines 54-69) and `parseWatermarkPosition` (lines 17-32) unchanged. Existing signature to keep:
```nim
proc buildWatermarkFilter*(imagePath: string, position: WatermarkPosition, offsetX: int = 10, offsetY: int = 10, scale: float = 0.1, opacity: float = 1.0): string
```
(Add a `mainWidth` parameter or a sibling proc.)

---

### `src/brand/concat.nim` (utility, transform)

**Analog:** itself. Keep `validateConcatFiles` (lines 9-17). Replace `buildConcatList`/`cleanupConcatList` (demuxer list, `randomize()` at line 19, `std/tempfiles` import at line 6, `-c copy`) with a pure `buildJoinGraph(main, intro, outro: MediaInfo): string` per RESEARCH "concat FILTER pass" (scale+pad+setsar+fps+format per input, `aresample`/`aformat`, `anullsrc` when no audio, `concat=n=N:v=1:a=1`). Unit-test it as a pure string function.

---

### `src/brand/styles.nim`, `src/render/captions.nim`, `src/cmds/caption.nim` (D-08)

**Analog:** `getPreset` in `src/render/captions.nim:85-137` (single preset source):
```nim
case name
of "traditional": ...
of "modern", "tiktok": ...
else:
  # Default to traditional
  result = getPreset("traditional")
```
Add `const CaptionPresetNames* = ["traditional", "modern", "tiktok"]` and `proc isKnownCaptionPreset*(name: string): bool` beside it. `src/brand/styles.nim:35-51` (`toCaptionStyle`) already calls `getPreset`; extend `CaptionOverrides` (lines 9-15) with `outline`, `shadow`, `backgroundBox` or leave it as the tested helper (RESEARCH recommends keep + test). In `src/cmds/caption.nim` change the help line (line 25 `--style <preset>        Style preset: traditional, modern`) to list `tiktok` too, and make an unknown `--style` an error in `parseCaptionStyle` (starts line 40; `--style` handled via `expecting = "style"`).

Batch calls `honeyclip caption burn -i <edited> -t <workdir>/<stem>.json -o <tmp.ext> --style <preset> [--font F] [--fontsize N] [--color #hex] [--position P] [--outline] [--shadow] [--box]`; flag names come from the caption help text (`src/cmds/caption.nim:12-34`). Only emit boolean flags when true.

---

### `src/transcript/extract.nim` (service, transform/file-I/O)

**Analog:** itself. Current parse (lines 112-152) handles only `jsonData["transcription"]` with `offsets.from/to`; the in-tree whisper filter writes NDJSON `{"start":ms,"end":ms,"text":...}` per line, so `parseJson(jsonContent)` at line ~114 throws. Keep the word-building body unchanged (lines 124-146):
```nim
var word = newWord(text, startMs, endMs, confidence)
if text.startsWith("[") and text.endsWith("]"):
  word.isNonSpeech = true
  word.label = text[1 ..< text.len - 1].toLowerAscii()
result.addWord(word)
```
Add a branch: try whole-document parse + `transcription` key (legacy); on `JsonParsingError`, parse each non-empty line and use `start`/`end`/`text` with default confidence 0.5. Wave 0 task (RESEARCH Pitfall 4).

---

### `src/exportkinds.nim` (utility, transform) NEW

**Analog:** `setOutput` in `src/edit.nim:136-166`:
```nim
case myExport:
  of "premiere", "resolve-fcp7": ext = ".xml"
  of "final-cut-pro", "resolve": ext = ".fcpxml"
  of "shotcut": ext = ".mlt"
  of "kdenlive": ext = ".kdenlive"
```
plus `v1/.v1`, `v2`, `v3` (see RESEARCH Field Map). Build a `const` table `(kind, ext)`, `outputExtFor`, `isNleKind`; make `setOutput` consume it (or add the anti-drift unit test that asserts the table equals `setOutput` for every kind).

---

### `src/util/editparse.nim` (utility, transform) NEW

**Analog:** move verbatim `parseMargin` (`src/main.nim:165-175`) and `parseActions` (`src/main.nim:298-330`); main.nim then imports them. Both call `error`, so batch validation depends on the raising seam.

### `src/log.nim` (utility)

**Analog:** `error` at lines 173-185:
```nim
proc error*(msg: string) {.noreturn.} =
  closeTempDir()
  conwrite("")
  ...
  quit(1)
```
Add `type HoneyclipError* = object of CatchableError` and `var errorRaises* = false`; first line of `error`: `if errorRaises: raise newException(HoneyclipError, msg)`. Compile-check effects (A1 in RESEARCH).

### `src/main.nim` (controller)

**Analog:** itself, lines ~494-515 (the `else:` branch of the option `case`). The `--engage` branch sets `args.engageEnabled` and then falls through to `case expecting: of "": args.input = key`, clobbering the input. Fix by wrapping the `case expecting` in `if not (key == "--engage" or key.startsWith("--engage=")):` (or `continue` after the engage block). Add a regression test (`honeyclip t.mp4 --engage=50`).

---

### `tests/unit_batch.nim` + `honeyclip.nimble` (test, unit) NEW

**Analog:** `tests/unit_voice.nim` is a one-line aggregator:
```nim
import voice/[t_seams, t_script, t_timing, t_mix, t_piper, t_catalog, t_tts, t_provider, t_pipeline, t_cli]
```
Create `tests/unit_batch.nim` importing `batch/[t_templates, t_validate, t_progress, t_exportkinds, ...]` (or put tests in `tests/batch/`). Each file follows the `tests/voice/t_cli.nim` style: `import std/[unittest, strutils, os, osproc]`, `import ../../src/...`, `suite "..."` with `test "..."`/`check`. Tests that need the batch module path can instead follow `tests/social/t_batchpost.nim` (imports `batch/templates`, `social/...` with `--path:src`; helper `tmpDir(name)` using `getTempDir()`).

**Nimble wiring** (`honeyclip.nimble:143-153`): add beside the existing lines
```nim
exec &"nim c {flags} --gcc.exe:\"{gcc}\" --gcc.linkerexe:\"{gcc}\" --path:src -r tests/unit_voice"   # windows, line 144
exec &"nim c {flags} --path:src -r tests/unit_voice"                                                  # posix, line 153
```
two matching `unit_batch` lines. Tests needing an ffmpeg guard with `let haveFfmpeg = ffmpegBin() != ""` (t_cli.nim:48).

### `tests/test_batch.py` (test, E2E) NEW

**Analog:** `tests/test_voice.py` (standalone `unittest` harness with the `find_binary`/`find_ffmpeg`/`probe` helpers at lines 31-67, `ROOT`/`FIXTURES` constants, localhost mocks) and `tests/social_e2e/mocks.py` `SocialTestBase`/`run_hc` (lines 244-250; env scrub, temp cfg, nim `bin` on PATH for pcre64.dll):
```python
def run_hc(self, *args, input=None, timeout=60, env=None):
    return subprocess.run([self.binary, *map(str, args)], env=env or self.env, ...
```
Build fixtures in a temp dir with a space (`"in dir"`), per the RESEARCH Wave 0 list. Caption/engage-with-transcript tests must use the REAL home (SocialTestBase redirects HOME/USERPROFILE to `cfg`, mocks.py:227-229, hiding `~/.cache/whisper`); use `skipUnless(model exists)`. For `--post` partial-failure tests reuse `SocialTestBase`/`MockYoutube` exactly as `tests/social_e2e/test_e2e_batch.py:1-60` does (`self.run_hc("batch", self.inp, "--template", tpl, "-o", self.out, "-j", "1", *extra, timeout=240)`). Hook into `tests/test.py` after the social block (~line 778).

### `tests/unit.nim` regression edits

Rewrite, do not delete: "toArgs with all fields set" (~3867-3885, asserts invalid `cut()`/`nil()`/`mp4`/`--engage viral`), "toArgs with engage set" (~3899-3904, expects `@["--engage","viral"]` -> `@["--engage=viral"]`), "toArgs with boolean flags" (~3906-3913, now false), and the whole `suite "Brand Config"` toArgs tests (~4470-4520: brand flags must now be absent, `toArgs` of watermark-only template == `@[]`).

### `tests/social_e2e/test_e2e_batch.py`

Remove the comment/`EDIT_FIELDS` trimming at lines 8-12 that hid B1 and use a fuller template (`edit`, `margin`, `whenSilent = "cut"`, `outputSuffix`).

---

## Shared Patterns

### Subprocess execution (no shell)
**Source:** RESEARCH Pattern 2 + `src/util/exe.nim:42-50` (`ffmpegBin`).
**Apply to:** `exec.nim`, `runner.nim` (editor, engage, transcript, caption burn, ffmpeg).
Absolute exe only (`getAppFilename()` or `ffmpegBin()`), `startProcess(exe, args = ..., options = {poStdErrToStdOut})`, never `execCmdEx(string)`.

### `[batch]` console output
**Source:** `src/batch/checkpoint.nim:printSummary` (lines 97-107) and `src/batch/runner.nim:196-243`:
```nim
echo &"[batch] Resuming: {pending} files remaining ({completed} completed, {failed} failed)"
```
**Apply to:** progress, summary, `--check`, notices, warnings (`echo &"[batch] Warning: {w}"`, `src/cmds/batch.nim:97-98`).

### Error and exit-code convention
**Source:** `src/cmds/batch.nim:140-141, 150-153` (`echo &"Error! {...}"; quit 2` for usage/validation; `quit code` for runtime), `src/log.nim:173-185`.
**Apply to:** `cmds/batch.nim`. Usage/validation = exit 2, any file failure = exit 1 (D-13, D-18).

### Template-driven fields via `toArgs`
**Source:** `src/batch/templates.nim:161-181` (`if field != "": result.add(flag); result.add(value)`).
**Apply to:** the trimmed `toArgs`; engage uses the single token `--engage=N`.

### Unknown-key strictness
**Source:** toml_serialization (`Unexpected field 'x' while deserializing 'T'`), surfaced by `loadTemplate`'s `except CatchableError` (templates.nim:156-159). Keep; map to exit 2.

### Test conventions (Windows)
**Source:** CLAUDE.md and CONTEXT: tests need `-d:ssl -d:sslVersion=3-x64`, choosenim mingw gcc, `-d:enable_vpx -d:enable_svtav1 -d:enable_hevc -d:enable_whisper`; pipe through `tail`. E2E: `python tests/test_batch.py [-k name]`; testsrc.mp4 breaks `engage` (read-buffer bug), use `testsrc.mkv`.

## No Analog Found

| File | Role | Data Flow | Reason |
|---|---|---|---|
| `src/batch/progress.nim` (lock-protected multi-worker sink) | utility | event-driven | Only existing batch progress code (`bar.nim:startBatch`) is a single-operation CR-redraw bar and is unused. Use RESEARCH Pattern 3 and `std/locks`; closest threaded reference is `src/util/bar.nim:82-110` (`progressWorker`) for the typedthreads/atomics idiom |

## Metadata

**Analog search scope:** `src/batch`, `src/brand`, `src/cmds`, `src/render`, `src/transcript`, `src/util`, `src/social`, `src/main.nim`, `src/edit.nim`, `src/log.nim`, `tests/` (unit, voice, social, social_e2e), `honeyclip.nimble`
**Files scanned:** about 30
**Pattern extraction date:** 2026-12-11
