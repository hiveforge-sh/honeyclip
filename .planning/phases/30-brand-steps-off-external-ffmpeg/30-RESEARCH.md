# Phase 30: Brand Steps Off External ffmpeg - Research

**Researched:** 2026-12-16
**Domain:** FFmpeg 8.0.1 static build (configure whitelist, libass + FreeType + HarfBuzz + FriBidi + zlib on MinGW, Linux and macOS), libavfilter multi-input graphs, batch validation, cross-OS golden testing
**Confidence:** MEDIUM-HIGH overall. Repo facts come from the code and the generated `ffmpeg_sources/ffmpeg/config*.h`, so they are HIGH. Upstream build options were read from the 0.17.5 / 15.2.0 / 1.0.18 / 1.3.2 / 2.15.0 sources, also HIGH. Nobody has built the libass chain on MinGW GCC 11.1 yet, so build-success claims are MEDIUM. Golden-test thresholds are LOW until the spike calibrates them.

## Summary

As built, the in-tree FFmpeg cannot run any brand step. The generated `filter_list.c` contains only `format gblur pad scale` plus audio filters and `whisper`. `config.h` has `CONFIG_LIBASS 0`, `CONFIG_ZLIB 0` and `CONFIG_FFMPEG 0`, and `config_components.h` has `CONFIG_PNG_DECODER 0` [VERIFIED: local build output]. Today's brand path works only because `ffmpegBin()` finds the gyan.dev "full" ffmpeg 9.0 on this machine's PATH [VERIFIED: `ffmpeg -version`]. The configure delta both paths need is small and exact:
- add the filters `overlay,colorchannelmixer,concat,fps,setsar,ass`;
- add `--enable-zlib`, which brings the PNG decoder in through `inflate_wrapper`;
- add `--enable-libass`, built over FreeType, HarfBuzz and FriBidi.

Path B also swaps `--disable-programs` for `--disable-ffplay --disable-ffprobe` and adds a `--progs-suffix`. Nothing else changes in the decoder, encoder, demuxer, muxer, parser or protocol lists. Every one of those the brand passes need is already compiled in.

Five findings change the plan:
1. **Both paths must add the libass stack to `nim.cfg`.** honeyclip statically links the same `libavfilter.a`, and its `filter_list.c` will reference `ff_vf_ass`.
2. **`mesonBuild` hard-codes dav1d's options** (`honeyclip.nimble:1020-1028`). Unknown `-D` options are an error in meson, so it cannot build HarfBuzz or FriBidi until it takes per-package arguments.
3. **zlib 1.3.2's CMake names its static library `libzs.a` on WIN32**, while `zlib.pc` says `-lz`. Without a rename, `-lz` finds nothing or the DLL import library.
4. **Adding `fps` silently changes face analysis.** `faces.nim:368` turns on an `fps=` prefilter when the filter exists.
5. **Path B's "FFMPEG-F1 falls out for free" is false.** A curated ffmpeg that `besideApp("ffmpeg")` finds would also be picked up by the ~20 other callers. It lacks the filters they use (`scdet`, `crop`, `sendcmd`, `drawtext`, `hstack`, `tpad`, `amix`, `sidechaincompress`, `ashowinfo`, ...). Those commands would then regress from working (PATH ffmpeg) to failing, or to silently doing less in the case of `scdet` scene detection. Path B must ship the binary under a suffixed name and use it only for brand steps and caption burn.

Path A (in-process) is buildable on bindings that already exist. `avfilter_graph_parse2` (`ffmpeg.nim:738`) returns the unlinked `[0:v]`/`[1:v]`/`[v]`/`[a]` pads by label, so the existing graph strings need no rewriting. Batch runs brand steps on worker *threads* in the parent process (`runner.nim:6,393`, malebolgia), and `errorRaises` is a plain global (`log.nim:176`). An in-process pass must therefore run in its own honeyclip subprocess, as `caption burn` already does. That keeps process isolation and `timeoutMs` (WR-14).

**Primary recommendation:** Plan 1 is the build spike: dependency packages, `mesonBuild` refactor, configure delta, `nim.cfg` link line, and a filter/decoder availability test. It also exercises the curated CLI through `--progs-suffix`, which costs one configure flag, so the user decides between A and B on evidence. If B is chosen, name the binary `ffmpeg-hc` and resolve it only for brand steps and caption burn. If A is chosen, build `src/brand/render.nim` behind a hidden `honeyclip` subcommand that the batch runs as a subprocess.

## Architectural Responsibility Map

| Capability | Primary Tier | Secondary Tier | Rationale |
|------------|-------------|----------------|-----------|
| Filter/codec availability (overlay, ass, png, ...) | Build system (`honeyclip.nimble` configure + new Packages) | `nim.cfg` link line | Compiled in or not; nothing at runtime can add a filter |
| Brand graph strings | `src/brand/watermark.nim`, `src/brand/concat.nim`, `src/render/captions.nim` (pure string builders) | — | Already tested (`tests/batch/t_brand_graphs.nim`); single source of truth for both paths |
| Running a brand pass | Path A: honeyclip subprocess running `src/brand/render.nim`; Path B: bundled `ffmpeg-hc` subprocess | `src/batch/brandsteps.nim` orchestrates | Batch workers are threads in the parent; per-file passes must stay in child processes for isolation and timeout |
| Step order, temp files, replace-on-success | `src/batch/brandsteps.nim` (`runBrandSteps`, `replaceOutput`) | — | Verified v2.0 behaviour (WR-04); keep unchanged |
| Pre-flight checks (`batch --check` and every batch start) | `src/batch/validate.nim` (`ValidateCtx`, `validateBrand`) | `src/cmds/batch.nim:153` | Validation runs on every batch, not only `--check` |
| Container policy (.flv) | `src/util/videocodec.nim` (`BrandContainers`) | `validate.nim:235-242` (`checkOutputs`) | One constant drives both the encoder choice and the refusal |
| Docs on external ffmpeg | `README.md:384-387`, `README.md:896`, CLAUDE.md | `TROUBLESHOOTING.md` | BRAND-09 |

<user_constraints>
## User Constraints (from ROADMAP.md Phase 30 "Decisions recorded"; no CONTEXT.md exists for this phase)

### Locked Decisions
- The brand path is decided after a build spike. The first plan rebuilds FFmpeg with the overlay, colorchannelmixer, concat, fps, setsar and ass filters, zlib (PNG) and libass + FreeType + HarfBuzz + FriBidi. The user then picks in-process libav* or a curated ffmpeg CLI shipped beside the binary. Only one path is built.
- `.flv` is dropped from brand containers.
- If the curated-CLI path is chosen, FFMPEG-F1 (the remaining ~20 commands) falls out for free. **Research disputes "for free"; see Finding 5 and Open Question 3.**
- From the orchestrator brief: no fontconfig. Stage a font through `fontsdir`. If B: ffmpeg is found through `besideApp("ffmpeg")`. **Research recommends a suffixed name instead; see Open Question 3.**
- Out of scope (REQUIREMENTS.md): doing both the in-process and curated-CLI brand paths.

### Claude's Discretion
- Package versions, build systems per OS, test design, plan breakdown, `--check` wording.

### Deferred Ideas (OUT OF SCOPE)
- FFMPEG-F1: moving the remaining ~20 external-ffmpeg commands (Future Requirements).
- New user-facing features (v2.1 is a hardening milestone).
</user_constraints>

<phase_requirements>
## Phase Requirements

| ID | Description | Research Support |
|----|-------------|------------------|
| BRAND-05 | A branded batch (watermark, intro/outro, burned captions) completes with no ffmpeg on PATH | Configure delta (Q1), build recipe (Q2), path A/B design (Q3), stripped-PATH/tripwire E2E (Q5) |
| BRAND-06 | Branded output matches the previous external-ffmpeg path (duration, frame count, visual golden) on Windows, Linux and macOS | A/B golden strategy, metrics, thresholds, and what cross-OS verification is feasible (Q5) |
| BRAND-07 | `batch --check` verifies the filters brand steps need instead of requiring ffmpeg on PATH, and PNG logos work | Probe design per path (Q4); PNG needs zlib (Q1) |
| BRAND-08 | `.flv` removed from brand containers with a clear error | `videocodec.nim:8`, `validate.nim:235-242`, tests `t_brandsteps.nim:52`, `t_validate.nim:187`, README:896 |
| BRAND-09 | Docs state exactly which commands still need external ffmpeg | Command inventory per path (Q6) |
</phase_requirements>

## Project Constraints (from CLAUDE.md)

- Build FFmpeg with `nimble makeff` (1-2 h). ML libraries come from `nimble makeml` and ORT from `nimble fetchort`. The binary comes from `nimble make`. Do not run builds during research (orchestrator rule).
- The FFmpeg build deliberately disables unused codecs, and the lists live in `honeyclip.nimble`. Extend the whitelist; do not switch to a full build.
- Windows native build: choosenim MinGW GCC 11.1.0 at `~/.choosenim/toolchains/mingw64/`, Git Bash, Python 3.14 meson/ninja. LTO is off on Windows (GCC 11.1 ICE). `nimble make`/`fetchort`/`makeml` print a spurious "Failed to execute task", so check the output files instead.
- Tests: `nimble test`; `python3 tests/test.py` (E2E, needs `pip install av`). Single Nim test on Windows: `bash tests/run_nim_test.sh tests/X.nim`. Never run two compiles at once.
- Global CLAUDE.md: the Ubuntu WSL distro is a hardened CI-runner host; it must not be used for builds or tests here. No interactive sudo from Claude.
- Commit/push only when the user asks. This phase researcher must not commit.

