# Package
version = "0.1.0"
author = "hiveforge-sh"
description = "honeyclip: Extract the sweetest moments from your video"
license = "Unlicense"
srcDir = "src"
bin = @["main=honeyclip"]

# Dependencies
requires "nim >= 2.2.2"
requires "checksums"
requires "tinyre#77469f5"
requires "nimpy >= 0.2.0"
requires "toml_serialization"
requires "malebolgia"

# Tasks
import std/os
import std/[strutils, strformat, tables, sequtils]
import src/cli

var disableVpx = getEnv("DISABLE_VPX").len > 0
var disableSvtAv1 = getEnv("DISABLE_SVTAV1").len > 0
var disableHevc = getEnv("DISABLE_HEVC").len > 0
var enable12bit = getEnv("ENABLE_12BIT").len > 0
var enableWhisper = getEnv("DISABLE_WHISPER").len == 0
var enableCuda = getEnv("ENABLE_CUDA").len > 0 and not defined(macosx)

var flags = ""
flags &= "-d:ssl "
when defined(windows):
  # Without sslVersion, Nim 2.2 on Windows x64 loads only the OpenSSL 1.1 names
  # (libssl-1_1-x64.dll). Pin OpenSSL 3 so the binary loads the
  # libssl-3-x64.dll / libcrypto-3-x64.dll pair that copyOpenSslDlls() bundles.
  flags &= "-d:sslVersion=3-x64 "
if not disableVpx:
  flags &= "-d:enable_vpx "
if not disableSvtAv1:
  flags &= "-d:enable_svtav1 "
if not disableHevc:
  flags &= "-d:enable_hevc "
if enableWhisper:
  flags &= "-d:enable_whisper "
if enableCuda:
  flags &= "-d:enable_cuda "
if fileExists("build/lib/libfacedetection.a"):
  flags &= "-d:enable_ml "
# ONNX Runtime is loaded at run time; only its header is needed to compile.
if fileExists("build/include/onnxruntime/onnxruntime_c_api.h"):
  flags &= "-d:enable_ort "

proc findWindowsGcc(): string =
  ## Find the MinGW GCC executable on Windows
  ## Checks choosenim's bundled MinGW first, then falls back to PATH
  when defined(windows):
    let choosenimGcc = getHomeDir() / ".choosenim/toolchains/mingw64/bin/gcc.exe"
    if fileExists(choosenimGcc):
      return choosenimGcc
    # Fall back to gcc in PATH (user must ensure correct one is first)
    return "gcc"
  else:
    return "gcc"

proc copyOpenSslDlls() =
  ## -d:ssl makes the binary load OpenSSL before main runs: without the DLLs
  ## honeyclip.exe exits with "could not load: libcrypto..." on every command.
  ## Put OpenSSL 3's two DLLs next to honeyclip.exe so it always starts.
  ## Search order: HONEYCLIP_OPENSSL_DIR, Git for Windows' mingw64/bin, then PATH.
  when defined(windows):
    const names = ["libssl-3-x64.dll", "libcrypto-3-x64.dll"]
    var dirs: seq[string] = @[]
    let override = getEnv("HONEYCLIP_OPENSSL_DIR")
    if override.len > 0:
      dirs.add override
    let (gitExe, gitCode) = gorgeEx("where git")
    if gitCode == 0:
      for line in gitExe.splitLines:
        let g = line.strip
        if g.len > 0:
          # <Git>\cmd\git.exe or <Git>\mingw64\bin\git.exe -> <Git>\mingw64\bin
          let root = g.parentDir.parentDir
          dirs.add root / "mingw64" / "bin"
          dirs.add root.parentDir / "mingw64" / "bin"
    for p in getEnv("PATH").split(PathSep):
      if p.len > 0:
        dirs.add p
    for d in dirs:
      if fileExists(d / names[0]) and fileExists(d / names[1]):
        for n in names:
          # Skip an identical copy: a running honeyclip or test binary may hold
          # the DLL open, and overwriting it would then fail the whole task.
          if fileExists(n) and readFile(n) == readFile(d / n):
            continue
          cpFile(d / n, n)
        echo &"Copied OpenSSL 3 DLLs from {d} next to honeyclip.exe"
        return
    echo "WARNING: OpenSSL 3 DLLs (libssl-3-x64.dll, libcrypto-3-x64.dll) not found."
    echo "  honeyclip.exe needs them beside it or on PATH to start."
    echo "  Set HONEYCLIP_OPENSSL_DIR to a folder containing them and rerun nimble make."

proc copyOrtDlls() =
  ## ONNX Runtime is loaded at run time (never linked). Put its libraries next
  ## to the honeyclip binary so the app-dir search finds them. The Windows CUDA
  ## DLLs are ~350 MB, so an unchanged copy is detected from a stamp file
  ## (name, size, mtime of the source) instead of reading the files.
  ## Search order: HONEYCLIP_ORT_DIR, then build/lib/ort. No CUDA or cuDNN is
  ## copied or downloaded.
  var dirs: seq[string] = @[]
  let override = getEnv("HONEYCLIP_ORT_DIR")
  if override.len > 0:
    dirs.add override
  dirs.add "build/lib/ort"
  when defined(windows):
    const required = ["onnxruntime.dll", "onnxruntime_providers_shared.dll"]
    const names = ["onnxruntime.dll", "onnxruntime_providers_shared.dll",
                   "onnxruntime_providers_cuda.dll"]
    let stampFile = "build/ort-dlls.stamp"
    for d in dirs:
      if not (fileExists(d / required[0]) and fileExists(d / required[1])):
        continue
      var stamp = ""
      var allThere = true
      for n in names:
        if fileExists(d / n):
          # size + mtime of the source via stat (std/times does not run in NimScript)
          let (st, _) = gorgeEx(&"stat -c '%s %Y' {d / n}")
          stamp &= &"{n} {st.strip}\n"
          if not fileExists(n):
            allThere = false
      let old = if fileExists(stampFile): readFile(stampFile) else: ""
      if allThere and old == stamp:
        echo &"ONNX Runtime DLLs are up to date next to honeyclip.exe ({d})"
        return
      for n in names:
        if fileExists(d / n):
          cpFile(d / n, n)
      mkDir("build")
      writeFile(stampFile, stamp)
      echo &"Copied ONNX Runtime DLLs from {d} next to honeyclip.exe"
      return
    echo "WARNING: ONNX Runtime DLLs not found (run nimble fetchort); honeyclip will run with the libfacedetection fallback"
  else:
    for d in dirs:
      let (found, code) = gorgeEx(&"ls {d}/libonnxruntime* 2>/dev/null")
      if code == 0 and found.strip.len > 0:
        exec &"cp -P {d}/libonnxruntime* ."
        echo &"Copied ONNX Runtime libraries from {d} next to honeyclip"
        return
    echo "WARNING: ONNX Runtime libraries not found (run nimble fetchort); honeyclip will run with the libfacedetection fallback"

proc copyCaBundle() =
  ## On Windows, Nim's TLS looks for cacert.pem beside the exe, then in each
  ## PATH folder (std/ssl_certs). Nothing provides one on a clean machine, so
  ## every HTTPS call would fail with "No SSL/TLS CA certificates found".
  ## Copy a CA bundle next to honeyclip.exe as cacert.pem.
  ## Search order: HONEYCLIP_CA_BUNDLE (a file), HONEYCLIP_OPENSSL_DIR
  ## (cacert.pem / ca-bundle.crt in it or in ../etc/ssl/certs), then Git for
  ## Windows' <Git>\mingw64\etc\ssl\certs\ca-bundle.crt.
  when defined(windows):
    var candidates: seq[string] = @[]
    let explicit = getEnv("HONEYCLIP_CA_BUNDLE")
    if explicit.len > 0:
      candidates.add explicit
    let override = getEnv("HONEYCLIP_OPENSSL_DIR")
    if override.len > 0:
      candidates.add override / "cacert.pem"
      candidates.add override / "ca-bundle.crt"
      candidates.add override.parentDir / "etc" / "ssl" / "certs" / "ca-bundle.crt"
    let (gitExe, gitCode) = gorgeEx("where git")
    if gitCode == 0:
      for line in gitExe.splitLines:
        let g = line.strip
        if g.len > 0:
          # <Git>\cmd\git.exe or <Git>\mingw64\bin\git.exe
          let root = g.parentDir.parentDir
          candidates.add root / "mingw64" / "etc" / "ssl" / "certs" / "ca-bundle.crt"
          candidates.add root.parentDir / "mingw64" / "etc" / "ssl" / "certs" / "ca-bundle.crt"
    candidates.add "C:/Program Files/Git/mingw64/etc/ssl/certs/ca-bundle.crt"
    for c in candidates:
      if fileExists(c):
        if not (fileExists("cacert.pem") and readFile("cacert.pem") == readFile(c)):
          cpFile(c, "cacert.pem")
        echo &"Copied CA bundle {c} next to honeyclip.exe as cacert.pem"
        return
    if explicit.len > 0:
      echo &"WARNING: HONEYCLIP_CA_BUNDLE points at a missing file: {explicit}"
    echo "WARNING: no CA bundle found; honeyclip post cannot verify HTTPS servers."
    echo "  Put a PEM CA bundle next to honeyclip.exe as cacert.pem, or set"
    echo "  HONEYCLIP_CA_BUNDLE to one and rerun nimble make."

task test, "Run unit tests":
  when defined(windows):
    let gcc = findWindowsGcc()
    exec &"nim c {flags} --gcc.exe:\"{gcc}\" --gcc.linkerexe:\"{gcc}\" -r tests/unit"
    exec &"nim c {flags} --gcc.exe:\"{gcc}\" --gcc.linkerexe:\"{gcc}\" --path:src -r tests/unit_broll"
    exec &"nim c {flags} --gcc.exe:\"{gcc}\" --gcc.linkerexe:\"{gcc}\" --path:src -r tests/unit_audio"
    exec &"nim c {flags} --gcc.exe:\"{gcc}\" --gcc.linkerexe:\"{gcc}\" --path:src -r tests/unit_voice"
    if dirExists("tests/social"):
      for f in listFiles("tests/social"):
        if f.extractFilename.startsWith("t_") and f.endsWith(".nim"):
          exec &"nim c {flags} --gcc.exe:\"{gcc}\" --gcc.linkerexe:\"{gcc}\" --path:src -r {f}"
    if dirExists("tests/batch"):
      for f in listFiles("tests/batch"):
        if f.extractFilename.startsWith("t_") and f.endsWith(".nim"):
          exec &"nim c {flags} --gcc.exe:\"{gcc}\" --gcc.linkerexe:\"{gcc}\" --path:src -r {f}"
    if dirExists("tests/ml"):
      for f in listFiles("tests/ml"):
        if f.extractFilename.startsWith("t_") and f.endsWith(".nim"):
          exec &"nim c {flags} --gcc.exe:\"{gcc}\" --gcc.linkerexe:\"{gcc}\" --path:src -r {f}"
  else:
    exec &"nim c {flags} -r tests/unit"
    exec &"nim c {flags} --path:src -r tests/unit_broll"
    exec &"nim c {flags} --path:src -r tests/unit_audio"
    exec &"nim c {flags} --path:src -r tests/unit_voice"
    if dirExists("tests/social"):
      for f in listFiles("tests/social"):
        if f.extractFilename.startsWith("t_") and f.endsWith(".nim"):
          exec &"nim c {flags} --path:src -r {f}"
    if dirExists("tests/batch"):
      for f in listFiles("tests/batch"):
        if f.extractFilename.startsWith("t_") and f.endsWith(".nim"):
          exec &"nim c {flags} --path:src -r {f}"
    if dirExists("tests/ml"):
      for f in listFiles("tests/ml"):
        if f.extractFilename.startsWith("t_") and f.endsWith(".nim"):
          exec &"nim c {flags} --path:src -r {f}"

task bench, "Run performance benchmarks":
  echo "Running performance benchmarks..."
  when defined(windows):
    let gcc = findWindowsGcc()
    exec &"nim c {flags} --gcc.exe:\"{gcc}\" --gcc.linkerexe:\"{gcc}\" -r tests/benchmark"
  else:
    exec &"nim c {flags} -r tests/benchmark"

task validateperf, "Run end-to-end performance validation":
  echo "Running performance validation suite..."
  when defined(windows):
    let gcc = findWindowsGcc()
    exec &"nim c {flags} --gcc.exe:\"{gcc}\" --gcc.linkerexe:\"{gcc}\" -r tests/performance_validation"
  else:
    exec &"nim c {flags} -r tests/performance_validation"

task coverage, "Run tests with coverage (Linux only)":
  # Coverage via gcov/lcov is Linux-only
  when defined(linux):
    # Build with coverage flags
    exec &"nim c {flags} --passC:--coverage --passL:--coverage -r tests/unit"
    # Generate LCOV report
    exec "lcov --capture --directory . --output-file lcov.info --ignore-errors source"
    # Remove system includes
    exec "lcov --remove lcov.info '/usr/*' '*/nimcache/*' --output-file lcov.info"
    # Generate HTML report (optional, for local viewing)
    exec "genhtml lcov.info --output-directory coverage_html || true"
    # Show summary
    exec "lcov --list lcov.info"
  else:
    echo "Coverage task requires Linux (lcov). Use CI for coverage reports."
    echo "On macOS/Windows: Run 'nimble test' for tests without coverage."

proc getFileHash(filename: string): string  # defined below (makeff helpers)

const CaptionFontSha256 = "788abee4c806d660e8aee46689dd8540cd4bb98da03dcc9d171ce3efd99a9173"
  ## Must equal BundledFontSha256 in src/render/bundledfont.nim (t_bundledfont checks).

proc copyCaptionFont() =
  ## D-04: copy the pinned Liberation Sans Bold (SIL OFL 1.1) and its license
  ## beside the honeyclip binary. A hash mismatch fails the build.
  let font = "assets/fonts/LiberationSans-Bold.ttf"
  let license = "assets/fonts/LICENSE-LiberationFonts-OFL.txt"
  let got = getFileHash(font)
  if got != CaptionFontSha256:
    echo &"ERROR: {font} does not match its pinned sha256"
    echo &"  expected: {CaptionFontSha256}"
    echo &"  got:      {got}"
    quit(1)
  cpFile(font, "LiberationSans-Bold.ttf")
  cpFile(license, "LICENSE-LiberationFonts-OFL.txt")
  echo "Copied LiberationSans-Bold.ttf and its OFL license next to honeyclip"

const MingwRuntimeDlls = ["libgcc_s_seh-1.dll", "libgomp-1.dll", "libstdc++-6.dll",
                          "libwinpthread-1.dll", "libdl.dll"]
  ## MinGW runtime DLLs ffmpeg-hc.exe needs on a native Windows build
  ## (libdl.dll is pulled in by libgomp-1.dll). Without them it exits 127.

proc copyIfChanged(src, dst: string) =
  ## Skip an identical copy: a running process may hold dst open.
  if fileExists(dst) and readFile(dst) == readFile(src):
    return
  cpFile(src, dst)

proc copyBrandFfmpeg(windowsTarget: bool) =
  ## D-02: brand steps and `caption burn` run through the curated ffmpeg-hc
  ## built by makeff/makeffwin (--progs-suffix=-hc). Put it beside the
  ## honeyclip binary, where bundledFfmpegBin() looks first. A build made
  ## before Phase 30 has no ffmpeg-hc: warn, never fail, so `nimble make`
  ## still works (brand steps then report the missing binary at run time).
  let name = if windowsTarget: "ffmpeg-hc.exe" else: "ffmpeg-hc"
  let src = "build/bin" / name
  if not fileExists(src):
    echo &"WARNING: {src} not found; brand steps and caption burn need it."
    echo "  Rebuild FFmpeg (nimble makeff, or makeffwin for the cross build) and rerun this task."
    return
  copyIfChanged(src, name)
  when not defined(windows):
    # cpFile does not keep the executable bit; without it every brand pass
    # fails with "Permission denied" (smoke run 49925972746).
    if not windowsTarget:
      exec &"chmod 755 {name}"
  when defined(linux):
    if not windowsTarget:
      exec &"strip -s {name}"
  # macOS: not stripped. FFmpeg's install already strips the program, and
  # `strip -ur` on an already-stripped Mach-O executable gains nothing.
  when defined(windows):
    # Native MinGW build: ffmpeg-hc.exe links the GCC runtime dynamically.
    # Copy those DLLs from the same toolchain that built it.
    let gccDir = findWindowsGcc().parentDir
    var missing: seq[string] = @[]
    for n in MingwRuntimeDlls:
      if fileExists(gccDir / n):
        copyIfChanged(gccDir / n, n)
      elif not fileExists(n):
        missing.add n
    if missing.len > 0:
      let names = missing.join(", ")
      echo &"WARNING: MinGW runtime DLLs not found in {gccDir}: {names}"
      echo "  ffmpeg-hc.exe will not start without them beside it."
  echo &"Copied {name} next to honeyclip"

task make, "Export the project":
  # LTO disabled on Windows due to GCC 11.1.0 internal compiler error (ICE in choose_baseaddr)
  when defined(windows):
    let gcc = findWindowsGcc()
    # Use explicit gcc path to avoid shim in ~/.nimble/bin that lacks cc1.exe
    exec &"nim c -d:danger --panics:on {flags} --gcc.exe:\"{gcc}\" --gcc.linkerexe:\"{gcc}\" --out:honeyclip src/main.nim"
    copyOpenSslDlls()
    copyCaBundle()
    copyOrtDlls()
  else:
    exec &"nim c -d:danger --panics:on {flags} --passC:-flto --passL:-flto --out:honeyclip src/main.nim"
  when defined(macosx):
    exec "strip -ur honeyclip"
    exec "stat -f \"%z bytes\" ./honeyclip"
    echo ""
  when defined(linux):
    exec "strip -s honeyclip"
  when not defined(windows):
    copyOrtDlls()
  copyCaptionFont()
  copyBrandFfmpeg(windowsTarget = defined(windows))

task cleanff, "Remove":
  rmDir("ffmpeg_sources")
  rmDir("build")

var disableDecoders: seq[string] = @[]
var disableEncoders: seq[string] = @[]
var disableDemuxers: seq[string] = @[]
var disableMuxers: seq[string] = @[]

# Marked as 'Experimental'
disableEncoders &= "avui,dca,mlp,opus,s302m,sonic,sonic_ls,truehd,vorbis".split(",")

# Can only decode (ambiguous encoder), Video [A-C]
disableDecoders &= "4xm,aasc,agm,aic,anm,ansi,apv,arbc,argo,aura,aura2,avrn,avs,bethsoftvid,bfi,binkvideo,bmv_video,brender_pix,c93,cavs,cdgraphics,cdtoons,cdxl,clearvideo,cllc,cmv,cpia,cri,cscd,cyuv".split(",")
# [D-I]
disableDecoders &= "dds,dfa,dsicinvideo,dxa,dxtory,escape124,escape130,fic,flic,fmvc,fraps,frwu,g2m,gdv,gem,hnm4video,hq_hqa,hqx,hymt,idcin,idf,iff_ilbm,imm4,imm5,indeo2,indeo3,indeo4,indeo5,interplayvideo,ipu".split(",")
# [J-M]
disableDecoders &= "jv,kgv1,kmvc,lagarith,lead,loco,lscr,m101,mad,mdec,media100,mimic,mjpegb,mmvideo,mobiclip,motionpixels,msa1,mscc,msmpeg4v1,msp2,mss1,mss2,mszh,mts2,mv30,mvc1,mvc2,mvdv,mvha,mwsc,mxpeg".split(",")
# [N-S]
disableDecoders &= "notchlc,nuv,paf_video,pdv,pgx,photocd,pictor,pixlet,prosumer,psd,ptx,qdraw,qpeg,rasc,rl2,rscc,rtv1,rv30,rv40,rv60,sanm,scpr,screenpresso,sga,sgirle,sheervideo,simbiosis_imx,smackvideo,smvjpeg,sp5x,srgc,svq3".split(",")
# [T-VP]
disableDecoders &= "targa_y216,tdsc,tgq,tgv,thp,tiertexseqvideo,tmv,tqi,truemotion1,truemotion2,truemotion2rt,tscc,tscc2,txd,ulti,v210x,vb,vble,vc1,vc1image,vcr1,vixl,vmdvideo,vmix,vmnc,vp3,vp4,vp5,vp6,vp6a,vp6f,vp7".split(",")
# [VQ-Z]
disableDecoders &= "vqc,vvc,wcmv,wmv3,wmv3image,wnv1,ws_vqa,xan_wc3,xan_wc4,xbin,xpm,ylc,yop,zerocodec".split(",")

# Can only decode, Audio [0-A]
disableDecoders &= "8svx_exp,8svx_fib,aac_latm,acelp.kelvin,adpcm_4xm,adpcm_afc,adpcm_agm,adpcm_aica,adpcm_ct,adpcm_dtk,adpcm_ea,adpcm_ea_maxis_xa,adpcm_ea_r1,adpcm_ea_r2,adpcm_ea_r3,adpcm_ea_xas,adpcm_ima_acorn,adpcm_ima_apc".split(",")
# [B-F]
disableDecoders &= "binkaudio_dct,binkaudio_rdft,bmv_audio,bonk,cbd2_dpcm,cook,derf_dpcm,dolby_e,dsd_lsbf,dsd_lsbf_planar,dsd_msbf,dsd_msbf_planar,dsicinaudio,dss_sp,dst,dvaudio,evrc,fastaudio,ftr".split(",")
disableDemuxers.add "bethsoftvid"
# [G-Q]
disableDecoders &= "g728,g729,gremlin_dpcm,gsm,gsm_ms,hca,hcom,iac,imc,interplay_dpcm,interplayacm,mace3,mace6,metasound,misc4,mp1,mp3adu,msnsiren,musepack7,musepack8,osq,paf_audio,qcelp,qdm2,qdmc,qoa".split(",")
# [R-Z]
disableDecoders &= "ra_288,ralf,rka,sdx2_dpcm,shorten,sipr,siren,smackaud,sol_dpcm,tak,truespeech,twinvq,vmdaudio,wady_dpcm,wavarc,wavesynth,westwood_snd1,wmalossless,wmapro,wmavoice,xan_dpcm,xma1,xma2".split(",")

# Can only encode
disableEncoders &= "a64_multi,a64_multi5,ttml".split(",")

# Technically obsolete
disableDecoders &= @["flv", "snow"]
disableEncoders &= @["flv", "snow"]
disableMuxers &= @["flv", "f4v", "rso", "segafilm"]
disableDemuxers &= @["flv", "live_flv", "kux", "a64", "alp", "apm", "mm", "pp_bnk", "rso", "vmd", "sdns"]
disableDemuxers &= @["segafilm"]

# Image formats
disableDecoders &= @["tiff"]
disableEncoders &= @["tiff"]
disableMuxers &= @["ico"]
disableDemuxers &= @["ico", "image_tiff_pipe", "image_svg_pipe"]

let encodersDisabled = disableEncoders.join(",")
let decodersDisabled = disableDecoders.join(",")
let demuxersDisabled = disableDemuxers.join(",")
let muxersDisabled = disableMuxers.join(",")

type Package = object
  name: string
  sourceUrl: string
  sha256: string
  buildArguments: seq[string]
  buildSystem: string = "autoconf"
  ffFlag: string = ""
  mirrorUrl: string = ""