## Standard Stack

### Core (new native packages, all static, pinned and hash-checked like `dav1d`/`x264`)

| Library | Version | Purpose | Source + sha256 provenance |
|---------|---------|---------|-----------------------------|
| libass | **0.17.5** (2026-06-24; fixes CVE-2026-61626/61627) | ASS rendering for the `ass` filter | `https://github.com/libass/libass/releases/download/0.17.5/libass-0.17.5.tar.xz`, sha256 `2dca25c0e0c837ddf00b52011b3f82cac1e4ddd3ad018227806b0c2288864acc` [VERIFIED: GitHub release API asset digest] |
| FreeType | **2.15.0** (2026-10-12) | Glyph loading for libass | `https://download.savannah.gnu.org/releases/freetype/freetype-2.15.0.tar.xz`, sha256 `93cd47eb719c325107f2d3cf087d06299e944c3b48a40b55537302304dea1dd5` [VERIFIED: computed this session from the downloaded tarball; savannah publishes only a GPG `.sig`, so verify the signature once when pinning] |
| HarfBuzz | **15.2.0** (2026-11-19) | Text shaping (required by libass since 0.15) | `https://github.com/harfbuzz/harfbuzz/releases/download/15.2.0/harfbuzz-15.2.0.tar.xz`, sha256 `e2ec49090744383cdbe7df808c1cedaafba06a97be8dc4211fe546ba585f12cb` [VERIFIED: GitHub release API] |
| FriBidi | **1.0.18** (2026-10-29) | Bidi for libass | `https://github.com/fribidi/fribidi/releases/download/v1.0.18/fribidi-1.0.18.tar.xz`, sha256 `1de5e8073d035388b71d0b2d452b1da1f8caeea8a7702997b401fe1b6250727f` [VERIFIED: GitHub release API] |
| zlib | **1.3.2** (2026-02-17) | `inflate_wrapper` → PNG/APNG decoder; also compressed `moov`/MKV | `https://github.com/madler/zlib/releases/download/v1.3.2/zlib-1.3.2.tar.xz`, sha256 `d7a0654783a4da529d1bb793b7ad9c3318020af77667bcae35f95d0e42a792f3` [VERIFIED: GitHub release API]. 1.4 (2026-11-05) exists but is six weeks old; prefer 1.3.2 [ASSUMED: "known-good" judgement] |
| FFmpeg | 8.0.1 (unchanged) | — | Already pinned, `honeyclip.nimble:418-422` |

Check the exact asset URLs once when pinning; the GitHub release `browser_download_url` pattern is standard [ASSUMED].

### Build system per package (recommendation)

| Package | Windows native (MinGW GCC 11.1, Git Bash) | Linux / macOS | Existing nimble machinery |
|---------|-------------------------------------------|---------------|---------------------------|
| zlib | CMake `-DZLIB_BUILD_SHARED=OFF -DZLIB_BUILD_TESTING=OFF`, then **rename `libzs.a` → `libz.a`** | CMake, same flags (static name is `libz.a` off WIN32) | `cmakeBuild` (`:748-811`), rename precedent for ggml (`:814-822`) |
| FreeType | CMake `-DFT_DISABLE_ZLIB=ON -DFT_DISABLE_BZIP2=ON -DFT_DISABLE_PNG=ON -DFT_DISABLE_HARFBUZZ=ON -DFT_DISABLE_BROTLI=ON` | same | `cmakeBuild` (MinGW Makefiles path already proven by svtav1/libfacedetection) |
| FriBidi | meson `-Ddocs=false -Dbin=false -Dtests=false` | same | `mesonBuild` **after refactor** |
| HarfBuzz | meson `-Dfreetype=disabled -Dglib=disabled -Dgobject=disabled -Dcairo=disabled -Dchafa=disabled -Dicu=disabled -Dpng=disabled -Dzlib=disabled -Draster=disabled -Dvector=disabled -Dgpu=disabled -Dsubset=disabled -Dtests=disabled -Dintrospection=disabled -Ddocs=disabled -Dutilities=disabled -Dbenchmark=disabled` | same | `mesonBuild` **after refactor** |
| libass | autotools from the release tarball (configure is pre-generated, so no `autoreconf`, which is missing here): `--disable-fontconfig --disable-libunibreak --enable-directwrite`, NASM asm on | Linux: `--disable-fontconfig --disable-require-system-font-provider --disable-libunibreak`; macOS: `--disable-fontconfig --disable-libunibreak` (Core Text auto) | autoconf branch of `ffmpegSetup` (`:1115-1164`); opus (libtool) installs fine today, see `build/lib/libopus.la` |

Evidence:
- libass `configure.ac` at 0.17.5 has `--disable-require-system-font-provider`. Without fontconfig, DirectWrite or Core Text, configure aborts with "No system font provider!". On desktop Win32, DirectWrite adds only `-lgdi32` and loads DirectWrite with LoadLibrary; Core Text adds `-framework CoreText -framework CoreFoundation` [VERIFIED: libass configure.ac@0.17.5].
- libass bundles `libass/dwrite_c.h`, so MinGW's own DirectWrite headers do not matter [VERIFIED: libass tree@0.17.5].
- libass's own meson file builds HarfBuzz as a subproject with `freetype=disabled, glib=disabled, gobject=disabled, cairo=disabled, tests=disabled`. That is the configuration libass expects [VERIFIED: libass meson.build@0.17.5].
- HarfBuzz 15.2.0 turns `raster`, `vector`, `gpu`, `subset` and `utilities` on by default. Its `with_libstdcxx` defaults to `false`, so it is built not to need libstdc++ at link time [VERIFIED: harfbuzz meson_options.txt@15.2.0].
- FriBidi's meson adds `-DFRIBIDI_LIB_STATIC` to `fribidi.pc` for static builds [VERIFIED: fribidi meson.build@v1.0.18 lines 25-30, 86-91].
- In zlib 1.3.2's CMake, `if(WIN32) set(zlib_static_suffix "s")` and `OUTPUT_NAME z${zlib_static_suffix}`, while `zlib.pc` hard-codes `-lz` [VERIFIED: zlib CMakeLists.txt@v1.3.2 lines 152-153, 220-222; zlib.pc.cmakein].
- libass meson is "secondary" and "not suitable for packaging on non-Windows platforms" (0.17.2 notes), so use autotools on Linux and macOS [CITED: github.com/libass/libass/releases].

### Alternatives Considered

| Instead of | Could Use | Tradeoff |
|------------|-----------|----------|
| libass autotools on Windows | libass meson (the Windows-oriented secondary build) | Avoids libtool. But meson/ninja run gcc without the MSYS shell, so `.pc` files with `/c/Users/...` prefixes (autotools- and meson-installed packages here) may not resolve. Keep it as the fallback if libtool `make install` breaks the way LAME did (`:720-727`) |
| Pinned zlib everywhere | System zlib on Linux/macOS | Fewer packages, but loses hash pinning and uniformity; macOS SDK libz is dynamic (fine), Linux `libz.a` depends on the distro |
| `--enable-libfreetype --enable-libharfbuzz` in FFmpeg | — | Only needed for `drawtext`. Not needed for brand steps; leave off (drawtext_filter_deps="libfreetype libharfbuzz", `configure:3955`) |
| fontconfig | — | Locked out (no fontconfig) |

**Installation:** no package manager. These are new `Package(...)` entries in `honeyclip.nimble`, built by `nimble makeff` / `nimble makeffwin`.

## Package Legitimacy Audit

slopcheck covers npm/PyPI/crates and does not apply to C libraries fetched as upstream tarballs. Provenance came from each project's official GitHub release API, which publishes asset digests, and from savannah for FreeType.

| Package | Registry | Age | Source Repo | Provenance | Disposition |
|---------|----------|-----|-------------|------------|-------------|
| libass 0.17.5 | GitHub release | 6 mo (project ~20 yrs) | github.com/libass/libass | API digest + GPG-signed tag | Approved |
| HarfBuzz 15.2.0 | GitHub release | 4 wk | github.com/harfbuzz/harfbuzz | API digest | Approved (fall back to 14.6.0 if 15.x misbuilds) |
| FriBidi 1.0.18 | GitHub release | 7 wk | github.com/fribidi/fribidi | API digest | Approved |
| zlib 1.3.2 | GitHub release | 10 mo | github.com/madler/zlib | API digest + `.asc` | Approved |
| FreeType 2.15.0 | savannah.gnu.org | 2 mo | gitlab.freedesktop.org/freetype | sha256 computed locally; `.sig` to verify | Approved; planner adds a one-time "verify .sig" step |

**Packages removed:** none. **Flagged:** none.

## Architecture Patterns

### System Architecture Diagram