let nvheaders = Package(
  name: "nv-codec-headers",
  sourceUrl: "https://github.com/FFmpeg/nv-codec-headers/archive/refs/tags/n13.0.19.0.tar.gz",
  sha256: "86d15d1a7c0ac73a0eafdfc57bebfeba7da8264595bf531cf4d8db1c22940116",
)
let lame = Package(
  name: "lame",
  sourceUrl: "http://deb.debian.org/debian/pool/main/l/lame/lame_3.100.orig.tar.gz",
  sha256: "ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e",
  buildArguments: @["--disable-frontend", "--disable-decoder", "--disable-gtktest", "--disable-dependency-tracking"],
  ffFlag: "--enable-libmp3lame",
)
let opus = Package(
  name: "opus",
  sourceUrl: "https://ftp.osuosl.org/pub/xiph/releases/opus/opus-1.6.tar.gz",
  sha256: "b7637334527201fdfd6dd6a02e67aceffb0e5e60155bbd89175647a80301c92c",
  buildArguments: @["--disable-doc", "--disable-extra-programs"],
  ffFlag: "--enable-libopus",
)
let vpx = Package(
  name: "libvpx",
  sourceUrl: "https://github.com/webmproject/libvpx/archive/refs/tags/v1.15.2.tar.gz",
  sha256: "26fcd3db88045dee380e581862a6ef106f49b74b6396ee95c2993a260b4636aa",
  buildArguments: "--disable-dependency-tracking --disable-examples --disable-unit-tests --enable-pic --enable-runtime-cpu-detect --enable-vp9-highbitdepth".split(" "),
  ffFlag: "--enable-libvpx",
)
let dav1d = Package(
  name: "dav1d",
  sourceUrl: "https://code.videolan.org/videolan/dav1d/-/archive/1.5.2/dav1d-1.5.2.tar.bz2",
  sha256: "c748a3214cf02a6d23bc179a0e8caea9d6ece1e46314ef21f5508ca6b5de6262",
  buildSystem: "meson",
  buildArguments: @["-Denable_docs=false", "-Denable_tools=false",
                    "-Denable_examples=false", "-Denable_tests=false"],
  ffFlag: "--enable-libdav1d",
)
# Brand steps (Phase 30): zlib for the PNG decoder, and libass (over FreeType,
# HarfBuzz and FriBidi, no fontconfig) for the `ass` filter. Built in this
# order, before the codec packages.
let zlib = Package(
  name: "zlib",
  sourceUrl: "https://github.com/madler/zlib/releases/download/v1.3.2/zlib-1.3.2.tar.xz",
  sha256: "d7a0654783a4da529d1bb793b7ad9c3318020af77667bcae35f95d0e42a792f3",
  buildSystem: "cmake",
  buildArguments: @["-DZLIB_BUILD_SHARED=OFF", "-DZLIB_BUILD_TESTING=OFF"],
  ffFlag: "--enable-zlib",
)
let freetype = Package(
  name: "freetype",
  sourceUrl: "https://download.savannah.gnu.org/releases/freetype/freetype-2.15.0.tar.xz",
  sha256: "93cd47eb719c325107f2d3cf087d06299e944c3b48a40b55537302304dea1dd5",
  buildSystem: "cmake",
  buildArguments: @["-DFT_DISABLE_ZLIB=ON", "-DFT_DISABLE_BZIP2=ON", "-DFT_DISABLE_PNG=ON",
                    "-DFT_DISABLE_HARFBUZZ=ON", "-DFT_DISABLE_BROTLI=ON",
                    "-DFT_DISABLE_HVF=ON"],
)
let fribidi = Package(
  name: "fribidi",
  sourceUrl: "https://github.com/fribidi/fribidi/releases/download/v1.0.18/fribidi-1.0.18.tar.xz",
  sha256: "1de5e8073d035388b71d0b2d452b1da1f8caeea8a7702997b401fe1b6250727f",
  buildSystem: "meson",
  buildArguments: @["-Ddocs=false", "-Dbin=false", "-Dtests=false"],
)
let harfbuzz = Package(
  name: "harfbuzz",
  sourceUrl: "https://github.com/harfbuzz/harfbuzz/releases/download/15.2.0/harfbuzz-15.2.0.tar.xz",
  sha256: "e2ec49090744383cdbe7df808c1cedaafba06a97be8dc4211fe546ba585f12cb",
  buildSystem: "meson",
  buildArguments: @["-Dfreetype=disabled", "-Dglib=disabled", "-Dgobject=disabled",
                    "-Dcairo=disabled", "-Dchafa=disabled", "-Dicu=disabled",
                    "-Dpng=disabled", "-Dzlib=disabled", "-Draster=disabled",
                    "-Dvector=disabled", "-Dgpu=disabled", "-Dsubset=disabled",
                    "-Dtests=disabled", "-Dintrospection=disabled", "-Ddocs=disabled",
                    "-Dutilities=disabled", "-Dbenchmark=disabled"],
)
let libass = Package(
  name: "libass",
  sourceUrl: "https://github.com/libass/libass/releases/download/0.17.5/libass-0.17.5.tar.xz",
  sha256: "2dca25c0e0c837ddf00b52011b3f82cac1e4ddd3ad018227806b0c2288864acc",
  ffFlag: "--enable-libass",  # buildArguments come from assArgs()
)

proc assArgs(crossWindows: bool): seq[string] =
  ## libass configure flags for the TARGET OS. No fontconfig anywhere; Windows
  ## uses DirectWrite, macOS Core Text, Linux has no system font provider
  ## (fonts come in through the ass filter's fontsdir).
  if crossWindows or defined(windows):
    @["--disable-fontconfig", "--disable-libunibreak", "--enable-directwrite"]
  elif defined(macosx):
    @["--disable-fontconfig", "--disable-libunibreak"]
  else:
    @["--disable-fontconfig", "--disable-require-system-font-provider",
      "--disable-libunibreak"]
let svtav1 = Package(
  name: "libsvtav1",
  sourceUrl: "https://gitlab.com/AOMediaCodec/SVT-AV1/-/archive/v3.1.0/SVT-AV1-v3.1.0.tar.bz2",
  sha256: "8231b63ea6c50bae46a019908786ebfa2696e5743487270538f3c25fddfa215a",
  buildSystem: "cmake",
  # F-08: SVT-AV1 enables LTO by default for GCC >= 9. On Ubuntu 24.04 / GCC 13.3
  # the installed libSvtAv1Enc.a then has an archive index without the svt_*
  # symbols, so libavcodec's libsvtav1.o cannot link. Linux-only: the Windows
  # MinGW build links as is and macOS AppleClang already defaults the option OFF.
  buildArguments: @["-DBUILD_APPS=OFF", "-DBUILD_DEC=OFF", "-DBUILD_ENC=ON", "-DENABLE_NASM=ON"] &
    (when defined(linux): @["-DSVT_AV1_LTO=OFF"] else: newSeq[string]()),
  ffFlag: "--enable-libsvtav1",
)
let whisper = Package(
  name: "whisper",
  sourceUrl: "https://github.com/ggml-org/whisper.cpp/archive/refs/tags/v1.8.2.tar.gz",
  sha256: "bcee25589bb8052d9e155369f6759a05729a2022d2a8085c1aa4345108523077",
  buildSystem: "cmake",
  buildArguments: @[
    "-DGGML_NATIVE=OFF", # Favor portability, don't use native CPU instructions
    "-DGGML_CUDA=" & (if enableCuda: "ON" else: "OFF"),
    "-DWHISPER_SDL2=OFF",
    "-DWHISPER_BUILD_EXAMPLES=OFF",
    "-DWHISPER_BUILD_TESTS=OFF",
    "-DWHISPER_BUILD_SERVER=OFF",
    when defined(macosx) and hostCPU == "arm64": "-DGGML_METAL=ON" else: "-DGGML_METAL=OFF",
    when defined(macosx): "-DGGML_METAL_EMBED_LIBRARY=ON" else: "-DGGML_METAL_EMBED_LIBRARY=OFF",
  ],
  ffFlag: "--enable-whisper",
)
let x264 = Package(
  name: "x264",
  sourceUrl: "https://code.videolan.org/videolan/x264/-/archive/32c3b801191522961102d4bea292cdb61068d0dd/x264-32c3b801191522961102d4bea292cdb61068d0dd.tar.bz2",
  sha256: "d7748f350127cea138ad97479c385c9a35a6f8527bc6ef7a52236777cf30b839",
  buildArguments: "--disable-cli --disable-lsmash --disable-swscale --disable-ffms --enable-strip".split(" "),
  ffFlag: "--enable-libx264",
)
let x265 = Package(
  name: "x265",
  sourceUrl: "https://bitbucket.org/multicoreware/x265_git/downloads/x265_4.1.tar.gz",
  sha256: "a31699c6a89806b74b0151e5e6a7df65de4b49050482fe5ebf8a4379d7af8f29",
  buildSystem: "x265",
  ffFlag: "--enable-libx265"
)
let ffmpeg = Package(
  name: "ffmpeg",
  sourceUrl: "https://ffmpeg.org/releases/ffmpeg-8.0.1.tar.xz",
  sha256: "05ee0b03119b45c0bdb4df654b96802e909e0a752f72e4fe3794f487229e5a41",
)

# ML Libraries
let libfacedetectionBaseArgs = @["-DBUILD_SHARED_LIBS=OFF", "-DDEMO=OFF", "-DCMAKE_BUILD_TYPE=MinSizeRel"]

# Platform-specific SIMD flags for libfacedetection
proc getLibfacedetectionArgs(): seq[string] =
  result = libfacedetectionBaseArgs
  when defined(macosx):
    # Check if running on Apple Silicon (ARM64)
    let (arch, _) = gorgeEx("uname -m")
    if arch.strip() == "arm64":
      result.add("-DENABLE_AVX2=OFF")
      result.add("-DENABLE_AVX512=OFF")
      result.add("-DENABLE_NEON=ON")
  elif defined(linux):
    # Check architecture on Linux
    let (arch, _) = gorgeEx("uname -m")
    if arch.strip() in ["aarch64", "arm64"]:
      result.add("-DENABLE_AVX2=OFF")
      result.add("-DENABLE_AVX512=OFF")
      result.add("-DENABLE_NEON=ON")
  elif defined(windows):
    # MinGW build: no OpenMP runtime to ship, no LTO (GCC 11.1 ICE). The
    # generator and compilers are chosen by cmakeBuild.
    result.add("-DUSE_OPENMP=OFF")

let libfacedetection = Package(
  name: "libfacedetection",
  sourceUrl: "https://github.com/ShiqiYu/libfacedetection/archive/refs/tags/v3.0.tar.gz",
  sha256: "66dc6b47b11db4bf4ef73e8b133327aa964dbd8b2ce9e0ef4d1e94ca08d40b6a",
  buildSystem: "cmake",
  buildArguments: getLibfacedetectionArgs(),
)

let opencv = Package(
  name: "opencv",
  sourceUrl: "https://github.com/opencv/opencv/archive/refs/tags/4.10.0.tar.gz",
  sha256: "b2171af5be6b26f7a06b1229948bbb2bdaa74fcf5cd097e0af6378fce50a6eb9",
  buildSystem: "cmake",
  buildArguments: @[
    "-DCMAKE_BUILD_TYPE=MinSizeRel",
    "-DBUILD_SHARED_LIBS=OFF",
    "-DBUILD_LIST=core,imgproc,objdetect",
    "-DBUILD_opencv_apps=OFF",
    "-DBUILD_EXAMPLES=OFF",
    "-DBUILD_DOCS=OFF",
    "-DBUILD_TESTS=OFF",
    "-DBUILD_PERF_TESTS=OFF",
    # Explicitly disable unwanted modules (BUILD_LIST alone is insufficient)
    "-DBUILD_opencv_calib3d=OFF",
    "-DBUILD_opencv_features2d=OFF",
    "-DBUILD_opencv_flann=OFF",
    "-DBUILD_opencv_dnn=OFF",
    "-DBUILD_opencv_gapi=OFF",
    "-DBUILD_opencv_highgui=OFF",
    "-DBUILD_opencv_ml=OFF",
    "-DBUILD_opencv_video=OFF",
    "-DBUILD_opencv_stitching=OFF",
    "-DBUILD_opencv_videoio=OFF",
    # NOTE: opencv_photo kept for future image preprocessing
    # Disable unused 3rdparty dependencies
    "-DWITH_CAROTENE=OFF",
    "-DWITH_EIGEN=OFF",
    "-DWITH_ADE=OFF",
    "-DWITH_FLATBUFFERS=OFF",
    "-DWITH_ITT=OFF",
    # Disable system integrations
    "-DWITH_CUDA=OFF",
    "-DWITH_OPENCL=OFF",
    "-DWITH_IPP=OFF",
    "-DWITH_TBB=OFF",
    "-DWITH_GTK=OFF",
    "-DWITH_QT=OFF",
    "-DWITH_FFMPEG=OFF",
    "-DWITH_V4L=OFF",
    "-DWITH_1394=OFF",
    "-DWITH_OPENEXR=OFF",
    "-DWITH_JASPER=OFF",
    "-DWITH_TIFF=OFF",
    "-DWITH_WEBP=OFF",
    "-DWITH_PNG=OFF",
    "-DWITH_JPEG=OFF",
    "-DENABLE_LTO=ON",
  ],
)

proc setupPackages(enableWhisper: bool, crossWindows = false): seq[Package] =
  result = @[]
  var ass = libass
  ass.buildArguments = assArgs(crossWindows)
  result &= [zlib, freetype, fribidi, harfbuzz, ass]
  if not defined(macosx):
    result.add nvheaders
  if enableWhisper:
    result.add whisper
  result &= [lame, opus, dav1d, x264]
  if not disableVpx:
    result.add vpx
  if not disableSvtAv1:
    result.add svtav1
  if not disableHevc:
    result.add x265
  return result

proc setupMLPackages(): seq[Package] =
  # ONNX Runtime is not built from source: `nimble fetchort` downloads the
  # pinned official binaries. OpenCV is not linked on Windows.
  when defined(windows):
    return @[libfacedetection]
  else:
    return @[libfacedetection, opencv]

func location(package: Package): string = # tar location
  if package.name == "libvpx":
    "v1.15.2.tar.gz"
  elif package.name == "nv-codec-headers":
    "n13.0.19.0.tar.gz"
  elif package.name == "whisper":
    "v1.8.2.tar.gz"
  else:
    package.sourceUrl.split("/")[^1]

func dirName(package: Package): string =
  if package.name == "libvpx":
    return "libvpx-1.15.2"
  if package.name == "nv-codec-headers":
    return "nv-codec-headers-n13.0.19.0"
  if package.name == "whisper":
    return "whisper.cpp-1.8.2"
  if package.name == "libfacedetection":
    return "libfacedetection-3.0"
  if package.name == "opencv":
    return "opencv-4.10.0"

  var name = package.location
  for ext in [".tar.gz", ".tar.xz", ".tar.bz2", ".orig"]:
    if name.endsWith(ext):
      name = name[0..^ext.len+1]

  if package.name != "x265":
    return name.replace("_", "-")
  return name


# Shell for the `bash -c` calls below. On Windows, exec and gorgeEx start
# commands with CreateProcess, which searches System32 before PATH, so a
# bare `bash` is WSL's launcher wherever WSL is installed. Name Git's bash
# instead (HONEYCLIP_BASH overrides it).
when defined(windows):
  let bashExe = "\"" & getEnv("HONEYCLIP_BASH", "C:/Program Files/Git/usr/bin/bash.exe") & "\""
else:
  let bashExe = "bash"

# Windows path conversion utilities for bash interop
when defined(windows):
  proc detectBashPathStyle(): string =
    ## Detect if we're in WSL (linux-gnu) or MSYS2 (msys)
    ## Returns "wsl" for /mnt/c/... paths, "msys" for /c/... paths
    try:
      let ostype = gorgeEx(bashExe & " -c 'echo $OSTYPE'").output.strip()
      if ostype.contains("linux"):
        return "wsl"    # /mnt/c/Users/...
      elif ostype.contains("msys"):
        return "msys"   # /c/Users/...
      else:
        return "msys"   # Default fallback for unknown environments
    except:
      return "msys"     # Safe default if detection fails
  
  proc toUnixPath(p: string, style: string = ""): string =
    ## Convert Windows path to Unix style for bash
    ## style: "wsl" or "msys" (auto-detect if empty)
    let actualStyle = if style.len == 0: detectBashPathStyle() else: style
    result = p.replace("\\", "/")
    if result.len >= 2 and result[1] == ':':
      let drive = result[0].toLowerAscii
      case actualStyle
      of "wsl":
        result = "/mnt/" & drive & result[2..^1]
      of "msys":
        result = "/" & drive & result[2..^1]
      else:
        result = "/" & drive & result[2..^1]  # Default to msys style


proc getFileHash(filename: string): string =
  if not fileExists(filename):
    raise newException(IOError, "File does not exist: " & filename)

  # Try sha256sum first (Git Bash/Linux), then shasum (macOS), then certutil (Windows)
  var output: string
  var exitCode: int
  (output, exitCode) = gorgeEx("sha256sum " & filename)
  if exitCode != 0:
    (output, exitCode) = gorgeEx("shasum -a 256 " & filename)
  if exitCode != 0:
    # Windows fallback using certutil
    (output, exitCode) = gorgeEx("certutil -hashfile " & filename & " SHA256")
    if exitCode == 0:
      # certutil output format is different - hash is on second line
      let lines = output.splitLines()
      if lines.len >= 2:
        return lines[1].strip().toLowerAscii()
  if exitCode != 0:
    raise newException(IOError, "Cannot hash file: " & filename)
  result = output.split()[0]
  # sha256sum prefixes hash with \ when filename contains backslashes (Windows paths)
  result = result.strip(chars = {'\\'})

proc checkHash(package: Package, filename: string) =
  let hash = getFileHash(filename)
  if package.sha256 != hash:
    echo filename
    echo &"sha256 hash of {package.name} tarball do not match!\nExpected: {package.sha256}\nGot: {hash}"
    quit(1)

const OrtVersion = "1.30.1"
## Pinned official ONNX Runtime assets: (name, size, sha256). Never CUDA/cuDNN.
const OrtAssets = [
  ("onnxruntime-win-x64-gpu_cuda12-1.30.1.zip", 380122657, "b3e4572f12d68baf879477c5c2cfae3b8a2b8b3bdab432ae299e421fe6c62f2a"),
  ("onnxruntime-win-x64-1.30.1.zip", 82695782, "9e70d829a7c2014c6f6d2889cd3578733c2e5bbe919e186b5f2038d59176ab13"),
  ("onnxruntime-linux-x64-1.30.1.tgz", 11318720, "35a95c9c2b298bbd7dd2d63c73b333adb039b7a0faa04790fa69243dfddefdd3"),
  ("onnxruntime-linux-x64-gpu_cuda12-1.30.1.tgz", 439350611, "c19c47d51fb79828e28270c801b43121f074bf5d9546ddd30cd2029a4ca2d7cf"),
  ("onnxruntime-osx-arm64-1.30.1.tgz", 42491948, "b9b1f72babd1b121b2323ac3069939623ce1d75db693b282bf5c2e593d340c79"),
]

proc ortAssetForHost(): string =
  ## Asset name for this host, or "" when ONNX Runtime has no official build.
  let cpuOnly = getEnv("HONEYCLIP_ORT_CPU") == "1"
  when defined(windows):
    return if cpuOnly: "onnxruntime-win-x64-1.30.1.zip"
           else: "onnxruntime-win-x64-gpu_cuda12-1.30.1.zip"
  elif defined(macosx):
    let (arch, _) = gorgeEx("uname -m")
    return if arch.strip() == "arm64": "onnxruntime-osx-arm64-1.30.1.tgz" else: ""
  else:
    let (arch, _) = gorgeEx("uname -m")
    if arch.strip() != "x86_64":
      return ""
    return if cpuOnly: "onnxruntime-linux-x64-1.30.1.tgz"
           else: "onnxruntime-linux-x64-gpu_cuda12-1.30.1.tgz"


proc archiveFfmpegLibsDirectly(mingwBin: string): int =
  ## mingw32-make cuts command lines at ~8191 characters. FFmpeg writes each
  ## library's object list with `echo $^ > lib.a.objs`; for libavcodec and
  ## libavformat that line is longer, the redirection is cut off, and `ar`
  ## then fails on a missing response file. Take the line from a dry run,
  ## write the response file from here and archive. Returns the number of
  ## libraries archived. Libraries with objects still missing are skipped.
  let env = &"export PATH=\"{mingwBin}:$PATH\""
  for lib in ["libavutil", "libswresample", "libswscale", "libavcodec",
              "libavformat", "libavfilter", "libavdevice"]:
    let archive = lib & "/" & lib & ".a"
    if not dirExists(lib): continue
    if fileExists(archive): rmFile(archive)  # empty stub left by the failed rule
    let dryRun = getCurrentDir() / (archive & ".dryrun")
    exec &"{bashExe} -c '{env} && mingw32-make -n {archive} > {archive}.dryrun'"
    let marker = " > " & archive & ".objs"
    for line in readFile(dryRun).splitLines:
      if line.startsWith("echo ") and marker in line:
        let objs = line[5 ..< line.find(marker)].strip
        if objs.splitWhitespace.allIt(fileExists(it)):
          writeFile(archive & ".objs", objs)
          exec &"{bashExe} -c '{env} && ar rcD {archive} @{archive}.objs'"
          rmFile(archive & ".objs")
          inc result
        break
    rmFile(dryRun)

proc makeInstall(packageName: string = "", buildPath: string = "") =
  when defined(macosx):
    exec "make -j$(sysctl -n hw.ncpu)"
    exec "make install"
  elif defined(linux):
    exec "make -j$(nproc)"
    exec "make install"
  elif defined(windows):
    # Use mingw32-make to avoid Chocolatey's make which has SHELL path issues
    let mingwBin = toUnixPath(getHomeDir()) & ".choosenim/toolchains/mingw64/bin"
    # libvpx uses out-of-source build on Windows (see configure section)
    let cdPrefix = if packageName == "libvpx": "cd build_vpx && " else: ""
    # Use mingw32-make instead of make to avoid Windows path space issues with libtool
    let makeCmd = &"{bashExe} -c 'export PATH=\"{mingwBin}:/c/Program Files/NASM:$PATH\" && {cdPrefix}mingw32-make -j4'"
    if packageName == "" and fileExists("ffbuild/library.mak"):
      # FFmpeg: its biggest archives exceed mingw32-make's command-line limit.
      # A library is only archived once all its objects exist, and -j4 stops
      # at the first failure, so libavcodec and libavformat can each take a
      # round; 4 attempts leaves one spare.
      for attempt in 1 .. 4:
        try:
          exec makeCmd
          break
        except OSError:
          if attempt == 4: raise
          echo "mingw32-make failed; archiving FFmpeg libraries directly (command-line limit)"
          discard archiveFfmpegLibsDirectly(mingwBin)
    else:
      exec makeCmd

    # LAME uses libtool which breaks on Windows due to space in Git path
    # Manually install instead of using make install
    if packageName == "lame":
      echo "Installing LAME manually (bypassing libtool)..."
      mkDir(buildPath / "lib")
      mkDir(buildPath / "include" / "lame")
      cpFile("libmp3lame" / ".libs" / "libmp3lame.a", buildPath / "lib" / "libmp3lame.a")
      cpFile("include" / "lame.h", buildPath / "include" / "lame" / "lame.h")
    elif packageName == "x264":
      # x264's make install fails on Windows due to gcc-ranlib path translation issues
      # Manually install the library and headers
      echo "Installing x264 manually (bypassing ranlib path issue)..."
      mkDir(buildPath / "lib")
      mkDir(buildPath / "lib" / "pkgconfig")
      mkDir(buildPath / "include")
      cpFile("libx264.a", buildPath / "lib" / "libx264.a")
      cpFile("x264.h", buildPath / "include" / "x264.h")
      cpFile("x264_config.h", buildPath / "include" / "x264_config.h")
      cpFile("x264.pc", buildPath / "lib" / "pkgconfig" / "x264.pc")
    else:
      exec &"{bashExe} -c 'export PATH=\"{mingwBin}:/c/Program Files/NASM:$PATH\" && {cdPrefix}mingw32-make install'"
  else:
    exec "make -j4"
    exec "make install"

# Forward declarations for ML library build infrastructure
proc addCcacheIfAvailable(cmakeArgs: var seq[string])