```
batch worker thread (parent process, malebolgia pool)
  └─ runBrandSteps(work, brand, ctx)                        src/batch/brandsteps.nim:132
       (1) captions:  honeyclip transcript  (in-process whisper filter, unchanged)
                      honeyclip caption burn ──► [ass pass]
       (2) watermark: [overlay pass]  inputs: work file + logo (PNG/JPG)
       (3) intro/outro: [concat pass] inputs: intro?, work, outro?
       each pass → <stem>.brandN.<ext> → replaceOutput() → next step

[X pass] =
  Path A: runCaptured(exePath, ["brand-pass", ...])  → child honeyclip:
            open N inputs (av.nim) → decode → buffer/abuffer src per [i:v]/[i:a] label
            → avfilter_graph_parse2(graph string) → link free pads by label
            → buffersink [v] (+ abuffersink [a], frame_size = encoder.frame_size)
            → libx264/libvpx-vp9 (+ aac/libopus | audio packet copy) → mux → tmp
  Path B: runCaptured(bundledFfmpeg ("ffmpeg-hc"), same argv as today)

validate (every batch start, and --check)                  src/batch/validate.nim
  ValidateCtx{whisperFilter, whisperModel, brandMissing: seq[string]}
  probes: avfilter_get_by_name(overlay, colorchannelmixer, concat, fps, setsar, ass, ...)
          avcodec_find_decoder(AV_CODEC_ID_PNG); encoders libx264/aac/libvpx-vp9/libopus
          Path B additionally: bundled ffmpeg-hc exists (and optionally `-filters` check)
```

### Recommended Project Structure (delta)

```
honeyclip.nimble        # + zlib, freetype, fribidi, harfbuzz, libass Packages; filters; mesonBuild args
nim.cfg                 # + -lass -lharfbuzz -lfribidi -lfreetype -lz (+ -lgdi32 win, CoreText mac)
src/brand/render.nim    # Path A only: runFilterPass (multi-input graph, encode, mux)
src/cmds/brandpass.nim  # Path A only: hidden subcommand wrapping render.nim (isolation + timeout)
src/util/exe.nim        # Path B only: bundledFfmpegBin() ("ffmpeg-hc"), ffmpegBin() unchanged
src/batch/validate.nim  # ffmpeg field -> brand capability probes
src/util/videocodec.nim # drop .flv
tests/batch/t_brand_filters.nim     # new: parse every brand graph against linked libavfilter
tests/batch_e2e/test_brand_noffmpeg.py  # new: stripped PATH / tripwire + golden A/B
```

### Pattern 1: Bind graph pads by label with `avfilter_graph_parse2` (Path A)
**What:** Parse the unchanged graph string. Free input pads come back named `0:v`, `1:v`, `0:v:0`, `0:a:0`, ... and free output pads come back named `v` and `a`. Create a `buffer`/`abuffer` per input pad and a sink per output pad, then `avfilter_link` them. No label rewriting is needed. This is how ffmpeg's own `ffmpeg_filter.c` binds `-filter_complex` [VERIFIED: `build/include/libavfilter/avfilter.h:809-830`: "a linked list of all free (unlinked) inputs ... will be returned here"].
**When:** watermark (two inputs, one output), join (N inputs, `anullsrc` is internal, one or two outputs), caption (one input, one output).
```nim
# Source: libavfilter/avfilter.h (8.0.1) + existing bindings src/ffmpeg.nim:715-757
var ins, outs: ptr AVFilterInOut
check avfilter_graph_parse2(g, graph.cstring, addr ins, addr outs) >= 0
var p = ins
while p != nil:                       # p.name = "0:v" | "1:v" | "0:v:0" | "1:a:0"
  let (fileIdx, kind) = parseLabel($p.name)
  let src = makeBufferSrc(g, streams[fileIdx][kind])   # args from the DECODER: size, pix_fmt,
  check avfilter_link(src, 0, p.filter_ctx, p.pad_idx.cuint) >= 0  # time_base, sar(1/1 if 0), frame_rate
  p = p.next
# same for outs ("v" -> buffersink, "a" -> abuffersink), then avfilter_graph_config
```

### Pattern 2: A single-frame logo input relies on overlay's default `eof_action=repeat`
Today's argv gives `-i logo.png` with no `-loop 1`. The logo is one frame, and overlay (framesync) repeats the last secondary frame after EOF by default [VERIFIED: `ffmpeg_sources/ffmpeg/libavfilter/framesync.c:37-44`, default `EOF_ACTION_REPEAT`, `repeatlast=1`]. In Path A: decode the one logo frame, push it, then send EOF to that source. No looping is needed, and the behaviour matches the CLI.

### Pattern 3: Feed concat inputs in order
`concat` pulls segment *k* only after segment *k-1* ends. Push clip 0's interleaved audio and video frames, EOF both of its sources, drain the sinks, then move to clip 1. Feeding every clip at once makes the push-mode buffersrc queue unboundedly [ASSUMED: libavfilter push semantics; the CLI uses `av_buffersrc_get_nb_failed_requests` to choose an input].

### Pattern 4: Path B binary is brand-only
Build with `--disable-ffplay --disable-ffprobe --progs-suffix=-hc`, which produces `ffmpeg-hc(.exe)` [VERIFIED: `configure:116-118,375`]. Resolve it with a new `bundledFfmpegBin()` that checks `appDir` and `appDir/build/bin`. `ffmpegBin()` keeps its current behaviour, so the other ~20 commands keep using the PATH ffmpeg the user installed.

### Anti-Patterns to Avoid
- **Running a libav pass in the batch parent's worker thread.** `av.nim` raises through `error`, which calls `quit` unless the non-threadvar global `errorRaises` is set (`log.nim:176-179`). A libass or decoder segfault would end the whole batch, losing the "one failed file can't take down the run" isolation. It also loses the `timeoutMs` kill (WR-14). Use a honeyclip subprocess.
- **Naming the Path B binary plain `ffmpeg`.** `besideApp` (`exe.nim:28-34`) already searches `appDir/build/bin`, where `make install` puts programs. The moment `makeff` finishes, every `ffmpegBin()` caller in the dev tree switches to a binary that lacks their filters (Finding 5).
- **Rewriting graph strings with new labels.** Not needed (Pattern 1). The strings are tested in `t_brand_graphs.nim`.
- **Double-escaping the ASS path in Path A.** `runCaptured` passes argv with no shell (`exec.nim:1-2,23`). The CLI hands the `-vf` string to the same libavfilter parser that `avfilter_graph_parse2` uses, so `escapeFilterPath` (`captions.nim:333`) stays correct as is. Pitfall 4's "over-escaped" worry does not apply. Still test `C:`, spaces, apostrophes and non-ASCII [VERIFIED: code; parser equivalence is ASSUMED, MEDIUM].

## Don't Hand-Roll

| Problem | Don't Build | Use Instead | Why |
|---------|-------------|-------------|-----|
| Pixel-format / sample-rate conversion between filters | Manual `sws_scale`/swr before the graph | libavfilter auto-inserts `scale`/`aresample` during negotiation | `libavfilter/formats.c:387,394` set `conversion_filter = "scale"` / `"aresample"` [VERIFIED]. Pitfall 3's "nothing auto-inserts converters" is wrong for libavfilter; concat still needs identical size/SAR, which the graph strings already enforce |
| AAC/Opus fixed frame sizes | Own sample FIFO | `av_buffersink_set_frame_size(sink, enc.frame_size)` (new binding) | AAC needs 1024 samples, Opus 960; the CLI does exactly this [VERIFIED: `buffersink.h:94-100`] |
| Packet interleaving across copied audio + encoded video | Own ordering queue | `av_interleaved_write_frame` (bound, `ffmpeg.nim:665`) + `av_packet_rescale_ts` (`:667`) | Muxer buffers and orders by dts |
| Font discovery on Linux | fontconfig or a font scanner | `fontsdir` + `stageCaptionFont` (`captions.nim:356`) naming the staged family | Locked decision; libass embedded provider matches by family |
| Link-line ordering | Guessing `-l` order | `pkg-config --static --libs libass zlib` output per OS, copied into `nim.cfg` | Pitfall 6 |
| SSIM/PSNR in tests | Python pixel math | External full ffmpeg's `ssim`/`psnr` filters (test-time tool only) | Already the harness pattern (`harness.py:84-108,198-209`) |

## Runtime State Inventory

Not a rename phase, but the binary layout changes:

| Category | Items Found | Action Required |
|----------|-------------|-----------------|
| Stored data | None. Brand temps are per-run (`.brandN`, `.brandbak`) and filtered by `discover.nim:69-79` | none |
| Live service config | None | none |
| OS-registered state | None | none |
| Secrets/env vars | `HONEYCLIP_FFMPEG` (`exe.nim:39`), still honoured for the non-brand commands. Path B: decide whether it also overrides the brand binary (recommend yes, as an explicit user override) | code only |
| Build artifacts | `ffmpeg_sources/ffmpeg` is already configured, and `build/lib/libav*.a` carry the old whitelist. Any honeyclip linked against them lacks the filters. Path B: `build/bin/ffmpeg-hc.exe` and the copy beside `honeyclip.exe` | full `nimble makeff`, then `nimble make`; delete any stale `build/bin/ffmpeg*` |

## Common Pitfalls

### Pitfall 1: `mesonBuild` passes dav1d options to every meson package
**What goes wrong:** `meson setup` for HarfBuzz/FriBidi fails with "Unknown options: enable_docs, enable_tools, enable_examples, enable_tests".
**Why:** `honeyclip.nimble:1020-1028` hard-codes `-Denable_docs=false -Denable_tools=false -Denable_examples=false -Denable_tests=false` for all meson builds. Only dav1d has those options [VERIFIED: code].
**How to avoid:** Move those four into `dav1d.buildArguments` and append `package.buildArguments` in `mesonBuild`. Do the same for `crossWindows`.
**Warning signs:** the meson error appears on the first spike run.