proc cmakeBuild(package: Package, buildPath: string, crossWindows: bool = false) =
  mkDir("build_cmake")

  var cmakeArgs = @[
    &"-DCMAKE_INSTALL_PREFIX={buildPath}",
    "-DBUILD_SHARED_LIBS=OFF",
    "-DBUILD_STATIC_LIBS=ON",
    # Required for CMake 3.27+ which removed compatibility with cmake_minimum_required < 3.5
    "-DCMAKE_POLICY_VERSION_MINIMUM=3.5",
  ]

  # Only add Release build type if package doesn't specify one
  var hasBuildType = false
  for arg in package.buildArguments:
    if arg.contains("CMAKE_BUILD_TYPE"):
      hasBuildType = true
      break
  if not hasBuildType:
    cmakeArgs.add("-DCMAKE_BUILD_TYPE=Release")

  cmakeArgs &= package.buildArguments

  # On Windows, use MinGW Makefiles instead of Visual Studio
  when defined(windows):
    if not crossWindows:
      let mingwPath = getHomeDir() / ".choosenim/toolchains/mingw64/bin"
      cmakeArgs.add("-G")
      cmakeArgs.add("\"MinGW Makefiles\"")
      cmakeArgs.add(&"-DCMAKE_C_COMPILER={mingwPath}/gcc.exe")
      cmakeArgs.add(&"-DCMAKE_CXX_COMPILER={mingwPath}/g++.exe")
      cmakeArgs.add(&"-DCMAKE_MAKE_PROGRAM={mingwPath}/mingw32-make.exe")

  # Add ccache if available
  addCcacheIfAvailable(cmakeArgs)

  # Add platform-specific arguments for cross-compilation
  if crossWindows:
    cmakeArgs.add("-DCMAKE_SYSTEM_NAME=Windows")
    cmakeArgs.add("-DCMAKE_C_COMPILER=x86_64-w64-mingw32-gcc-posix")
    cmakeArgs.add("-DCMAKE_CXX_COMPILER=x86_64-w64-mingw32-g++-posix")
    cmakeArgs.add("-DCMAKE_RC_COMPILER=x86_64-w64-mingw32-windres")
    cmakeArgs.add("-DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER")
    cmakeArgs.add("-DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY")
    cmakeArgs.add("-DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY")

    # Platform-specific build arguments for ML libraries
    case package.name
    of "opencv":
      # Already disabled in base config, but make explicit for cross-compile
      if not cmakeArgs.contains("-DWITH_CUDA=OFF"):
        cmakeArgs.add("-DWITH_CUDA=OFF")
      if not cmakeArgs.contains("-DWITH_OPENCL=OFF"):
        cmakeArgs.add("-DWITH_OPENCL=OFF")
    of "libfacedetection":
      # Disable demos/tests for cross-build (already in base config)
      discard
    else:
      discard

  withDir "build_cmake":
    let cmakeCmd = "cmake " & cmakeArgs.join(" ") & " .."
    echo "RUN: ", cmakeCmd
    exec cmakeCmd
    makeInstall()

  # Fix whisper.pc file to include correct library order and dependencies
  if package.name == "whisper":
    # Fix library naming for cross-compilation - add lib prefix if missing
    let libDir = buildPath / "lib"
    for libFile in ["ggml.a", "ggml-base.a", "ggml-cpu.a"]:
      let srcFile = libDir / libFile
      let dstFile = libDir / ("lib" & libFile)
      if fileExists(srcFile) and not fileExists(dstFile):
        echo &"Renaming {srcFile} to {dstFile}"
        exec &"mv \"{srcFile}\" \"{dstFile}\""
    
    let pcFile = buildPath / "lib/pkgconfig/whisper.pc"
    if fileExists(pcFile):
      echo "Fixing whisper.pc file"
      var content = readFile(pcFile)

      # Replace the Libs line with correct library order and add Libs.private
      when defined(macosx) and defined(arm64):
        content = content.replace(
          "Libs: -L${libdir} -lggml  -lggml-base -lwhisper",
          "Libs: -L${libdir} -lggml -lggml-base -lwhisper -lggml-cpu -lggml-blas -lggml-metal"
        )
      elif defined(macosx):
        content = content.replace(
          "Libs: -L${libdir} -lggml  -lggml-base -lwhisper",
          "Libs: -L${libdir} -lggml -lggml-base -lwhisper -lggml-cpu -lggml-blas"
        )
      else:
        content = content.replace(
          "Libs: -L${libdir} -lggml  -lggml-base -lwhisper",
          (if enableCuda: "Libs: -L${libdir} -lwhisper -lggml-base -lggml -lggml-cpu -lggml-cuda -L/usr/local/cuda-12.8/lib64/stubs -L/usr/local/cuda-12.8/lib64 -lcuda -lcudart -lcublas -lcublasLt"
           else: "Libs: -L${libdir} -lwhisper -lggml-base -lggml -lggml-cpu")
        )

      if not content.contains("Libs.private:"):
        var libsPrivate = ""
        when defined(macosx):
          libsPrivate = "-framework Accelerate -framework MetalKit -framework Foundation"
          when hostCPU == "arm64":
            libsPrivate = "-framework Accelerate -framework Metal -framework MetalKit -framework Foundation"

        when defined(macosx):
          libsPrivate &= " -lc++"
        else:
          libsPrivate = "-lgomp -lpthread -lm -lstdc++"
        content = content.replace(
          "Cflags: -I${includedir}",
          &"Libs.private: {libsPrivate}\nCflags: -I${{includedir}}\n\nRequires:\nConflicts:"
        )

      writeFile(pcFile, content)

proc x265Build(buildPath: string, crossWindows: bool = false) =
  # Build x265 multiple times following the Homebrew approach:
  #  1: Build 12 bits static library version in separate directory (if enabled)
  #  2: Build 10 bits static library version in separate directory
  #  3: Build 8 bits version, linking also 10 and optionally 12 bits
  # By default supports 8 and 10 bits pixel formats (12-bit disabled for size)

  # For 10/12 bits version, only x86_64 has assembly instructions available
  var highBitDepthArgs: seq[string] = @[
    "-DHIGH_BIT_DEPTH=1",
    "-DEXPORT_C_API=0",
    "-DENABLE_SHARED=0",
    "-DENABLE_CLI=0"
  ]

  let isLinuxAarch64 = defined(linux) and hostCPU == "arm64"
  let isX86_64 = hostCPU in ["amd64", "i386"] # Nim uses "amd64" for x86_64

  if not isX86_64:
    highBitDepthArgs.add("-DENABLE_ASSEMBLY=0")

  if isLinuxAarch64:
    highBitDepthArgs.add("-DENABLE_SVE2=0")

  # Common cmake args for all builds
  var commonArgs = @[
    &"-DCMAKE_INSTALL_PREFIX={buildPath}",
    "-DCMAKE_BUILD_TYPE=Release",
    "-DCMAKE_POLICY_VERSION_MINIMUM=3.5",  # CMake 4 compatibility for subdirectories
  ]

  # On Windows, use MinGW Makefiles instead of Visual Studio
  when defined(windows):
    if not crossWindows:
      let mingwPath = getHomeDir() / ".choosenim/toolchains/mingw64/bin"
      commonArgs.add("-G")
      commonArgs.add("\"MinGW Makefiles\"")
      commonArgs.add(&"-DCMAKE_C_COMPILER={mingwPath}/gcc.exe")
      commonArgs.add(&"-DCMAKE_CXX_COMPILER={mingwPath}/g++.exe")
      commonArgs.add(&"-DCMAKE_MAKE_PROGRAM={mingwPath}/mingw32-make.exe")

  # Add cross-compilation flags if needed
  if crossWindows:
    commonArgs.add("-DCMAKE_SYSTEM_NAME=Windows")
    commonArgs.add("-DCMAKE_C_COMPILER=x86_64-w64-mingw32-gcc-posix")
    commonArgs.add("-DCMAKE_CXX_COMPILER=x86_64-w64-mingw32-g++-posix")
    commonArgs.add("-DCMAKE_RC_COMPILER=x86_64-w64-mingw32-windres")
    commonArgs.add("-DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER")
    commonArgs.add("-DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY")
    commonArgs.add("-DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY")

  # Build 12-bit version (optional, disabled by default for size)
  if enable12bit:
    echo "Building x265 12-bit..."
    var cmake12Args = @["-S", "source", "-B", "12bit", "-DMAIN12=ON"] & highBitDepthArgs & commonArgs
    let cmake12Cmd = "cmake " & cmake12Args.join(" ")
    echo "RUN: ", cmake12Cmd
    exec cmake12Cmd
    exec "cmake --build 12bit"
    exec "mv 12bit/libx265.a 12bit/libx265_main12.a"

  # Build 10-bit version
  echo "Building x265 10-bit..."
  var cmake10Args = @["-S", "source", "-B", "10bit"] & highBitDepthArgs & commonArgs
  # Not applied for size: "-DENABLE_HDR10_PLUS=ON"
  let cmake10Cmd = "cmake " & cmake10Args.join(" ")
  echo "RUN: ", cmake10Cmd
  exec cmake10Cmd
  exec "cmake --build 10bit"
  exec "mv 10bit/libx265.a 10bit/libx265_main10.a"

  # Build 8-bit version with linked 10-bit and optionally 12-bit
  echo "Building x265 8-bit with multi-bit-depth support..."

  # Create 8bit directory and copy the 10-bit library
  mkDir("8bit")
  cpFile("10bit/libx265_main10.a", "8bit/libx265_main10.a")

  # Build cmake command
  var cmake8Cmd = "cmake -S source -B 8bit"
  if enable12bit:
    # Copy 12-bit library and configure for 12-bit support
    cpFile("12bit/libx265_main12.a", "8bit/libx265_main12.a")
    cmake8Cmd &= " \"-DEXTRA_LIB=x265_main10.a;x265_main12.a\""
    cmake8Cmd &= " -DLINKED_12BIT=1"
  else:
    cmake8Cmd &= " -DEXTRA_LIB=x265_main10.a"

  cmake8Cmd &= " -DEXTRA_LINK_FLAGS=-L."
  cmake8Cmd &= " -DLINKED_10BIT=1"
  cmake8Cmd &= " -DENABLE_SHARED=0"
  cmake8Cmd &= " -DENABLE_CLI=0"
  for arg in commonArgs:
    cmake8Cmd &= " " & arg

  if isLinuxAarch64:
    cmake8Cmd &= " -DENABLE_SVE2=0"

  echo "RUN: ", cmake8Cmd
  exec cmake8Cmd
  exec "cmake --build 8bit"

  # Manually combine libraries for multi-bit-depth support
  echo "Combining x265 libraries for multi-bit-depth support..."
  when defined(macosx):
    if enable12bit:
      exec "libtool -static -o 8bit/libx265_combined.a 8bit/libx265.a 10bit/libx265_main10.a 12bit/libx265_main12.a"
    else:
      exec "libtool -static -o 8bit/libx265_combined.a 8bit/libx265.a 10bit/libx265_main10.a"
  else:
    # For Linux or cross-compilation, use ar with MRI script
    var arCommand = "ar"
    when defined(windows):
      if not crossWindows:
        # Use Unix-style path for bash
        proc toUnixPath(p: string): string =
          result = p.replace("\\", "/")
          if result.len >= 2 and result[1] == ':':
            result = "/" & result[0].toLowerAscii & result[2..^1]
        arCommand = toUnixPath(getHomeDir()) & ".choosenim/toolchains/mingw64/bin/ar.exe"
    if crossWindows:
      arCommand = "x86_64-w64-mingw32-ar"

    # Create MRI script with paths relative to 8bit directory
    withDir "8bit":
      var mriContent = "CREATE libx265_combined.a\nADDLIB libx265.a\nADDLIB libx265_main10.a\n"
      if enable12bit:
        mriContent &= "ADDLIB libx265_main12.a\n"
      mriContent &= "SAVE\nEND\n"
      writeFile("combine.mri", mriContent)
      when defined(windows):
        # On Windows, use bash to run ar with MRI input
        exec &"{bashExe} -c '{arCommand} -M < combine.mri'"
      else:
        exec &"{arCommand} -M < combine.mri"

  # Replace the 8-bit only library with the combined one
  exec "mv 8bit/libx265_combined.a 8bit/libx265.a"

  # Install from 8bit build
  exec "cmake --install 8bit"


proc mesonBuild(package: Package, buildPath: string, crossWindows: bool = false) =
  ## Per-package options come from package.buildArguments: meson rejects
  ## unknown -D options, so nothing package-specific is hard-coded here.
  mkDir("build_meson")

  # On Windows, convert buildPath to Unix-style for meson
  var prefixPath = buildPath
  when defined(windows):
    proc toUnixPath(p: string): string =
      result = p.replace("\\", "/")
      if result.len >= 2 and result[1] == ':':
        result = "/" & result[0].toLowerAscii & result[2..^1]
    prefixPath = toUnixPath(buildPath)

  var mesonArgs = @[
    &"--prefix={prefixPath}",
    "--buildtype=release",
    "--default-library=static",
    # No hidden subproject downloads (supply chain): every dependency is an
    # explicit, hash-pinned Package.
    "--wrap-mode=nodownload",
  ]
  mesonArgs &= package.buildArguments

  if crossWindows:
    # Create cross-compilation file for meson
    let crossFile = "build_meson/meson-cross.txt"
    writeFile(crossFile, """
[binaries]
c = 'x86_64-w64-mingw32-gcc-posix'
cpp = 'x86_64-w64-mingw32-g++-posix'
ar = 'x86_64-w64-mingw32-ar'
strip = 'x86_64-w64-mingw32-strip'
pkgconfig = 'x86_64-w64-mingw32-pkg-config'

[host_machine]
system = 'windows'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
""")
    mesonArgs.add("--cross-file=meson-cross.txt")

  withDir "build_meson":
    let mesonCmd = "meson setup " & mesonArgs.join(" ") & " .."
    echo "RUN: ", mesonCmd
    when defined(windows):
      # Find Python Scripts directory where meson is installed
      let pythonScripts = getEnv("APPDATA") / "Python/Python314/Scripts"
      let mingwBin = toUnixPath(getHomeDir()) & ".choosenim/toolchains/mingw64/bin"
      exec &"{bashExe} -c 'export PATH=\"{pythonScripts}:{mingwBin}:$PATH\" && {mesonCmd}'"
      exec &"{bashExe} -c 'export PATH=\"{pythonScripts}:{mingwBin}:$PATH\" && ninja'"
      exec &"{bashExe} -c 'export PATH=\"{pythonScripts}:{mingwBin}:$PATH\" && ninja install'"
    else:
      exec mesonCmd
      exec "ninja"
      exec "ninja install"

proc fixZlibInstall(buildPath: string, crossWindows: bool) =
  ## zlib 1.3.2's CMake names its static library libzs.a on WIN32 while
  ## zlib.pc says -lz (Pitfall 3): rename it for a Windows target. On every OS
  ## no shared zlib may sit in build/lib, or -lz would bind to it.
  let libDir = buildPath / "lib"
  if crossWindows or defined(windows):
    let zs = libDir / "libzs.a"
    if fileExists(zs):
      echo "zlib: renaming libzs.a to libz.a"
      if fileExists(libDir / "libz.a"): rmFile(libDir / "libz.a")
      mvFile(zs, libDir / "libz.a")
    if fileExists(libDir / "libz.dll.a"):
      echo "zlib: removing the import library libz.dll.a"
      rmFile(libDir / "libz.dll.a")
  var found = false
  for dir in [libDir, buildPath / "lib64"]:
    if not dirExists(dir): continue
    if fileExists(dir / "libz.a"): found = true
    for f in listFiles(dir):
      let n = extractFilename(f)
      if n.startsWith("libz.so") or n == "libz.dll.a" or
         (n.startsWith("libz.") and n.endsWith(".dylib")):
        quit("zlib: shared library " & f & " in the build tree; FFmpeg and " &
             "honeyclip must link zlib statically. Remove it and rebuild.")
  if not found:
    quit("zlib: libz.a missing in " & libDir & " after install")

proc ffmpegSetup(crossWindows: bool) =
  # Create directories
  mkDir("ffmpeg_sources")
  mkDir("build")

  let buildPath = absolutePath("build")
  let packages = setupPackages(enableWhisper=enableWhisper, crossWindows=crossWindows)

  withDir "ffmpeg_sources":
    for package in @[ffmpeg] & packages:
      if not fileExists(package.location):

        if package.mirrorUrl != "":
          exec &"curl -O -L {package.mirrorUrl}"
        else:
          exec &"curl -O -L {package.sourceUrl}"
        # Use absolute path because gorgeEx behavior with withDir varies by platform
        checkHash(package, absolutePath(package.location))

      var tarArgs = "xf"
      if package.location.endsWith("bz2"):
        tarArgs = "xjf"

      if not dirExists(package.name):
        exec &"tar {tarArgs} {package.location}"
        if package.dirName != package.name:
          mvDir(package.dirName, package.name)
        let patchFile = &"../patches/{package.name}.patch"
        if fileExists(patchFile):
          let cmd = &"patch -d {package.name} -i {absolutePath(patchFile)} -p1 --force"
          echo "Applying patch: ", cmd
          exec cmd

      if package.name == "ffmpeg": # build later
        continue

      withDir package.name:
        if package.buildSystem == "cmake":
          cmakeBuild(package, buildPath, crossWindows)
          if package.name == "zlib":
            fixZlibInstall(buildPath, crossWindows)
        elif package.buildSystem == "x265":
          x265build(buildPath, crossWindows)
        elif package.buildSystem == "meson":
          mesonBuild(package, buildPath, crossWindows)
        else:
          # Special handling for nv-codec-headers which doesn't use configure
          if package.name == "nv-codec-headers":
            when defined(windows):
              let mingwBin = toUnixPath(getHomeDir()) & ".choosenim/toolchains/mingw64/bin"
              exec &"{bashExe} -c 'export PATH=\"{mingwBin}:$PATH\" && mingw32-make install PREFIX=\"{buildPath}\"'"
            else:
              exec &"make install PREFIX=\"{buildPath}\""
          else:
            let makefileCheck = when defined(windows):
              (if package.name == "libvpx": "build_vpx/Makefile" else: "Makefile")
            else: "Makefile"
            if not fileExists(makefileCheck) or package.name == "x264":
              var args = package.buildArguments
              var envPrefix = ""
              if crossWindows:
                if package.name == "libvpx":
                  args.add("--target=x86_64-win64-gcc")
                else:
                  args.add("--host=x86_64-w64-mingw32")
                envPrefix = "CC=x86_64-w64-mingw32-gcc-posix CXX=x86_64-w64-mingw32-g++-posix AR=x86_64-w64-mingw32-ar STRIP=x86_64-w64-mingw32-strip RANLIB=x86_64-w64-mingw32-ranlib "
              if package.name != "x264":
                args.add "--disable-shared"
              when defined(windows):
                # Run configure through bash on Windows with MinGW compilers
                # Convert C:\Users\... to /c/Users/... for Git Bash
                proc toUnixPath(p: string): string =
                  result = p.replace("\\", "/")
                  if result.len >= 2 and result[1] == ':':
                    result = "/" & result[0].toLowerAscii & result[2..^1]
                let unixBuildPath = toUnixPath(buildPath)
                # libvpx needs out-of-source build on Windows: configure writes
                # absolute MSYS paths (/c/Users/...) that mingw32-make can't resolve.
                # Building from a subdir makes paths relative (../libs.mk).
                var cdPrefix = ""
                if package.name == "libvpx":
                  mkDir("build_vpx")
                  cdPrefix = "cd build_vpx && "
                let configurePath = if package.name == "libvpx": "../" else: "./"
                var configureCmd = &"{configurePath}configure --prefix=\"{unixBuildPath}\" --enable-static " & args.join(" ")
                let mingwBase = toUnixPath(getHomeDir()) & ".choosenim/toolchains/mingw64"
                let mingwBin = mingwBase & "/bin"
                var ccEnv = "CC=\"" & mingwBin & "/gcc.exe\" CXX=\"" & mingwBin & "/g++.exe\" "
                # Pin binutils strings: Sysinternals strings.exe (WindowsApps) breaks x264's endian test
                if package.name == "x264":
                  ccEnv.add "STRINGS=\"" & mingwBin & "/strings.exe\" "
                # Disable _FORTIFY_SOURCE: MinGW GCC 11.1.0 lacks __memset_chk/__memcpy_chk
                let fortifyFix = "CFLAGS=\"-O2 -D_FORTIFY_SOURCE=0\" CXXFLAGS=\"-O2 -D_FORTIFY_SOURCE=0\" "
                # Set CONFIG_SHELL to avoid libtool using Windows path with spaces
                configureCmd = bashExe & " -c 'export PATH=\"" & mingwBin & ":/c/Program Files/NASM:$PATH\" && export CONFIG_SHELL=/usr/bin/sh && " & cdPrefix & fortifyFix & ccEnv & envPrefix & configureCmd & "'"
                echo "RUN: ", configureCmd
                exec configureCmd
              else:
                var configureCmd = &"./configure --prefix=\"{buildPath}\" --enable-static " & args.join(" ")
                configureCmd = envPrefix & configureCmd
                echo "RUN: ", configureCmd
                exec configureCmd
            makeInstall(package.name, buildPath)

var filters: seq[string]
if enableWhisper:
  filters.add "whisper"
filters.add "scale,pad,format,gblur,aformat,abuffer,abuffersink,aresample,atempo,anull,anullsrc,volume,loudnorm,asetrate,astats,afftdn,highpass,equalizer,deesser,ametadata,anullsink,silencedetect,acrossfade".split(",")
# Brand steps (Phase 30): watermark, intro/outro join, burned ASS captions.
filters.add "overlay,colorchannelmixer,concat,fps,setsar,ass".split(",")

proc setupCommonFlags(packages: seq[Package]): string =
  # D-02: the only CLI built is ffmpeg-hc (--progs-suffix=-hc), the brand-only
  # binary copied beside honeyclip by copyBrandFfmpeg. Never ship a plain
  # `ffmpeg`: it would shadow the user's full ffmpeg for every other command
  # (Pitfall 7). ffplay and ffprobe stay disabled.
  # License option L2 (user decision at the Phase 30-01 checkpoint): the build
  # links GPLv2+ x264/x265, so it says so. patches/ffmpeg.patch no longer
  # relabels them as version3, and --enable-gpl makes config.h report
  # CONFIG_GPL 1 and a GPL FFMPEG_LICENSE (ffmpeg-hc -L shows GPL).
  var commonFlags = &"""
    --enable-version3 \
    --enable-gpl \
    --enable-static \
    --disable-shared \
    --disable-ffplay \
    --disable-ffprobe \
    --progs-suffix=-hc \
    --disable-doc \
    --disable-network \
    --disable-indevs \
    --disable-outdevs \
    --disable-xlib \
    --disable-bsfs \
    --disable-protocols \
    --enable-protocol=file \
    --disable-filters \
    --enable-filter={filters.join(",")} \
    --disable-encoder={encodersDisabled} \
    --disable-decoder={decodersDisabled} \
    --disable-demuxer={demuxersDisabled} \
    --disable-muxer={muxersDisabled} \
  """

  for package in packages:
    if package.ffFlag != "":
      commonFlags &= &"  {package.ffFlag} \\\n"

  if defined(arm) or defined(arm64):
    commonFlags &= "  --enable-neon \\\n"

  if defined(macosx):
    commonFlags &= "  --enable-videotoolbox \\\n"
    commonFlags &= "  --enable-audiotoolbox \\\n"
  else:
    commonFlags &= "  --enable-nvenc \\\n"
    commonFlags &= "  --enable-ffnvcodec \\\n"

  commonFlags &= "--disable-autodetect"
  return commonFlags


proc setupWindowsShell() =
  ## On Windows, copy sh.exe to mingw64/bin to avoid path-with-spaces issues.
  ## GNU Make resolves SHELL to the Windows path of sh.exe, and if that path
  ## contains spaces (e.g. C:/Program Files/Git/usr/bin/sh.exe), libtool breaks.
  when defined(windows):
    # Interactive Git Bash sets MSYSTEM=MINGW64; a non-login shell (as on CI)
    # doesn't, and then uname reports MSYS_NT, which FFmpeg's configure rejects
    # ("Native MSYS builds are discouraged").
    if getEnv("MSYSTEM").len == 0:
      putEnv("MSYSTEM", "MINGW64")
    let mingwBin = getHomeDir() / ".choosenim/toolchains/mingw64/bin"
    let shDest = mingwBin / "sh.exe"
    if not dirExists(mingwBin):
      quit("MinGW not found at " & mingwBin & ". Install Nim with choosenim, " &
           "which bundles it (see CLAUDE.md, Windows Native Build).")
    if not fileExists(shDest):
      # Find Git's sh.exe
      let gitShell = "C:/Program Files/Git/usr/bin/sh.exe"
      if fileExists(gitShell):
        echo "Copying sh.exe to mingw64/bin to avoid path-with-spaces issues..."
        cpFile(gitShell, shDest)
      else:
        echo "Warning: Could not find Git's sh.exe at ", gitShell

proc setupDeps() =
  setupWindowsShell()

  let (mesonOutput, mesonCode) = gorgeEx("command -v meson")
  let (ninjaOutput, ninjaCode) = gorgeEx("command -v ninja")

  var toInstall: seq[string] = @[]

  if mesonCode != 0:
    toInstall.add("meson")
  if ninjaCode != 0:
    toInstall.add("ninja")

  if toInstall.len > 0:
    when defined(macosx):
      # macOS: use Homebrew
      exec "brew install " & toInstall.join(" ")
    elif defined(linux):
      # Linux: detect package manager and install
      # ninja is named ninja-build on Debian/Ubuntu
      var linuxPackages = toInstall
      for i, pkg in linuxPackages:
        if pkg == "ninja":
          linuxPackages[i] = "ninja-build"

      if fileExists("/etc/debian_version"):
        exec "sudo apt update && sudo apt install -y " & linuxPackages.join(" ")
      elif fileExists("/etc/fedora-release") or fileExists("/etc/redhat-release"):
        exec "sudo dnf install -y " & linuxPackages.join(" ")
      elif fileExists("/etc/arch-release"):
        # Arch uses 'ninja' not 'ninja-build'
        exec "sudo pacman -Sy --noconfirm " & toInstall.join(" ")
      else:
        # Fallback to pip for unknown Linux distros
        echo "Unknown Linux distribution, using pip to install dependencies..."
        exec "pip install " & toInstall.join(" ")
    elif defined(windows):
      # Windows: use pip (meson/ninja are Python packages)
      exec "pip install " & toInstall.join(" ")
    else:
      # Fallback
      exec "pip install " & toInstall.join(" ")

# ML Library Build Infrastructure