### Pitfall 2: honeyclip itself fails to link after the rebuild, under BOTH paths
**What goes wrong:** `nimble make` / `nimble test` die with undefined `ass_library_init`, `ass_render_frame`, `inflate`, `FT_*`, `hb_*`, `fribidi_*`.
**Why:** `filter_list.c` and `codec_list.c` reference `ff_vf_ass` and `ff_png_decoder` statically. `nim.cfg:12` links `-lavfilter ... -lavutil`, and nothing else for these [VERIFIED: nim.cfg].
**How to avoid:** Add the libraries after line 12: `--passL:"-lass -lharfbuzz -lfribidi -lfreetype -lz"`. Also add `-lgdi32` under `@if windows` (libass DirectWrite on Win32, per `configure.ac`) and `-framework CoreText` under `@if macosx` (CoreFoundation is already linked). Use `pkg-config --static --libs libass zlib` output as the source of truth per OS. On macOS libass may also add `-liconv` [ASSUMED].
**Warning signs:** a link error on the first `nimble make` after `makeff`.

### Pitfall 3: zlib static library name on Windows
**What goes wrong:** FFmpeg configure's `check_pkg_config zlib` succeeds, then the link fails or binds to `libz.dll.a` (a DLL dependency).
**Why:** zlib 1.3.2 CMake on WIN32 outputs `libzs.a` (shared enabled by default → `libz.dll.a` too) [VERIFIED].
**How to avoid:** `-DZLIB_BUILD_SHARED=OFF -DZLIB_BUILD_TESTING=OFF`, then rename `build/lib/libzs.a` → `libz.a` after install on Windows (ggml rename precedent, `:814-822`). On Linux, `ZLIB_BUILD_SHARED=OFF` is also required, or `-lz` picks `build/lib/libz.so` and the binary depends on the build dir.

### Pitfall 4: libass refuses to configure on Linux without a font provider
**What goes wrong:** `configure: error: ... No system font provider!` (exit 78).
**How to avoid:** `--disable-require-system-font-provider` on Linux only [VERIFIED: configure.ac@0.17.5]. Keep DirectWrite on Windows and Core Text on macOS: they resolve the default "Arial Bold" captions (`captions.nim:106-107,129-130`) exactly as before.

### Pitfall 5: captions burn nothing on Linux (exit 0)
**What goes wrong:** The default presets name `fontName: "Arial Bold"` with `fontFile: ""`, so `stageCaptionFont` stages nothing (`captions.nim:361`). With no provider, libass's `ass_font_select` finds no family. FFmpeg passes no default font or family (`vf_subtitles.c:283`, `ass_set_fonts(renderer, NULL, NULL, 1, NULL, 1)`), so nothing is drawn.
**Evidence:** `ass_fontselect.c@0.17.5:884-940`: family → family_default (NULL) → provider fallback (none) → path_default (NULL) → "failed to find any fallback" [VERIFIED].
**How to avoid:** When `fontFile` is empty, stage `getDefaultFontPath()` (`captions.nim:79-88`; Linux uses DejaVuSans-Bold) when it exists, so the ASS names that family. A cleaner alternative is to ship one OFL font. Apply this on Linux at least, or on every OS for deterministic goldens. The existing `caption_diff` E2E check (`test_brand.py:35-51`) catches the failure.
**Warning signs:** a `fontselect: failed to find any fallback` warning in libass logs.

### Pitfall 6: Enabling `fps` changes face analysis
**What goes wrong:** `faces.nim:368-380` inserts `fps=<maxFps>` before detection whenever `avfilter_get_by_name("fps") != nil`. It has been absent so far, so engage/reframe face sampling changes with no code change, and Phase 28/29 calibrations shift [VERIFIED: code].
**How to avoid:** Decide explicitly (Open Question 4). The recommended default for this hardening phase keeps current behaviour: gate the prefilter behind a constant or flag. Otherwise re-run the face/tracking tests and record the change.

### Pitfall 7: Path B regresses other commands
**What goes wrong:** With a plain `ffmpeg` in `build/bin` or beside the exe, `clips`/`chapters`/`analyze` scene detection (`clips.nim:225-240`, `scdet`) silently returns no scenes. `reframe` (`crop`+`sendcmd`) and `broll` (`tpad`, `setpts`) fail, as do `voiceover` (`sidechaincompress`, `amix`), `export` previews (`drawtext`, `hstack`, `split`, `select`, `thumbnail`) and `enhance` (`ashowinfo`, `null` muxer chains).
**How to avoid:** Pattern 4 (`--progs-suffix=-hc` plus a brand-only resolver).

### Pitfall 8: Path B binary cannot start from `build/bin` on Windows
**Why:** ffmpeg built with choosenim MinGW links `libwinpthread-1.dll`, `libgcc_s_seh-1.dll`, and `libstdc++-6.dll` and `libgomp-1.dll` through whisper/ggml and x265. Those DLLs sit beside `honeyclip.exe` at the repo root, not in `build/bin` [ASSUMED: check with `objdump -p build/bin/ffmpeg-hc.exe | grep "DLL Name"` in the spike].
**How to avoid:** `nimble make` copies `ffmpeg-hc.exe` beside `honeyclip.exe`. The resolver prefers `appDir`.

### Pitfall 9: Path A parity details the CLI did for free
- Encoder options: x264 `crf=18 preset=medium`, `yuv420p`; VP9 `crf=30 b=0 row-mt=1`; AAC 192k / Opus 128k (`videocodec.nim:17-31`). Set them through `av_opt_set(priv_data, ...)`, and set `AV_CODEC_FLAG_GLOBAL_HEADER` for formats that want it (`av.nim:286,341` does this).
- Audio stream copy (`-c:a copy`) in the watermark and caption passes. Remux packets, rescale timestamps, and copy codecpar (`av.nim:262` `addStreamFromTemplate` shows how).
- The CLI copies global metadata and chapters from the first input that has them. Chapters survive watermark/caption today, while join loses them, because input 0 is the intro. Replicate that or document the change (Pitfall 20 in research).
- `.m4v` maps to the `ipod` muxer (`CONFIG_IPOD_MUXER 1`). Use `avformat_alloc_output_context2(nil, nil, file)` (`av.nim:250`), as the CLI does.
- Flush: send a NULL frame to every buffersrc, drain the sinks until EOF, then flush the encoders and write the trailer.
- Frame/packet unref every iteration (Pitfall 22 in research). Use `defer`-based cleanup before `replaceOutput` (Pitfall 21).

### Pitfall 10: The Windows FFmpeg link of programs (Path B)
`archiveFfmpegLibsDirectly` (`:663-688`) works around mingw32-make's 8191-character limit for library archives. The `ffmpeg_g.exe` link line is untested in this setup [ASSUMED LOW risk; the spike shows it].

### Pitfall 11: The libtool `make install` break on Windows (libass autotools)
The precedent cuts both ways. LAME needed a manual install (`:720-727`), while opus installs through libtool (`build/lib/libopus.la`). If libass's install fails, copy `libass/.libs/libass.a`, `libass/ass/*.h` and a generated `libass.pc` by hand, or switch libass to meson on Windows.

## Code Examples

### Configure delta (both paths)
```nim
# honeyclip.nimble:1169  (Source: existing graph strings watermark.nim:73-76, concat.nim:29-41, captions.nim:348-350)
filters.add "scale,pad,format,gblur,aformat,abuffer,abuffersink,aresample,atempo,anull,anullsrc,volume,loudnorm,asetrate,astats,afftdn,highpass,equalizer,deesser,ametadata,anullsink,silencedetect,acrossfade".split(",")
filters.add "overlay,colorchannelmixer,concat,fps,setsar,ass".split(",")   # NEW

# New Packages (ffFlag drives setupCommonFlags :1193-1195)
let zlib     = Package(name: "zlib", ..., buildSystem: "cmake",
                       buildArguments: @["-DZLIB_BUILD_SHARED=OFF", "-DZLIB_BUILD_TESTING=OFF"],
                       ffFlag: "--enable-zlib")
let freetype = Package(name: "freetype", ..., buildSystem: "cmake",
                       buildArguments: @["-DFT_DISABLE_ZLIB=ON","-DFT_DISABLE_BZIP2=ON","-DFT_DISABLE_PNG=ON",
                                         "-DFT_DISABLE_HARFBUZZ=ON","-DFT_DISABLE_BROTLI=ON"])
let fribidi  = Package(name: "fribidi", ..., buildSystem: "meson",
                       buildArguments: @["-Ddocs=false","-Dbin=false","-Dtests=false"])
let harfbuzz = Package(name: "harfbuzz", ..., buildSystem: "meson", buildArguments: HbArgs)
let libass   = Package(name: "libass", ..., # autoconf
                       buildArguments: assArgs(),   # per-OS, see Standard Stack
                       ffFlag: "--enable-libass")
# setupPackages(:509): result &= [zlib, freetype, fribidi, harfbuzz, libass] BEFORE ffmpeg configure
# Path B only, in setupCommonFlags: "--disable-programs" -> "--disable-ffplay --disable-ffprobe --progs-suffix=-hc"
```
PNG/APNG decoders turn on automatically: `png_decoder_select="inflate_wrapper"` and `inflate_wrapper_deps="zlib"` (`configure:2911,3091`). Neither decoder is in `disableDecoders` [VERIFIED]. `--disable-autodetect` stays: zlib is an autodetect library (`configure:341`), so it needs the explicit `--enable-zlib` [VERIFIED]. Path B's `ffmpeg_select` also forces in `aformat anull atrim crop format hflip null rotate transpose trim vflip` (`configure:4142-4145`) [VERIFIED].