proc setupCcacheDir(crossWindows: bool) =
  # Set separate ccache directory to prevent cache collisions
  let (ccacheCheck, ccacheCode) = gorgeEx("command -v ccache")
  if ccacheCode == 0:
    let homeDir = getEnv("HOME")
    if homeDir.len > 0:
      let ccacheDir = if crossWindows:
        homeDir / ".ccache/x86_64-w64-mingw32"
      else:
        homeDir / ".ccache/native"
      mkDir(ccacheDir)
      putEnv("CCACHE_DIR", ccacheDir)
      echo &"Using ccache directory: {ccacheDir}"

proc addCcacheIfAvailable(cmakeArgs: var seq[string]) =
  # Add ccache to CMake if available
  let (_, code) = gorgeEx("command -v ccache")
  if code == 0:
    cmakeArgs.add("-DCMAKE_C_COMPILER_LAUNCHER=ccache")
    cmakeArgs.add("-DCMAKE_CXX_COMPILER_LAUNCHER=ccache")

proc printCcacheStats() =
  # Print ccache statistics
  let (output, code) = gorgeEx("ccache -s")
  if code == 0:
    echo ""
    echo "ccache stats:"
    echo output

proc checkMLDependencies() =
  # Check for required build dependencies
  var missingDeps: seq[string] = @[]

  when defined(windows):
    # cmd.exe has no `command -v`; native Windows builds only libfacedetection
    let (cmakeOut, cmakeCode) = gorgeEx("where cmake")
    if cmakeCode != 0:
      missingDeps.add("cmake")
  else:
    let (cmakeOut, cmakeCode) = gorgeEx("command -v cmake")
    if cmakeCode != 0:
      missingDeps.add("cmake")

    let (pkgConfigOut, pkgConfigCode) = gorgeEx("command -v pkg-config")
    if pkgConfigCode != 0:
      missingDeps.add("pkg-config")

    let (pythonOut, pythonCode) = gorgeEx("command -v python3")
    if pythonCode != 0:
      let (python2Out, python2Code) = gorgeEx("command -v python")
      if python2Code != 0:
        missingDeps.add("python3")

  if missingDeps.len > 0:
    echo "ERROR: Required dependencies missing:"
    for dep in missingDeps:
      echo &"  - {dep}"
    echo ""
    echo "Install with:"
    when defined(macosx):
      echo "  brew install " & missingDeps.join(" ")
    elif defined(linux):
      # Try to detect Linux distribution
      if fileExists("/etc/debian_version"):
        echo "  sudo apt install " & missingDeps.join(" ")
      elif fileExists("/etc/redhat-release"):
        echo "  sudo dnf install " & missingDeps.join(" ")
      elif fileExists("/etc/arch-release"):
        echo "  sudo pacman -S " & missingDeps.join(" ")
      else:
        echo "  Ubuntu/Debian: sudo apt install " & missingDeps.join(" ")
        echo "  Fedora: sudo dnf install " & missingDeps.join(" ")
        echo "  Arch: sudo pacman -S " & missingDeps.join(" ")
    quit(1)

proc stripMLLibraries(buildPath: string) =
  ## Strip debug symbols from ML libraries to reduce size
  ## Creates separate debug symbol files before stripping (per CONTEXT.md)
  ## Uses platform-appropriate strip command
  echo "Stripping debug symbols from ML libraries..."

  let libDir = buildPath / "lib"
  if not dirExists(libDir):
    echo "  WARNING: lib directory not found, skipping strip"
    return

  when defined(macosx):
    # macOS: create .dSYM bundles with dsymutil, then strip -x
    # dsymutil extracts debug info into .dSYM bundle for crash reports
    echo "  Creating .dSYM debug symbol files..."
    # Use find command since walkFiles is not available in NimScript
    let (findOutput, findCode) = gorgeEx(&"find {libDir} -maxdepth 1 -name '*.a'")
    if findCode == 0:
      for libFile in findOutput.strip().splitLines():
        if libFile.len > 0:
          let dsymPath = libFile & ".dSYM"
          let (dsymOut, dsymCode) = gorgeEx(&"dsymutil {libFile} -o {dsymPath}")
          if dsymCode != 0:
            echo &"    WARNING: dsymutil failed for {libFile.extractFilename}: {dsymOut}"

    echo "  Stripping libraries..."
    let (output, code) = gorgeEx(&"find {libDir} -maxdepth 1 -name '*.a' -exec strip -x {{}} \\;")
    if code != 0:
      echo &"  WARNING: Strip failed: {output}"

  elif defined(linux):
    # Linux: extract debug info with objcopy, then strip --strip-unneeded
    # Creates .debug files that can be used with gdb for debugging
    echo "  Creating .debug symbol files..."
    # Use find command since walkFiles is not available in NimScript
    let (findOutput, findCode) = gorgeEx(&"find {libDir} -maxdepth 1 -name '*.a'")
    if findCode == 0:
      for libFile in findOutput.strip().splitLines():
        if libFile.len > 0:
          let debugPath = libFile & ".debug"
          let (debugOut, debugCode) = gorgeEx(&"objcopy --only-keep-debug {libFile} {debugPath}")
          if debugCode != 0:
            echo &"    WARNING: objcopy failed for {libFile.extractFilename}: {debugOut}"

    echo "  Stripping libraries..."
    let (output, code) = gorgeEx(&"find {libDir} -maxdepth 1 -name '*.a' -exec strip --strip-unneeded {{}} \\;")
    if code != 0:
      echo &"  WARNING: Strip failed: {output}"

  else:
    # Windows or other: skip stripping
    echo "  Skipping strip on this platform"

proc reportMLLibrarySizes(buildPath: string): int =
  ## Report ML library sizes and return total size in MB
  echo ""
  echo "ML Library Size Report:"
  echo "======================="

  let libDir = buildPath / "lib"
  if not dirExists(libDir):
    echo "  ERROR: lib directory not found"
    return 0

  var totalSize = 0
  var sizesByCategory: seq[(string, int)] = @[]

  # Use find command since walkFiles is not available in NimScript
  let (findOutput, findCode) = gorgeEx(&"find {libDir} -maxdepth 1 -name '*.a'")
  if findCode == 0:
    for libFile in findOutput.strip().splitLines():
      if libFile.len == 0:
        continue

      when defined(macosx):
        let (szOut, szCode) = gorgeEx(&"stat -f%z {libFile}")
      else:
        let (szOut, szCode) = gorgeEx(&"stat -c%s {libFile}")

      if szCode == 0:
        let sizeBytes = parseInt(szOut.strip())
        totalSize += sizeBytes

        # Categorize by library type
        let name = libFile.extractFilename
        let category =
          if name.startsWith("libopencv_"): "OpenCV"
          elif name.startsWith("libonnx"): "ONNX Runtime"
          elif name.startsWith("libabsl"): "Abseil"
          elif name == "libfacedetection.a": "libfacedetection"
          elif name.startsWith("libprotobuf"): "Protocol Buffers"
          elif name.startsWith("libre2"): "RE2"
          elif name.startsWith("libnsync"): "nsync"
          else: "Other"

        sizesByCategory.add((category, sizeBytes))

  # Aggregate by category
  var categoryTotals = initTable[string, int]()
  for (cat, size) in sizesByCategory:
    categoryTotals[cat] = categoryTotals.getOrDefault(cat, 0) + size

  for cat, size in categoryTotals.pairs:
    let sizeMB = size.float / (1024.0 * 1024.0)
    echo &"  {cat:20s}: {sizeMB:6.1f} MB"

  echo "======================="
  let totalMB = totalSize div (1024 * 1024)
  echo &"  Total ML libraries: {totalMB} MB"

  return totalMB

proc validateMLLibrarySize(sizeMB: int, softLimit: int = 50, hardLimit: int = 100) =
  ## Validate ML library size against soft/hard limits
  ## Per CONTEXT.md:
  ## - Soft limit (50MB): warning + interactive prompt (skip prompt in CI)
  ## - Hard limit (100MB): warning only (no build failure)
  if sizeMB > hardLimit:
    echo ""
    echo &"WARNING: ML libraries exceed {hardLimit}MB hard limit ({sizeMB}MB)"
    echo "This exceeds the size constraint from Phase 1."
    echo ""
    echo "Possible fixes:"
    echo "  1. Verify OpenCV modules are disabled (DBUILD_opencv_*=OFF)"
    echo "  2. Verify MinSizeRel build type is being used"
    echo "  3. Check that stripping was successful"
    # NOTE: No quit(1) here - per CONTEXT.md, hard limit is warning only
  elif sizeMB > softLimit:
    echo ""
    echo &"WARNING: ML libraries exceed {softLimit}MB soft limit ({sizeMB}MB)"
    echo "Consider additional optimization to meet target."

    # Interactive prompt unless in CI environment
    if not existsEnv("CI"):
      echo ""
      echo "Continue with build? [Y/n]: "
      # In nimscript, we can't actually read stdin, so just continue
      # The warning is the important part; the prompt is aspirational
      echo "(Continuing automatically - interactive prompts not supported in nimscript)"

proc shouldRebuild(package: Package, buildPath: string): bool =
  # Check if cache metadata exists and matches source SHA
  let cacheFile = buildPath / ".cache" / (package.name & ".json")
  if not fileExists(cacheFile):
    return true

  try:
    let cacheData = readFile(cacheFile)
    return not cacheData.contains(package.sha256)
  except:
    return true

proc writeCacheMetadata(package: Package, buildPath: string) =
  # Write cache metadata with SHA256 hash
  mkDir(buildPath / ".cache")
  let cacheFile = buildPath / ".cache" / (package.name & ".json")
  let cacheData = &"""{{
  "name": "{package.name}",
  "version": "{package.sourceUrl.split("/")[^1]}",
  "sha256": "{package.sha256}"
}}"""
  writeFile(cacheFile, cacheData)

task makeml, "Build ML libraries from source":
  echo "Building ML libraries (libfacedetection, OpenCV)..."
  echo "ONNX Runtime: run nimble fetchort (prebuilt, pinned)"
  echo ""

  # Check dependencies first
  checkMLDependencies()

  # Setup ccache for native builds
  setupCcacheDir(crossWindows=false)

  let buildPath = absolutePath("build")
  let packages = setupMLPackages()

  # Create directories
  mkDir("ml_sources")
  mkDir(buildPath / ".cache")

  var buildCount = 0
  var cacheCount = 0

  withDir "ml_sources":
    for i, package in packages:
      echo &"[{i+1}/{packages.len}] Building {package.name}..."

      # Check if rebuild needed
      if not shouldRebuild(package, buildPath) and fileExists(buildPath / "lib" / ("lib" & package.name & ".a")):
        echo &"  [{package.name}] Using cached build"
        cacheCount += 1
        continue

      # Download source if needed
      if not fileExists(package.location):
        echo &"  [{package.name}] Downloading source..."
        if package.mirrorUrl != "":
          exec &"curl -O -L {package.mirrorUrl}"
        else:
          exec &"curl -O -L {package.sourceUrl}"
        # Use absolute path because gorgeEx behavior with withDir varies by platform
        checkHash(package, absolutePath(package.location))

      # Extract tarball if needed
      var tarArgs = "xf"
      if package.location.endsWith("bz2"):
        tarArgs = "xjf"

      if not dirExists(package.name):
        echo &"  [{package.name}] Extracting..."
        exec &"tar {tarArgs} {package.location} && mv {package.dirName} {package.name}"

      # Build
      echo &"  [{package.name}] Configuring..."
      withDir package.name:
        if package.buildSystem == "cmake":
          echo &"  [{package.name}] Building..."
          cmakeBuild(package, buildPath, crossWindows=false)
        else:
          echo &"ERROR: Unknown build system: {package.buildSystem}"
          quit(1)

      echo &"  [{package.name}] Installing..."
      writeCacheMetadata(package, buildPath)
      buildCount += 1

  echo ""
  if buildCount > 0:
    echo &"ML libraries built successfully ({buildCount} built, {cacheCount} cached)"
  else:
    echo "All ML libraries up to date (using cached builds)"

  # Strip debug symbols from all ML libraries (creates .dSYM/.debug files first)
  stripMLLibraries(buildPath)

  # Validate ML library sizes
  let totalSizeMB = reportMLLibrarySizes(buildPath)
  validateMLLibrarySize(totalSizeMB)

  # Print ccache statistics
  printCcacheStats()