### Filter-availability unit test (Wave 0, red until rebuilt)
```nim
# tests/batch/t_brand_filters.nim  (bindings: src/ffmpeg.nim:738-757; decoder probe needs avcodec_find_decoder_by_name or AV_CODEC_ID_PNG)
for name in ["overlay","colorchannelmixer","concat","fps","setsar","ass","scale","pad","format",
             "aresample","aformat","anullsrc","buffer","abuffer","buffersink","abuffersink"]:
  check avfilter_get_by_name(name) != nil
for g in [buildWatermarkGraph(wpBottomRight,10,10,0.1,0.8,320), buildJoinGraph(clips,1).graph,
          buildASSFilter("x.ass")]:
  let fg = avfilter_graph_alloc(); var i, o: ptr AVFilterInOut
  check avfilter_graph_parse2(fg, g.cstring, addr i, addr o) >= 0   # fails "No such filter" today
```

## Q1. Component inventory: brand steps and `caption burn` vs the current build

Derived from the graph strings and argv in the code. Status comes from `config_components.h` and `filter_list.c` of the local build [VERIFIED].

| Component | Used by | Evidence | In build? |
|-----------|---------|----------|-----------|
| **filter** `scale` | watermark (logo), join | `watermark.nim:73`, `concat.nim:29` | yes |
| `format` | watermark, join | `watermark.nim:73`, `concat.nim:30` | yes |
| `colorchannelmixer` | watermark when opacity < 1 | `watermark.nim:75` | **NO** |
| `overlay` | watermark | `watermark.nim:76` | **NO** |
| `pad` | join | `concat.nim:30` | yes |
| `setsar` | join | `concat.nim:30` | **NO** |
| `fps` | join | `concat.nim:30` | **NO** |
| `aresample`, `aformat` | join | `concat.nim:34` | yes |
| `anullsrc` | join (silent inputs) | `concat.nim:36` | yes |
| `concat` | join | `concat.nim:39-41` | **NO** |
| `ass` (+ libass) | caption burn | `captions.nim:348-350`, `CONFIG_LIBASS 0` | **NO** |
| `buffer`/`buffersink`/`abuffer`/`abuffersink` | Path A plumbing | — | yes |
| **decoder** `png` | watermark logo (PNG) | `CONFIG_PNG_DECODER 0` (`inflate_wrapper` needs zlib) | **NO** (JPEG works: `mjpeg` 1) |
| decoders `h264` `hevc` `vp9`/`libvpx_vp9` `libdav1d` `mpeg4` `aac` `opus` `mp3` `pcm_s16le` | reading the edited main clip, intro/outro | config_components.h | yes |
| **encoders** `libx264`, `aac` (all containers except webm); `libvpx_vp9`, `libopus` (webm) | `videocodec.nim:17-31` | config_components.h | yes |
| **demuxers** `mov` (mp4/mov/m4v), `matroska` (mkv/webm), `mpegts`, `avi`, `image2` / `image_png_pipe` / `image_jpeg_pipe` (logo) | inputs | config_components.h | yes |
| **muxers** `mp4`, `mov`, `ipod` (.m4v), `matroska`, `webm`, `mpegts`, `avi` | outputs | config_components.h | yes; `flv` **disabled by design** (`honeyclip.nimble:322`) |
| **parsers** `h264` `hevc` `vp9` `aac` `png` `mjpeg` | demux | config_components.h | yes |
| **protocol** `file` | all | `--enable-protocol=file` (`:1184`) | yes |
| **bsfs** | none needed (audio copy stays in the same container) | `--disable-bsfs` (`:1182`) | n/a |

**Exact configure delta:**
- Both paths: `--enable-filter=` gains `overlay,colorchannelmixer,concat,fps,setsar,ass`; add `--enable-zlib --enable-libass` through the new Packages' `ffFlag`.
- Path B only: `--disable-programs` → `--disable-ffplay --disable-ffprobe --progs-suffix=-hc`.
- Nothing else. Do **not** add `subtitles`, `drawtext`, `--enable-libfreetype` or `--enable-libharfbuzz`.

## Q2. Build recipe and risk

**Order inside `ffmpegSetup`:** zlib → FreeType → FriBidi → HarfBuzz → libass → (existing packages) → FFmpeg configure. The package loop builds them in sequence (`:1073-1164`). `dirName()` (`:542-561`) derives the directory correctly for `libass-0.17.5`, `freetype-2.15.0`, `fribidi-1.0.18`, `harfbuzz-15.2.0` and `zlib-1.3.2`. `tar xf` handles `.tar.xz`, as the FFmpeg tarball already shows.

**pkg-config wiring:**
- `makeff` sets `PKG_CONFIG_PATH` to `build/lib/pkgconfig`, plus lib64/multiarch on Linux (`:1660-1671`).
- FFmpeg configure runs with `--pkg-config-flags="--static"` (`:1688,1703`). Its libass check, `require_pkg_config libass "libass >= 0.11.0"` (`configure:7028`), therefore pulls in `Requires.private: freetype2 fribidi harfbuzz` and `Libs.private` (`-lgdi32` / frameworks).
- Windows has Chocolatey `pkg-config` 0.28 [VERIFIED: `pkg-config --version`].
- If the libass check fails on the C++ runtime, append `-lstdc++` to `harfbuzz.pc` `Libs.private`, the same way the nimble already patches `whisper.pc` (`:847-861`). HarfBuzz defaults to `with_libstdcxx=false`, so it should not be needed [VERIFIED option; outcome ASSUMED].

**Platform notes:**
- *Windows native:*
  - Autotools packages build through Git Bash with `CONFIG_SHELL=/usr/bin/sh` and `-D_FORTIFY_SOURCE=0` (`:1150-1156`); NASM sits at `/c/Program Files/NASM` (present).
  - CMake uses MinGW Makefiles with explicit gcc/g++/mingw32-make (`:771-778`). Meson comes from `%APPDATA%/Python/Python314/Scripts` (meson 1.10.1, ninja 1.13 present).
  - libass needs nothing special for DirectWrite (bundled `dwrite_c.h`).
  - Keep FFmpeg's `--disable-x86asm` (`:1692`) unchanged.
- *makeffwin (Linux→MinGW cross):* meson needs the cross file (`:1030-1047`); `x86_64-w64-mingw32-pkg-config` must exist. CMake cross args are already in `cmakeBuild`. Autotools uses `--host=x86_64-w64-mingw32` (`:1126`).
- *Linux:* libass `--disable-fontconfig --disable-require-system-font-provider`. CI runners have g++ for HarfBuzz.
- *macOS:* libass picks up Core Text automatically; add `-framework CoreText` to `nim.cfg`.

**Risk:**
- Windows native: MEDIUM-HIGH. No one has built this chain with GCC 11.1, the libtool install is uncertain, there are two new build systems, and the `nim.cfg` link order is new.
- Linux: LOW-MEDIUM (mainstream autotools/meson).
- macOS: MEDIUM. It can be verified only on CI, and frameworks/iconv must be linked.

**Time:** the dependencies take minutes each. Every FFmpeg reconfigure means a full FFmpeg rebuild (the 1-2 h figure in CLAUDE.md). The spike should get the dependencies building and `pkg-config --static --libs libass` resolving *before* the first FFmpeg reconfigure. One way is a `-d:`/env switch that stops `makeff` after the dependency stage [ASSUMED: does not exist yet; planner's call].

## Q3. Path A vs Path B cost

### External-ffmpeg call sites (grep of `ffmpegBin|ffmpegCmd|ffprobeBin|ffprobeCmd`, 18 files) [VERIFIED]

| Site | Command(s) | What it uses |
|------|-----------|--------------|
| `batch/brandsteps.nim:187` (watermark), `:225` (join) via `runner.nim:218` | batch brand steps | Q1 table |
| `render/captions.nim:484,504` (default arg) | `caption burn` (`cmds/caption.nim:263`) and batch captions (`brandsteps.nim:158`) | `ass`, x264/vp9, audio copy |
| `batch/validate.nim:25,46,192-194` | batch validation | lookup only |
| `analyze/clips.nim:231` | `analyze`, `chapters`, `clips` scene detection (`cmds/analyze.nim:306`, `cmds/chapters.nim:280`, `cmds/clips.nim:255`) | `scdet`, `null` muxer. Silently returns no scenes without ffmpeg |
| `analyze/clips.nim:703,897` | `clips --export`, `export` multi-aspect (`cmds/exportcmd.nim:650`) | x264, `crop`, ffmetadata input, `+faststart` |
| `cmds/chapters.nim:344` | `chapters` (embed) | ffmetadata, `-codec copy` |
| `cmds/meta.nim:209` | `meta` | ffmetadata, copy |
| `cmds/reframe.nim:464` | `reframe` | `sendcmd`, `crop`, `scale`, x264 |
| `cmds/exportcmd.nim:457`, `render/previews.nim:43` | `export` (viz/previews) | `drawtext` (needs libfreetype), `hstack`, `split`, `select`, `thumbnail`, concat demuxer |
| `broll/fitting.nim:48-54`, `broll/render.nim:62-150` (+ ffprobe `:82`) | `broll` | `tpad`, `setpts`, `scale`, `fps`, concat demuxer, ffprobe |
| `audio/ffmpeg_chain.nim:24`, `audio/render.nim:28,69`, `analyze/audio_enhance.nim:72,93`, `cmds/enhance.nim:154` | `enhance` | `afftdn`, `highpass`, `equalizer`, `deesser`, `loudnorm`, `acrossfade`, `ashowinfo`, wav |
| `voice/mix.nim:37,71,98`, `voice/timing.nim:116`, `cmds/voiceover.nim:271` | `voiceover` | `sidechaincompress`, `amix`, `atempo` |

### Path B (curated CLI)
- **Build:** the flag swap plus `--progs-suffix=-hc` (Pattern 4).
- **`nimble make`:** copy `build/bin/ffmpeg-hc(.exe)` beside `honeyclip(.exe)` on all OSes (Pitfall 8).
- **Packaging:** `build.yml` uploads only the honeyclip binary, so release packaging needs the second file.
- **Size:** the CLI statically links x264, x265, SVT-AV1, dav1d, vpx, opus, lame and whisper/ggml, so expect tens of MB [ASSUMED: measure in spike].
- **Resolution:** add `bundledFfmpegBin()`: `HONEYCLIP_FFMPEG`, then `appDir/ffmpeg-hc`, then `appDir/build/bin/ffmpeg-hc`. Do not fall back to PATH, because brand steps must not depend on PATH. Brand steps and caption burn use it; `ffmpegBin()` stays as it is.
- **Nim changes:** `BrandCtx.ffmpeg` gets its value from the new resolver (`runner.nim:218`), as does the `burnCaptionsCaptured` default (`captions.nim:484`). Validation changes per Q4. The argv stays identical, so parity is close to guaranteed.
- **License:**
  - `patches/ffmpeg.patch` moves `libx264`/`libx265` from `EXTERNAL_LIBRARY_GPL_LIST` to `EXTERNAL_LIBRARY_VERSION3_LIST`. As a result the build reports `CONFIG_GPL 0` and `FFMPEG_LICENSE "LGPL version 3 or later"` while statically containing GPLv2+ x264/x265 [VERIFIED: patch, `config.h:5`].
  - A shipped `ffmpeg-hc -L`/`-version` would therefore print a license claim the binary does not meet. That would sit beside a project licensed Unlicense (`LICENSE`).
  - honeyclip.exe already carries the same static x264/x265, so the exposure is not new, but B makes it visible as a separate GPL-class program. Redistributing a GPL binary requires offering the corresponding source [ASSUMED: general GPL knowledge, not legal advice].
  - The added libraries are compatible: libass ISC, HarfBuzz MIT-style, FriBidi LGPL-2.1+, zlib zlib license. FreeType is FTL or GPLv2+ dual-licensed; the FTL "requires you to explicitly cite the FreeType project in your product's documentation" [VERIFIED: LICENSE.TXT in the 2.15.0 tarball].
- **Effort:** about 1 plan after the spike (resolver, copy step, validate, E2E).
- **FFMPEG-F1 is not free:** each command needs its filters whitelisted (`scdet crop sendcmd drawtext(+freetype/harfbuzz flags) hstack split select thumbnail tpad setpts sidechaincompress amix ashowinfo` ...) and a per-command test.

### Path A (in-process)
- **New `src/brand/render.nim`:** `runFilterPass(inputs, graph, outPath, enc)` with N inputs. Each input gets a demuxer and a decoder per needed stream. A single-frame image input works through overlay repeat. Pads are bound by label (Pattern 1). The join feeds inputs in order (Pattern 3). Sinks are `[v]` and optional `[a]`, with `av_buffersink_set_frame_size`. Encoders are configured per `videocodec.nim`, audio is either copied or encoded, and output goes to `av_interleaved_write_frame`, then flush and trailer.
- **Buffersrc args from the decoder:**
  - video: `video_size`, `pix_fmt`, `time_base` (stream tb), `pixel_aspect` (1/1 when 0/1 or 0), `frame_rate` (avg_frame_rate);
  - audio: `time_base=1/sr`, `sample_rate`, `sample_fmt`, `channel_layout`.
  - `ffmpeg.nim` binds `av_opt_set_chlayout` (`:560`), so the FFmpeg 7+ `AVChannelLayout` API is in use.
- **New bindings:** `av_buffersink_set_frame_size`, `av_buffersink_get_format`/`get_sample_rate`/`get_ch_layout`/`get_frame_rate`/`get_sample_aspect_ratio`, `avcodec_find_decoder_by_name` (or the PNG id) and `AVFilterInOut` field access (the type already exists at `ffmpeg.nim:715-719`).
- **Mismatched intro/outro:** the graph already normalises size, SAR, fps, pix_fmt, rate and layout. Silent inputs use `anullsrc d=<container duration>` (`concat.nim:36`); container vs stream duration can be a frame off. Behaviour stays at parity with today.
- **Subprocess wrapper:** add a hidden subcommand, e.g. `honeyclip brand-pass watermark|join ...`, and have caption burn call `render.nim` directly. `brandsteps.nim` invokes it through `runCaptured(ctx.exePath, ...)` with `timeoutMs`.
- **Effort:** about 3-4 plans after the spike (render core, watermark + caption wiring, join, golden/E2E). Highest regression risk (PTS, flush, leaks, encoder parity).
- **Only fixes:** brand steps and caption burn.

## Q4. `batch --check` today and the replacement

**Today:**
- `defaultValidateCtx()` sets `ffmpeg: ffmpegBin()` (`validate.nim:44-46`).
- `validateBrand` adds a problem when any brand step is on and `ctx.ffmpeg == ""`: "captions/watermark/intro/outro need ffmpeg ... (set HONEYCLIP_FFMPEG)" (`:190-194`).
- Validation runs on every batch start, not only `--check` (`cmds/batch.nim:153-188`). `--check` then prints the plan and exits 0 (`:199-213`).
- Only *presence* is checked, never the filters. A foreign ffmpeg without libass passes the check and then fails per file.

**Replacement (both paths):** replace `ValidateCtx.ffmpeg` with `brandMissing: seq[string]`, computed once, and remove the field so stale call sites fail to compile.
- Probe the filters with `avfilter_get_by_name` for exactly what the enabled steps need: watermark → `overlay format scale` (+ `colorchannelmixer` when opacity < 1); join → `scale pad setsar fps format concat` (+ `aresample aformat anullsrc` when any input has audio, or always); captions → `ass`.
- Probe the PNG decoder with `avcodec_find_decoder(AV_CODEC_ID_PNG)`, or a new `avcodec_find_decoder_by_name("png")` binding, when `imagePath` ends in `.png` (or always).
- Probe the encoders with `avcodec_find_encoder_by_name` (bound, `ffmpeg.nim:635`): `libx264`/`aac`, or `libvpx-vp9`/`libopus` when a planned output is `.webm`.
- Message: "brand.watermark: this build lacks the 'overlay' filter (rebuild with nimble makeff)", in the whisper-filter style (`:169-170`).

**Path B extra:**
- Require `bundledFfmpegBin() != ""`, else "brand steps need ffmpeg-hc beside honeyclip (run nimble make)".
- The in-process probes describe the same build tree as the bundled CLI, so they are a good proxy.
- When `HONEYCLIP_FFMPEG` overrides the binary, optionally run `<bin> -hide_banner -filters` once and check names (about 50 ms) [ASSUMED: cost].

**Output:** keep problems in the existing list (exit 2). `--check` can print one positive line such as `[batch] Brand: filters OK (overlay, concat, ass, ...)`.

## Q5. Golden / A-B test strategy and cross-OS feasibility

**Existing assets:**
- `tests/batch_e2e/test_brand.py` already covers watermark (red logo region), mismatched intro/outro (640x360@30 no-audio intro, 320x240@25 mono-44.1k main, stereo-48k outro), order, captions (`caption_diff` over 16 column tiles) and a full combination.
- `harness.py` generates its fixtures with an external ffmpeg (`make_color_clip`, `make_logo`, `make_speech_clip` from `resources/testsrc.mp4`). It probes with ffprobe and pixel-samples with `region_rgb`.
- The repo ships no font; `find_font()` uses system TTFs.

**A/B design (BRAND-06):**
1. Reference: run the same template with brand passes through a *full* external ffmpeg.
   - Path B: run `HONEYCLIP_FFMPEG=<full ffmpeg>` vs bundled. Same code, only the binary differs.
   - Path A: keep a test-only switch until the goldens pass on all OSes (Pitfall 2 in research), for example the hidden env `HONEYCLIP_BRAND_EXTERNAL=1` routing to the old argv. Remove it, or keep it documented as a diagnostic, in the last plan [ASSUMED: planner's choice].
2. Compare:
   - duration via ffprobe: |Δ| ≤ 1/fps for video, ≤ 1024/sr for audio;
   - frame count via `ffprobe -count_frames`: exact for watermark and captions (frame passthrough), ±1 for join;
   - resolution, codec, pix_fmt and audio presence identical;
   - SSIM: `ffmpeg -i new -i ref -lavfi ssim -f null -`, parse `All:`.
3. Start thresholds: SSIM All ≥ 0.98 for watermark/join and ≥ 0.97 for captions [ASSUMED: calibrate in the spike by measuring reference-vs-reference with a different x264 build].
   - Expected differences: x264 build (pinned commit vs gyan), libass 0.17.5 vs the reference's libass, and font provider (the gyan reference resolves "Arial Bold" through fontconfig; ours through DirectWrite or the staged font).
   - Use textured `testsrc.mp4` as the main clip, not solid colours, or SSIM is trivially 1.
4. No-ffmpeg proof (BRAND-05):
   - Windows: follow the `tests/social_e2e/test_e2e_runtime.py` precedent (commit 1f8fe1a7). Copy `honeyclip.exe` and its DLLs (plus `ffmpeg-hc.exe` for B) to a temp folder and run with `PATH=%WINDIR%`; `HONEYCLIP_FFMPEG` unset.
   - POSIX: `PATH=<tripwire dir>` holding an executable `ffmpeg` script that touches a marker. Assert success and no marker. honeyclip resolves its own subprocesses through `exePath`.
   - Test-time fixture generation and SSIM still use a full ffmpeg from the developer's or CI's environment. That is a test tool, not a product dependency.
5. PNG logo (BRAND-07): the current `make_logo` writes a PNG (`harness.py:176-181`), so the existing watermark tests become the PNG proof once the external ffmpeg is gone.

**Cross-OS feasibility:**
- **This box can verify Windows only.** WSL is off-limits (hardened runner distro).
- **CI can do Linux and macOS.**
  - `.github/workflows/smoke.yml` runs on push or PR to `master` with `ubuntu-24.04`, `ubuntu-24.04-arm` and `macos-latest`. Each job does `nimble makeff`, `nimble make`, then installs apt/brew ffmpeg after the build, then `nimble test` and `python3 tests/test.py`. The last step includes the batch E2E through `tests/test_batch.py`.
  - The same workflow has `windows-native` (`windows-latest`, native `makeff`) and a cross `windows` job.
  - `build.yml` is release/dispatch only.
- **Current state:**
  - Local `master` is **95 commits ahead** of `origin/master`.
  - The last smoke run (2026-12-15) **failed** at the Test step on ubuntu-24.04, ubuntu-arm and windows-native; macOS was cancelled.
  - So cross-OS proof needs (a) user consent to push a branch and open a PR, and (b) separating the pre-existing red tests from Phase 30's.
  - Apt's and Homebrew's ffmpeg provide the `ssim` filter and (normally) libass for the reference [ASSUMED for brew/apt build options; check in CI logs].
- **Plain statement:** BRAND-06 can be fully proven only through CI on Linux/macOS. Until a PR runs, Linux/macOS parity is unverified.

## Q6. Commands that still need an external ffmpeg (for BRAND-09)

| Command | After Path A | After Path B (brand-only `ffmpeg-hc`) |
|---------|--------------|----------------------------------------|
| `batch` brand steps (watermark, intro/outro, captions) | no external ffmpeg | no external ffmpeg (uses bundled `ffmpeg-hc`) |
| `caption burn` | no external ffmpeg | bundled `ffmpeg-hc` |
| `enhance` | needs external | needs external |
| `voiceover` | needs external | needs external |
| `broll` (fitting, render, ffprobe) | needs external ffmpeg **and ffprobe** | same |
| `reframe` (render step) | needs external | needs external |
| `clips` (export; scene detection degrades silently) | needs external | needs external |
| `analyze`, `chapters` (scene detection degrades silently; `chapters` embed needs it) | needs external | needs external |
| `export` (multi-aspect clips, previews, score viz) | needs external | needs external |
| `meta` | needs external | needs external |

`HONEYCLIP_FFMPEG` and the PATH lookup stay for those commands. Update `README.md:384-387`, which wrongly says "Lookup order: `HONEYCLIP_FFMPEG`, then `build/ffmpeg`, then `PATH`": the code checks `appDir`, `appDir/build` and `appDir/build/bin` (`exe.nim:28-34`). Also update `README.md:896` (drop flv) and CLAUDE.md.

## State of the Art

| Old Approach | Current Approach | When Changed | Impact |
|--------------|------------------|--------------|--------|
| libass autotools-only | autotools primary + meson secondary | 0.17.2 | meson usable on Windows |
| HarfBuzz autotools | meson only (CMake file still present) | HarfBuzz 8.x [ASSUMED version] | use meson |
| zlib CMake builds `zlibstatic` | `ZLIB_BUILD_SHARED/STATIC` options, `libzs.a` on WIN32 | 1.3.2 | rename step on Windows |
| HarfBuzz minimal build | `raster/vector/gpu/subset` on by default | 2025-2026 releases | disable explicitly |

## Assumptions Log

| # | Claim | Section | Risk if Wrong |
|---|-------|---------|---------------|
| A1 | zlib 1.3.2 is a better pin than 1.4 | Standard Stack | Low; swap the version |
| A2 | GitHub release download URLs follow the standard pattern | Standard Stack | Low; the hash check catches it |
| A3 | Concat push-mode needs ordered feeding | Pattern 3 | Medium (Path A memory or stall) |
| A4 | `escapeFilterPath` output is parsed identically in-process | Anti-Patterns | Medium (Windows caption paths) |
| A5 | macOS libass link needs `-liconv` | Pitfall 2 | Low; caught at link |
| A6 | ffmpeg-hc.exe depends on the MinGW runtime DLLs | Pitfall 8 | Medium (B unusable from build/bin) |
| A7 | HarfBuzz needs no `-lstdc++` in a C link | Q2 | Low; whisper.pc-style patch |
| A8 | SSIM thresholds 0.98 / 0.97 | Q5 | Medium; calibrate in spike |
| A9 | apt/brew ffmpeg on CI include libass and ssim | Q5 | Medium; CI log check |
| A10 | Shipping a GPL-encumbered ffmpeg-hc needs a source offer; the license banner is inaccurate | Q3 | High (legal/reputational); user decision |
| A11 | ffmpeg-hc size is tens of MB | Q3 | Low |
| A12 | A makeff "deps only" stop switch is worth adding | Q2 | Low |

## Open Questions

1. **RESOLVED (D-01: chosen at the 30-01 spike checkpoint):** **A vs B (the locked decision point after the spike).**
   - What we know: B is about 1 plan, keeps the argv, and gives near-certain parity. A is 3-4 plans and the riskiest code (PTS, flush, leaks, parity). A matches the original "libav*, not external ffmpeg" wish.
   - Recommendation: present spike evidence (build success per OS, CLI size, license note) and let the user pick. Research leans toward **B with `--progs-suffix=-hc`**, given the hardening-milestone scope and the BRAND-06 cross-OS proof burden.
2. **RESOLVED (D-01: decided at the 30-01 spike checkpoint):** **License of a shipped `ffmpeg-hc` (Path B), and of honeyclip.exe today.** `patches/ffmpeg.patch` relabels x264/x265 as version3, so `-L` claims LGPLv3 for a binary that contains GPLv2+ code. The user should decide one of: accept and document a GPL notice plus source offer; remove the relabel and pass `--enable-gpl` (honest banner, same obligations); or build the CLI without x264/x265. The last option is impossible here, because brand passes use libx264.
3. **RESOLVED (D-02: ffmpeg-hc, brand only):** **"FFMPEG-F1 falls out for free" and `besideApp("ffmpeg")`.** Both are false as written (Pitfall 7). Recommendation: confirm that the bundled binary is named `ffmpeg-hc` and used only for brand steps and caption burn, so FFMPEG-F1 stays deferred.
4. **RESOLVED (D-03: gate it):** **The `fps` side effect in face analysis (`faces.nim:368`).** Keep current behaviour (recommended for this phase: gate it off), or accept the new prefilter and re-validate Phase 28/29 metrics?
5. **RESOLVED (D-05: push a branch + PR at phase end, after asking):** **Cross-OS CI.** May the executor push a branch and open a PR to run `smoke.yml`? The last run is already red, and 95 commits are unpushed. Without it, BRAND-06 on Linux/macOS stays unverified.
6. **RESOLVED (D-04: bundle Liberation Sans Bold):** **Default caption font on Linux.** Stage `getDefaultFontPath()` when no `--font` is given (DejaVu Sans Bold, which differs visually from Arial Bold), or ship an OFL font in the repo?
7. **RESOLVED (D-01: decided at the spike checkpoint, Path A only):** **Path A only:** keep the test-only external switch after the goldens pass, or delete it?

## Environment Availability

| Dependency | Required By | Available | Version | Fallback |
|------------|------------|-----------|---------|----------|
| MinGW GCC (choosenim) | all native builds | yes | 11.1.0 (posix-seh) | — |
| mingw32-make | autotools/FFmpeg | yes (in mingw64/bin) | — | — |
| CMake | zlib, FreeType | yes | `C:/Program Files/CMake` | — |
| meson / ninja | FriBidi, HarfBuzz (dav1d today) | yes | 1.10.1 / 1.13.0 (`%APPDATA%/Python/Python314/Scripts`) | — |
| pkg-config | FFmpeg configure, libass configure | yes | 0.28 (Chocolatey) | — |
| NASM | libass asm, x264 | yes | `C:/Program Files/NASM` | `--disable-asm` |
| autoreconf/libtoolize | not needed (release tarballs ship configure) | no | — | use tarballs, not git archives |
| External full ffmpeg (test reference, fixtures, SSIM) | E2E/golden tests only | yes | gyan.dev 9.0 full (WinGet), has ass/overlay/ssim/psnr | — |
| Linux/macOS build hosts | BRAND-06 cross-OS | no (locally) | — | GitHub Actions `smoke.yml` (needs a push) |
| WSL Ubuntu | — | present but **forbidden** (CI runner host) | — | — |

**Missing with no local fallback:** Linux/macOS verification (CI only).

## Validation Architecture

### Test Framework
| Property | Value |
|----------|-------|
| Framework | Nim `std/unittest` (unit), Python `unittest` (E2E, needs `pip install av`) |
| Config file | none; flags come from `tests/run_nim_test.sh` / `honeyclip.nimble` `task test` |
| Quick run command | `bash tests/run_nim_test.sh tests/batch/t_brand_filters.nim` (one compile at a time) |
| Full suite command | `nimble test` then `python tests/test.py` (or `python tests/test_batch.py -k brand`) |

### Phase Requirements → Test Map
| Req ID | Behavior | Test Type | Automated Command | File Exists? |
|--------|----------|-----------|-------------------|-------------|
| BRAND-07 | Every brand filter, the PNG decoder and the encoders exist in the linked build; every brand graph parses | unit | `bash tests/run_nim_test.sh tests/batch/t_brand_filters.nim` | Wave 0 |
| BRAND-07 | Validation reports missing filters by field; no `ffmpeg` field | unit | `bash tests/run_nim_test.sh tests/batch/t_validate.nim` | exists (extend) |
| BRAND-08 | `.flv` not a brand container; clear error | unit | `bash tests/run_nim_test.sh tests/batch/t_brandsteps.nim` and `t_validate.nim` (update `:52`, `:187`) | exists (edit) |
| BRAND-05 | Branded batch succeeds with no ffmpeg reachable (stripped PATH / tripwire) | E2E | `python tests/test_batch.py -k noffmpeg` | Wave 0 |
| BRAND-06 | Duration, frame count, SSIM vs the external-ffmpeg reference | E2E | `python tests/test_batch.py -k golden` | Wave 0 |
| BRAND-07 | PNG logo watermark visible (red region) without external ffmpeg | E2E | `python tests/test_batch.py -k watermark` | exists (runs in no-ffmpeg mode) |
| BRAND-05 | `caption burn` with no ffmpeg (Path A in-process / B bundled) | E2E | `python tests/test_batch.py -k caption` (whisper model needed) | exists (extend) |
| Regression | Face analysis unchanged if `fps` gated | unit/E2E | existing `tests/ml/t_*.nim` via `run_nim_test.sh` | exists |
| BRAND-06 (Linux/macOS) | Same E2E on CI | CI | `smoke.yml` on a PR branch | needs push consent |
| BRAND-09 | Docs list matches the inventory | manual review | — | — |

### Sampling Rate
- **Per task commit:** the touched `tests/batch/t_*.nim` through `run_nim_test.sh` (never two compiles at once).
- **Per wave merge:** `nimble test` plus `python tests/test_batch.py -k brand`.
- **Phase gate:** full `nimble test`, `python tests/test.py`, and the smoke CI matrix green on the Phase 30 tests (if push is approved) before `/gsd:verify-work`.

### Wave 0 Gaps
- [ ] `tests/batch/t_brand_filters.nim`: filter, decoder and encoder probes plus `avfilter_graph_parse2` of every graph (red until the rebuild).
- [ ] `tests/batch_e2e/test_brand_noffmpeg.py` (or added to `test_brand.py`): Windows temp-folder copy with `PATH=%WINDIR%`; POSIX tripwire.
- [ ] Golden A/B helper in `harness.py`: `ssim(a, b)`, `frame_count(p)` (ffprobe `-count_frames`).
- [ ] Threshold calibration note (spike output).

## Recommended Plan Breakdown

| Wave | Plan | Content | Requirements |
|------|------|---------|--------------|
| 1 | **30-01 Build spike** | `mesonBuild` per-package args (move dav1d's into its Package); five new Packages with pins; configure delta incl. `--progs-suffix=-hc` CLI (a cheap probe for B); `nim.cfg` link line per OS; Windows zlib rename; `t_brand_filters.nim` red → green; record build time, `ffmpeg-hc` size and DLL deps, `pkg-config --static --libs libass zlib` per OS; calibrate SSIM reference-vs-reference. **Ends at checkpoint:decision A vs B** (+ Open Questions 2-6) | BRAND-07 (partial) |
| 1 (parallel) | 30-02 Cheap independents | `.flv` removal + tests + README:896; `fps` gate per decision; default-font staging for libass without a provider; harness SSIM/frame-count helpers; no-ffmpeg E2E scaffold (skipped until the path exists) | BRAND-08 |
| 2 (B) | 30-03B Bundled CLI wiring | `bundledFfmpegBin()`; `nimble make` copies `ffmpeg-hc`; brandsteps/captions/runner use it; validate probes + `--check` line; E2E no-ffmpeg + goldens on Windows | BRAND-05/06/07 |
| 2 (A) | 30-03A render core | `src/brand/render.nim` + bindings + hidden `brand-pass` subcommand; caption pass first (single input) | BRAND-05 |
| 3 (A) | 30-04A watermark + join | multi-input, logo repeat, ordered concat feeding, audio copy/encode, metadata/chapters parity | BRAND-05/06 |
| 3/4 | 30-0xA validate + goldens | probes, `--check`, E2E goldens, removal of the external switch | BRAND-06/07 |
| last | Docs + cross-OS | README/CLAUDE/TROUBLESHOOTING per Q6; smoke CI on a PR (if approved); record per-OS results | BRAND-09, BRAND-06 |

Serialize merges on `validate.nim` and `runner.nim` (Phases 28/29 touched them).

## Security Domain

| ASVS Category | Applies | Standard Control |
|---------------|---------|-----------------|
| V2/V3/V4 | no | — |
| V5 Input Validation | yes | Template validation (`validate.nim`); file-existence checks; container whitelist; filter-path escaping (`escapeFilterPath`) |
| V6 Cryptography | no (sha256 pins only, existing `checkHash`) | — |
| V14 Config / supply chain | yes | sha256-pinned tarballs (`checkHash`, `:629-634`); FreeType `.sig` verified once; no meson wrap downloads (keep deps explicit; pass `--wrap-mode=nodownload` [ASSUMED: useful hardening]) |

| Pattern | STRIDE | Mitigation |
|---------|--------|------------|
| Planted `ffmpeg.exe` in CWD | Elevation | `findExeOnPath` skips the CWD and relative entries (`exe.nim:8-26`); B's resolver uses `appDir` only |
| Malicious ASS/font input to libass | Tampering/DoS | Pin libass 0.17.5 (two CVE fixes); per-file subprocess isolation (A) or the CLI subprocess (B); timeouts (`timeoutMs`) |
| Tampered upstream tarball | Tampering | sha256 pin; GitHub API digests; GPG sig for FreeType |

## Sources

### Primary (HIGH confidence)
- Repo: `honeyclip.nimble` (`:316-322, 337-422, 509-561, 629-634, 663-743, 748-863, 1008-1062, 1064-1208, 1657-1732`), `nim.cfg`, `src/batch/{brandsteps,validate,runner,exec,discover}.nim`, `src/brand/{watermark,concat}.nim`, `src/render/captions.nim`, `src/cmds/{caption,batch}.nim`, `src/util/{exe,videocodec}.nim`, `src/exportkinds.nim`, `src/av.nim`, `src/ffmpeg.nim`, `src/analyze/faces.nim:368`, `src/log.nim:176`, `patches/ffmpeg.patch`, `tests/batch/*`, `tests/batch_e2e/*`, `.github/workflows/{smoke,build}.yml`.
- Local FFmpeg 8.0.1 build output: `ffmpeg_sources/ffmpeg/{config.h, config_components.h, libavfilter/filter_list.c, configure, libavfilter/framesync.c, libavfilter/formats.c, libavfilter/vf_subtitles.c}`, `build/include/libavfilter/{avfilter.h,buffersink.h}`.
- libass 0.17.5: `configure.ac`, `meson.build`, `meson_options.txt`, `libass/ass_fontselect.c`, tree listing (GitHub API); releases page.
- HarfBuzz 15.2.0 `meson_options.txt`, `meson.build`; FriBidi 1.0.18 `meson_options.txt`, `meson.build`; zlib 1.3.2 `CMakeLists.txt`, `zlib.pc.cmakein` (GitHub API).
- GitHub release API asset digests for libass, HarfBuzz, FriBidi, zlib; savannah FreeType index (2026-Oct-12) and the tarball's `CMakeLists.txt`/`LICENSE.TXT`.

### Secondary (MEDIUM)
- libass releases notes (build-system status per version): https://github.com/libass/libass/releases

### Tertiary (LOW)
- GPL distribution obligations and SSIM thresholds (training knowledge, flagged in the Assumptions Log).

## Metadata

**Confidence breakdown:**
- Standard stack: HIGH for versions, hashes and options; MEDIUM for MinGW build success.
- Architecture: HIGH (grounded in code and FFmpeg headers).
- Pitfalls: HIGH for the code-grounded ones (meson args, zlib name, nim.cfg, fps, besideApp); MEDIUM for platform runtime details.
- Cross-OS verification: HIGH that it is CI-only; blocked on a push decision.

**Research date:** 2026-12-16
**Valid until:** 2027-01-15 (upstream releases move fast; re-check HarfBuzz/zlib before pinning)