task fetchort, "Download pinned official ONNX Runtime binaries into build/":
  let asset = ortAssetForHost()
  if asset == "":
    echo "ONNX Runtime has no official build for this platform (Intel macOS or non-x86_64 Linux); honeyclip will use the libfacedetection CPU fallback"
    return
  var expected = ""
  for a in OrtAssets:
    if a[0] == asset:
      expected = a[2]
  let url = &"https://github.com/microsoft/onnxruntime/releases/download/v{OrtVersion}/{asset}"
  mkDir("build/ort")
  let archive = "build/ort/" & asset
  if fileExists(archive) and getFileHash(archive) != expected:
    echo "Cached archive hash differs from the pin; deleting it"
    rmFile(archive)
  if fileExists(archive):
    echo &"Using cached {asset} (hash verified)"
  else:
    echo &"Downloading {url}"
    exec &"curl -sS -L --fail -o {archive} {url}"
    let got = getFileHash(archive)
    if got != expected:
      rmFile(archive)
      echo &"sha256 mismatch for {asset}!\nExpected: {expected}\nGot:      {got}"
      quit(1)
    echo "sha256 verified"
  let xdir = "build/ort/x"
  if dirExists(xdir):
    rmDir(xdir)
  mkDir(xdir)
  if asset.endsWith(".zip"):
    exec &"unzip -q {archive} -d {xdir}"
  else:
    exec &"tar xzf {archive} -C {xdir}"
  var topDir = ""
  for d in listDirs(xdir):
    topDir = d
  if topDir == "":
    echo "ERROR: archive extracted to nothing"
    quit(1)
  mkDir("build/lib/ort")
  mkDir("build/include/onnxruntime")
  when defined(windows):
    for n in ["onnxruntime.dll", "onnxruntime_providers_shared.dll", "onnxruntime_providers_cuda.dll"]:
      if fileExists(topDir / "lib" / n):
        cpFile(topDir / "lib" / n, "build/lib/ort" / n)
  elif defined(macosx):
    exec &"cp -P {topDir}/lib/libonnxruntime*.dylib build/lib/ort/"
  else:
    exec &"cp -P {topDir}/lib/libonnxruntime.so* build/lib/ort/"
    exec &"sh -c 'cp -P {topDir}/lib/libonnxruntime_providers_*.so build/lib/ort/ 2>/dev/null || true'"
  for h in listFiles(topDir / "include"):
    if h.endsWith(".h"):
      cpFile(h, "build/include/onnxruntime" / h.extractFilename)
  writeFile("build/lib/ort/VERSION", &"{OrtVersion} {asset}\n")
  rmDir(xdir)
  echo &"ONNX Runtime {OrtVersion} ready in build/lib/ort (headers in build/include/onnxruntime)"
  echo "Rebuild with nimble make to pick up -d:enable_ort"

task makeff, "Build FFmpeg from source":
  setupDeps()
  let buildPath = absolutePath("build")
  # Set PKG_CONFIG_PATH to include both standard and architecture-specific paths
  var pkgConfigPaths = @[buildPath / "lib/pkgconfig"]
  when defined(linux):
    when defined(arm64):
      pkgConfigPaths.add(buildPath / "lib/aarch64-linux-gnu/pkgconfig")
    else:
      pkgConfigPaths.add(buildPath / "lib/x86_64-linux-gnu/pkgconfig")
    pkgConfigPaths.add(buildPath / "lib64/pkgconfig")
    # Add common cmake install paths for pkg-config files
    pkgConfigPaths.add(buildPath / "lib/cmake")
    pkgConfigPaths.add(buildPath / "share/pkgconfig")
  putEnv("PKG_CONFIG_PATH", pkgConfigPaths.join(":"))

  ffmpegSetup(crossWindows=false)
  if getEnv("HONEYCLIP_FF_DEPS_ONLY") == "1":
    echo "HONEYCLIP_FF_DEPS_ONLY=1: dependency packages built; FFmpeg not configured or built."
    return

  let packages = setupPackages(enableWhisper=enableWhisper)

  withDir "ffmpeg_sources/ffmpeg":
    when defined(windows):
      let mingwBin = toUnixPath(getHomeDir()) & ".choosenim/toolchains/mingw64/bin"
      let bp = toUnixPath(buildPath)
      # Flatten common flags to single line for bash -c wrapping
      let commonFlags = setupCommonFlags(packages).replace(" \\\n", " ").replace("\n", " ").strip()
      # Add NASM to PATH (Chocolatey installs to /c/Program Files/NASM/)
      let nasmPath = "/c/Program Files/NASM"
      let ffConfigureCmd = bashExe & " -c 'export PATH=\"" & mingwBin & ":" & nasmPath & ":$PATH\" && " &
        "CC=\"" & mingwBin & "/gcc.exe\" CXX=\"" & mingwBin & "/g++.exe\" " &
        "./configure --prefix=\"" & bp & "\" " &
        "--pkg-config-flags=\"--static\" " &
        "--extra-cflags=\"-I" & bp & "/include\" " &
        "--extra-ldflags=\"-L" & bp & "/lib\" " &
        "--extra-libs=\"-lpthread -lm\" " &
        "--disable-x86asm " &
        # The x86 inline asm left on by --disable-x86asm breaks libswscale with
        # MinGW GCC 11.1: every scaled or chroma-resampled frame (scale,
        # yuv444p/rgb -> yuv420p) comes out as garbage under the MMXEXT path
        # (ffmpeg -cpuflags mmx is correct, mmx+mmxext is not). Phase 30-01.
        "--disable-inline-asm " &
        commonFlags & "'"
      try:
        echo "RUN: ", ffConfigureCmd
        exec ffConfigureCmd
      except OSError:
        exec bashExe & " -c 'cat ./ffbuild/config.log'"
        quit(1)
    else:
      try:
        exec &"""./configure --prefix="{buildPath}" \
          --pkg-config-flags="--static" \
          --extra-cflags="-I{buildPath}/include" \
          --extra-ldflags="-L{buildPath}/lib" \
          --extra-libs="-lpthread -lm" \""" & "\n" & setupCommonFlags(packages)
      except OSError:
        exec "cat ./ffbuild/config.log"
        quit(1)
    makeInstall()

task makeffwin, "Build FFmpeg for Windows cross-compilation":
  setupDeps()
  let buildPath = absolutePath("build")
  putEnv("PKG_CONFIG_PATH", buildPath / "lib/pkgconfig")

  ffmpegSetup(crossWindows=true)
  if getEnv("HONEYCLIP_FF_DEPS_ONLY") == "1":
    echo "HONEYCLIP_FF_DEPS_ONLY=1: dependency packages built; FFmpeg not configured or built."
    return

  let packages = setupPackages(enableWhisper=enableWhisper, crossWindows=true)

  # Configure and build FFmpeg with MinGW
  withDir "ffmpeg_sources/ffmpeg":
    exec (&"""CC=x86_64-w64-mingw32-gcc-posix CXX=x86_64-w64-mingw32-g++-posix AR=x86_64-w64-mingw32-ar STRIP=x86_64-w64-mingw32-strip RANLIB=x86_64-w64-mingw32-ranlib PKG_CONFIG_PATH="{buildPath}/lib/pkgconfig" ./configure --prefix="{buildPath}" \
      --pkg-config-flags="--static" \
      --extra-cflags="-I{buildPath}/include" \
      --extra-ldflags="-L{buildPath}/lib" \
      --extra-libs="-lpthread -lm -lstdc++" \
      --arch=x86_64 \
      --target-os=mingw32 \
      --cross-prefix=x86_64-w64-mingw32- \
      --enable-cross-compile \""" & "\n" & setupCommonFlags(packages))
    makeInstall()

task makemlwin, "Build ML libraries for Windows cross-compilation":
  echo "Building ML libraries for Windows (libfacedetection, OpenCV)..."
  echo "ONNX Runtime: run nimble fetchort (prebuilt, pinned)"
  echo ""

  # Check dependencies first
  setupDeps()
  checkMLDependencies()

  # Check for MinGW toolchain
  let (mingwCheck, mingwCode) = gorgeEx("command -v x86_64-w64-mingw32-gcc-posix")
  if mingwCode != 0:
    echo "ERROR: MinGW-w64 toolchain not found"
    echo "Install with:"
    when defined(macosx):
      echo "  brew install mingw-w64"
    elif defined(linux):
      echo "  Ubuntu/Debian: sudo apt install mingw-w64"
      echo "  Fedora: sudo dnf install mingw64-gcc mingw64-gcc-c++"
      echo "  Arch: sudo pacman -S mingw-w64-gcc"
    quit(1)

  # Setup ccache for cross-compilation builds
  setupCcacheDir(crossWindows=true)

  let buildPath = absolutePath("build")

  # Set PKG_CONFIG_PATH for cross-compilation
  putEnv("PKG_CONFIG_PATH", buildPath / "lib/pkgconfig")

  # Note: ONNX Runtime requires Windows SDK headers for DirectML support
  # For now, only build libfacedetection and OpenCV for cross-compilation
  let packages = @[libfacedetection, opencv]

  # Create directories
  mkDir("ml_sources")
  mkDir(buildPath / ".cache")

  var buildCount = 0
  var cacheCount = 0

  withDir "ml_sources":
    for i, package in packages:
      echo &"[{i+1}/{packages.len}] Building {package.name} for Windows..."

      # Check if rebuild needed
      if not shouldRebuild(package, buildPath) and fileExists(buildPath / "lib" / ("lib" & package.name & ".a")):
        echo &"  [{package.name}] Using cached build"
        cacheCount += 1
        continue

      # Download source if needed
      if not fileExists(package.location):
        echo &"  [{package.name}] Downloading source..."
        if package.mirrorUrl != "":
          exec &"curl -O -L {package.mirrorUrl}"
        else:
          exec &"curl -O -L {package.sourceUrl}"
        # Use absolute path because gorgeEx behavior with withDir varies by platform
        checkHash(package, absolutePath(package.location))

      # Extract tarball if needed
      var tarArgs = "xf"
      if package.location.endsWith("bz2"):
        tarArgs = "xjf"

      if not dirExists(package.name):
        echo &"  [{package.name}] Extracting..."
        exec &"tar {tarArgs} {package.location} && mv {package.dirName} {package.name}"

      # Build
      echo &"  [{package.name}] Configuring for Windows cross-compilation..."
      withDir package.name:
        if package.buildSystem == "cmake":
          echo &"  [{package.name}] Building..."
          cmakeBuild(package, buildPath, crossWindows=true)
        else:
          echo &"ERROR: Unknown build system: {package.buildSystem}"
          quit(1)

      echo &"  [{package.name}] Installing..."
      writeCacheMetadata(package, buildPath)
      buildCount += 1

  echo ""
  if buildCount > 0:
    echo &"ML libraries built successfully for Windows ({buildCount} built, {cacheCount} cached)"
  else:
    echo "All ML libraries up to date (using cached builds)"

  echo ""
  echo "NOTE: ONNX Runtime cross-compilation requires Windows SDK headers"
  echo "      Only libfacedetection and OpenCV are built for Windows cross-compilation"

  # Print ccache statistics
  printCcacheStats()

task windows, "Cross-compile to Windows (requires mingw-w64)":
  echo "Cross-compiling for Windows (64-bit)..."

  if not dirExists("build"):
    echo "FFmpeg for Windows not found. Run 'nimble makeffwin' first."
  else:
    # -d:sslVersion=3-x64: load libssl-3-x64.dll / libcrypto-3-x64.dll (OpenSSL 3).
    # Ship those two DLLs and a cacert.pem beside honeyclip.exe.
    exec "nim c -d:danger " & flags & " -d:sslVersion=3-x64 --os:windows --cpu:amd64 --cc:gcc " &
         "--gcc.exe:x86_64-w64-mingw32-gcc-posix " &
         "--gcc.linkerexe:x86_64-w64-mingw32-gcc-posix " &
         "--passL:-lbcrypt " & # Add Windows Bcrypt library
         "--passL:-lstdc++ " & # Add C++ standard library
         "--passL:-static " &
         "--out:honeyclip.exe src/main.nim"

    # Strip the Windows binary
    exec "x86_64-w64-mingw32-strip -s honeyclip.exe"
    copyCaptionFont()
    # ffmpeg-hc.exe is installed stripped (STRIP=x86_64-w64-mingw32-strip).
    # Its MinGW runtime DLLs are collected by build.yml's Windows job.
    copyBrandFfmpeg(windowsTarget = true)

task zshcomplete, "Generate zsh completions":
  echo "#compdef honeyclip"
  echo ""
  echo "_honeyclip() {"
  echo "  local -a subcommands"
  echo "  subcommands=("
  for (command, help) in commands:
    if help != "":
      echo "    '" & command & ":" & help.replace("'", "'\\''") & "'"
    else:
      echo "    '" & command & "'"
  echo "  )"
  echo ""
  echo "  _describe 'command' subcommands"
  echo "}"
  echo ""
  echo "_honeyclip \"$@\""
