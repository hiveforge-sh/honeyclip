## Up-front batch template validation (D-11). Every problem is listed by field
## and the editor's own parsers are reused so batch and editor cannot drift.
import std/[os, strutils, tables]
import ../log
import ../ffmpeg
import ../exportkinds
import ../util/editparse
import ../util/fun
import ../analyze/presets
import ../palet/lexer
import ../palet/edit
import ../brand/styles
import ../render/fontname
import ../render/bundledfont
import ../util/videocodec
import ../util/exe
import ./exec
import ./templates
import ./discover

type
  Problem* = tuple[field, msg: string]

  BrandCaps* = object
    ## The brand components present in this build, by name (BRAND-07). The
    ## in-process libraries are the proxy for ffmpeg-hc, which is built from
    ## the same tree.
    filters*, decoders*, encoders*: seq[string]

  BrandNeed* = tuple[field, kind, name, ext: string]
    ## kind is "filter", "decoder" or "encoder"; ext names the logo or output
    ## extension the message talks about ("" for filters).

  ValidateCtx* = object
    whisperFilter*: bool
    whisperModel*: string
    caps*: BrandCaps         ## probeBrandCaps() (BRAND-07)
    bundledFontErr*: string  ## bundledFontPath().err; "" when the font is usable (D-04)
    brandBin*: string        ## bundledFfmpegBin(); "" when no ffmpeg-hc is found (D-02)
    brandOverride*: string   ## HONEYCLIP_BRAND_FFMPEG; "" when unset
    brandProbed*: bool       ## brandBin was run to list what it has (WR-01)
    brandBinCaps*: BrandCaps ## the brand names brandBin lists; valid when brandProbed
    brandBinErr*: string     ## why brandBin could not be probed; "" when it ran

  ValidationReport* = object
    problems*: seq[Problem]
    warnings*, notices*: seq[string]

const
  WatermarkPositions = ["top-left", "top-right", "bottom-left", "bottom-right", "center"]
  CaptionPositions = ["bottom", "center", "top"]

template tryEditor(r: var ValidationReport, fld: string, body: untyped) =
  errorRaises = true
  try:
    body
  except CatchableError as e:
    r.problems.add((fld, e.msg))
  finally:
    errorRaises = false

const
  BrandFilterNames* = ["overlay", "format", "scale", "colorchannelmixer", "pad", "setsar",
                       "fps", "concat", "aresample", "aformat", "anullsrc", "ass"]
  BrandDecoderNames* = ["png", "mjpeg"]
  BrandEncoderNames* = ["libx264", "aac", "libvpx-vp9", "libopus"]
  WatermarkFilters = ["overlay", "format", "scale"]
  JoinFilters = ["scale", "pad", "setsar", "fps", "format", "concat", "aresample",
                 "aformat", "anullsrc"]

proc allBrandCaps*(): BrandCaps =
  ## Every probed name present: the default for callers with no probe.
  BrandCaps(filters: @BrandFilterNames, decoders: @BrandDecoderNames,
            encoders: @BrandEncoderNames)

proc probeBrandCaps*(): BrandCaps =
  for n in BrandFilterNames:
    if avfilter_get_by_name(n.cstring) != nil: result.filters.add n
  for n in BrandDecoderNames:
    if avcodec_find_decoder_by_name(n.cstring) != nil: result.decoders.add n
  for n in BrandEncoderNames:
    if avcodec_find_encoder_by_name(n.cstring) != nil: result.encoders.add n

proc has(c: BrandCaps, kind, name: string): bool =
  case kind
  of "filter": name in c.filters
  of "decoder": name in c.decoders
  else: name in c.encoders

proc parseFilterList*(output: string): seq[string] =
  ## Filter names from `ffmpeg -filters`: rows look like
  ## " TSC overlay   VV->V   description" (FFmpeg 8 prints two flag columns,
  ## " TS overlay ..."). Legend lines have no "->".
  for line in output.splitLines():
    let f = line.splitWhitespace()
    if f.len >= 3 and f[0].len in 2..3 and "->" in f[2]:
      var flags = true
      for ch in f[0]:
        if ch notin {'T', 'S', 'C', '.'}: flags = false
      if flags: result.add f[1]

proc parseCodecList*(output: string): seq[string] =
  ## Codec names from `ffmpeg -encoders` or `-decoders`: rows look like
  ## " V....D libx264   libx264 H.264 ..." (a 6-char flag column). Legend
  ## lines (" V..... = Video") and the "------" rule are skipped.
  for line in output.splitLines():
    let f = line.splitWhitespace()
    if f.len >= 2 and f[0].len == 6 and f[1] != "=":
      var flags = true
      for ch in f[0]:
        if ch notin {'V', 'A', 'S', 'D', 'T', 'F', 'X', 'B', '.'}: flags = false
      if flags: result.add f[1]

const BrandProbeTimeoutMs* = 15_000

proc hasBrandSteps(b: BrandConfig): bool =
  b.watermark.enabled or b.introOutro.introPath != "" or
    b.introOutro.outroPath != "" or b.captionStyle.enabled

proc wantsBrandBin(tmpl: BatchTemplate): bool =
  ## The brand passes will run brandBin: brand steps on, video output.
  hasBrandSteps(tmpl.brand) and not isNleKind(tmpl.outputFormat)

proc probeBrandBin*(exe: string): tuple[caps: BrandCaps, err: string] =
  ## Runs the ffmpeg the brand steps will use (ffmpeg-hc or the override) and
  ## keeps the brand filters, encoders and decoders it lists (WR-01, WR-03).
  ## Argv list, no shell, short timeout per list (T-30-16). A binary that
  ## cannot start (missing DLLs, wrong platform, stale) fails at the first
  ## list, before any file is edited.
  for (opt, names) in [("-filters", @BrandFilterNames),
                       ("-encoders", @BrandEncoderNames),
                       ("-decoders", @BrandDecoderNames)]:
    let (output, code) = runCaptured(exe, @["-hide_banner", opt],
                                     timeoutMs = BrandProbeTimeoutMs)
    if code == TimedOutCode and output.endsWith(" and was stopped"):
      # IN-02: say it timed out, not "exit 124".
      return (BrandCaps(), opt & " timed out after " &
        timeoutText(BrandProbeTimeoutMs) & " and was stopped")
    if code != 0:
      return (BrandCaps(), "could not run " & opt & ": " & failureText(output, code))
    let listed = if opt == "-filters": parseFilterList(output) else: parseCodecList(output)
    if listed.len == 0:
      return (BrandCaps(), exe & " " & opt & " listed nothing")
    for n in names:
      if n in listed:
        case opt
        of "-filters": result.caps.filters.add n
        of "-encoders": result.caps.encoders.add n
        else: result.caps.decoders.add n

proc defaultValidateCtx*(tmpl: BatchTemplate): ValidateCtx =
  ## The real build: in-process caps, the bundled font and the brand ffmpeg.
  ## The brand ffmpeg is run once, and only when `tmpl` has brand steps that
  ## will use it.
  result = ValidateCtx(whisperFilter: avfilter_get_by_name("whisper") != nil,
              whisperModel: findWhisperModel(), caps: probeBrandCaps(),
              bundledFontErr: bundledFontPath().err,
              brandBin: bundledFfmpegBin(),
              brandOverride: getEnv("HONEYCLIP_BRAND_FFMPEG"))
  if result.brandBin != "" and wantsBrandBin(tmpl):
    result.brandProbed = true
    let probe = probeBrandBin(result.brandBin)
    result.brandBinCaps = probe.caps
    result.brandBinErr = probe.err

proc brandBinLabel(ctx: ValidateCtx): string =
  if ctx.brandOverride != "": "HONEYCLIP_BRAND_FFMPEG (" & ctx.brandBin & ")"
  else: "ffmpeg-hc (" & ctx.brandBin & ")"

proc brandCaps*(ctx: ValidateCtx): BrandCaps =
  ## What the brand passes can use: the probed brand ffmpeg's filters,
  ## encoders and decoders when it was run (an override may be any ffmpeg,
  ## WR-03), else the in-process build (the proxy for ffmpeg-hc, built from
  ## the same tree).
  if ctx.brandProbed and ctx.brandBinErr == "": ctx.brandBinCaps
  else: ctx.caps

proc needsWhisper*(tmpl: BatchTemplate): bool =
  tmpl.brand.captionStyle.enabled or
    (tmpl.engage.strip() != "" and not tmpl.noTranscript)

proc headName(text: string, e: Expr): string =
  let s = text[e.`from` ..< e.to]
  let i = s.find(':')
  if i >= 0: s[0 ..< i] else: s

proc checkHeads(e: Expr, text: string, r: var ValidationReport) =
  case e.kind
  of ExprList:
    if e.elements.len > 0 and e.elements[0].kind == ExprSym:
      let n = headName(text, e.elements[0])
      if n != "=" and n != "" and n notin EditFunctionNames:
        r.problems.add(("edit", "unknown function '" & n & "'"))
    for i, el in e.elements:
      if el.kind == ExprList: checkHeads(el, text, r)
  of ExprSym:
    discard
  of ExprNum:
    discard

proc validateEdit(tmpl: BatchTemplate, r: var ValidationReport) =
  let text = tmpl.edit.strip()
  if text == "": return
  var depth = 0
  for c in text:
    if c in {'(', '[', '{'}: inc depth
    elif c in {')', ']', '}'}: dec depth
  if depth != 0:
    r.problems.add(("edit", "unbalanced parentheses in '" & text & "'"))
    return
  tryEditor(r, "edit"):
    var lx = initLexer("--edit", text)
    var ps = initParser(lx)
    let exprs = ps.parse()
    for e in exprs:
      if e.kind == ExprSym:
        let n = headName(text, e)
        if n notin EditFunctionNames:
          r.problems.add(("edit", "unknown function '" & n & "'"))
      else:
        checkHeads(e, text, r)

proc validateEditorFields(tmpl: BatchTemplate, r: var ValidationReport) =
  validateEdit(tmpl, r)
  if tmpl.margin.strip() != "":
    tryEditor(r, "margin"):
      discard parseMargin(tmpl.margin)
  if tmpl.whenSilent.strip() != "":
    tryEditor(r, "whenSilent"):
      discard parseActions(normaliseAction(tmpl.whenSilent).val)
  if tmpl.whenNormal.strip() != "":
    tryEditor(r, "whenNormal"):
      discard parseActions(normaliseAction(tmpl.whenNormal).val)
  let eng = tmpl.engage.strip()
  if tmpl.engage != "" and eng == "":
    r.problems.add(("engage", "value is empty"))
  elif eng != "":
    tryEditor(r, "engage"):
      discard parseEngageValue(eng)

  let fmt = tmpl.outputFormat.strip().toLowerAscii()
  if fmt != "" and fmt != "default":
    if isMultiFileKind(fmt):
      r.problems.add(("outputFormat", "'" & tmpl.outputFormat.strip() &
        "' writes several files; batch needs one output per input (use a video container or an NLE export)"))
    elif not isNleKind(fmt) and not isVideoContainer(fmt):
      r.problems.add(("outputFormat", "unknown format '" & tmpl.outputFormat.strip() & "'"))

  for n in legacyNotices(tmpl):
    r.notices.add(n)

proc checkFile(r: var ValidationReport, field, path: string) =
  if path != "" and not fileExists(path):
    r.problems.add((field, "file not found: " & path))

proc isHexColor(s: string): bool =
  if s.len != 7 or s[0] != '#': return false
  for c in s[1 .. ^1]:
    if c notin HexDigits: return false
  true

proc brandNeeds*(tmpl: BatchTemplate): seq[BrandNeed] =
  ## What the enabled brand steps need from the build (Research Q4), in step
  ## order: watermark, join, captions, then the encoders.
  let b = tmpl.brand
  if not hasBrandSteps(b): return
  if b.watermark.enabled:
    for f in WatermarkFilters: result.add ("brand.watermark", "filter", f, "")
    if b.watermark.opacity < 1.0:
      result.add ("brand.watermark", "filter", "colorchannelmixer", "")
    let ext = splitFile(b.watermark.imagePath).ext.toLowerAscii()
    case ext
    of ".png": result.add ("brand.watermark.imagePath", "decoder", "png", ext)
    of ".jpg", ".jpeg": result.add ("brand.watermark.imagePath", "decoder", "mjpeg", ext)
    else: discard
  if b.introOutro.introPath != "" or b.introOutro.outroPath != "":
    for f in JoinFilters: result.add ("brand.introOutro", "filter", f, "")
  if b.captionStyle.enabled:
    result.add ("brand.captionStyle", "filter", "ass", "")
  let fmt = normContainer(tmpl.outputFormat)   # ".webm" is "webm" (IN-01)
  if fmt == "webm":
    result.add ("outputFormat", "encoder", "libvpx-vp9", ".webm")
    result.add ("outputFormat", "encoder", "libopus", ".webm")
  else:
    let ext = if fmt == "" or fmt == "default": "video" else: "." & fmt
    result.add ("brand", "encoder", "libx264", ext)
    result.add ("brand", "encoder", "aac", ext)

proc needMessage(n: BrandNeed): string =
  case n.kind
  of "filter": "this build lacks the '" & n.name & "' filter (rebuild with nimble makeff)"
  of "decoder": "this build cannot read " & n.ext & " logos: no " & n.name &
                " decoder (rebuild with nimble makeff)"
  else: "this build lacks the " & n.name & " encoder needed for " & n.ext &
        " output (rebuild with nimble makeff)"

proc binNeedMessage(n: BrandNeed, ctx: ValidateCtx): string =
  ## A need the probed brand ffmpeg lacks, naming that binary.
  let fix = if ctx.brandOverride != "":
              " (point HONEYCLIP_BRAND_FFMPEG at a fuller ffmpeg, or unset it)"
            else: " (rebuild with nimble makeff, then nimble make)"
  let who = brandBinLabel(ctx)
  case n.kind
  of "filter": who & " lacks the '" & n.name & "' filter" & fix
  of "decoder": who & " cannot read " & n.ext & " logos: no " & n.name & " decoder" & fix
  else: who & " lacks the " & n.name & " encoder needed for " & n.ext & " output" & fix

proc neededFilters*(tmpl: BatchTemplate): seq[string] =
  ## The filter names brandNeeds asks for, deduplicated, in need order.
  for n in brandNeeds(tmpl):
    if n.kind == "filter" and n.name notin result: result.add n.name

proc validateBrand(tmpl: BatchTemplate, ctx: ValidateCtx, r: var ValidationReport) =
  let b = tmpl.brand
  if b.watermark.enabled:
    if b.watermark.imagePath == "":
      r.problems.add(("brand.watermark.imagePath", "required when enabled"))
    else:
      checkFile(r, "brand.watermark.imagePath", b.watermark.imagePath)
    if b.watermark.position notin WatermarkPositions:
      r.problems.add(("brand.watermark.position", "'" & b.watermark.position &
        "' is not valid (use " & WatermarkPositions.join(", ") & ")"))
    if not (b.watermark.opacity > 0.0 and b.watermark.opacity <= 1.0):
      r.problems.add(("brand.watermark.opacity", "must be above 0 and at most 1"))
    if not (b.watermark.scale > 0.0 and b.watermark.scale <= 1.0):
      r.problems.add(("brand.watermark.scale", "must be above 0 and at most 1"))
  checkFile(r, "brand.introOutro.introPath", b.introOutro.introPath)
  checkFile(r, "brand.introOutro.outroPath", b.introOutro.outroPath)

  let c = b.captionStyle
  if c.enabled:
    if c.preset != "" and not isKnownCaptionPreset(c.preset):
      r.problems.add(("brand.captionStyle.preset", "'" & c.preset &
        "' is not valid (use " & CaptionPresetNames.join(", ") & ")"))
    if c.color != "" and not isHexColor(c.color):
      r.problems.add(("brand.captionStyle.color", "'" & c.color & "' must look like #RRGGBB"))
    if c.position != "" and c.position notin CaptionPositions:
      r.problems.add(("brand.captionStyle.position", "'" & c.position &
        "' is not valid (use " & CaptionPositions.join(", ") & ")"))
    if c.fontSize < 0:
      r.problems.add(("brand.captionStyle.fontSize", "must not be negative"))
    checkFile(r, "brand.captionStyle.fontPath", c.fontPath)
    if c.fontPath != "" and fileExists(c.fontPath) and fontFamilyName(c.fontPath) == "":
      r.problems.add(("brand.captionStyle.fontPath",
        "could not read a font name from " & c.fontPath & " (use a .ttf, .otf or .ttc file)"))
    if not ctx.whisperFilter:
      r.problems.add(("brand.captionStyle", "captions need the whisper filter in this build"))
    if ctx.whisperModel == "":
      r.problems.add(("brand.captionStyle", "captions need a whisper model in " &
        (getHomeDir() / ".cache" / "whisper") & " (none found)"))
  elif c.preset != "" or c.fontPath != "" or c.color != "" or c.position != "":
    r.notices.add("brand.captionStyle: captions are off without enabled = true")

  if tmpl.engage.strip() != "":
    if not tmpl.noTranscript:
      if not ctx.whisperFilter:
        r.problems.add(("engage", "the transcript needs the whisper filter in this build (or set noTranscript = true)"))
      elif ctx.whisperModel == "":
        r.problems.add(("engage", "the transcript needs a whisper model in " &
          (getHomeDir() / ".cache" / "whisper") & " (none found; or set noTranscript = true)"))
  else:
    if tmpl.noFaces:
      r.warnings.add("noFaces has no effect without engage")
    if tmpl.noTranscript:
      r.warnings.add("noTranscript has no effect without engage")

  # Refuse up front what the brand steps cannot do, one problem per missing
  # component, so no file is edited first and then fails (BRAND-07). The
  # brand passes run through ffmpeg-hc (D-02), so when it was run, its own
  # lists are the judge (WR-01); a binary that cannot run is one problem.
  if not isNleKind(tmpl.outputFormat):
    let probedOk = ctx.brandProbed and ctx.brandBinErr == ""
    let caps = brandCaps(ctx)
    var reported: seq[string]
    for n in brandNeeds(tmpl):
      let key = n.field & "|" & n.kind & "|" & n.name
      if not caps.has(n.kind, n.name) and key notin reported:
        reported.add key
        r.problems.add((n.field, if probedOk: binNeedMessage(n, ctx) else: needMessage(n)))
    if hasBrandSteps(b):
      if ctx.brandBin == "":
        r.problems.add(("brand", NoBrandFfmpegMsg))
      elif ctx.brandProbed and ctx.brandBinErr != "":
        r.problems.add(("brand", brandBinLabel(ctx) & ": " & ctx.brandBinErr))
  if c.enabled and c.fontPath == "" and ctx.bundledFontErr != "":
    r.problems.add(("brand.captionStyle.fontPath", ctx.bundledFontErr))

  if isNleKind(tmpl.outputFormat) and hasBrandSteps(b):
    r.problems.add(("outputFormat", "brand steps need a video output, but '" &
      tmpl.outputFormat.strip() & "' is an NLE export"))

proc validateOutputFields(tmpl: BatchTemplate, r: var ValidationReport) =
  let s = tmpl.outputSuffix
  if '/' in s or '\\' in s or ".." in s:
    r.problems.add(("outputSuffix", "must not contain a path separator or '..'"))

proc validateAll*(tmpl: BatchTemplate, ctx: ValidateCtx): ValidationReport =
  validateEditorFields(tmpl, result)
  validateBrand(tmpl, ctx, result)
  validateOutputFields(tmpl, result)

proc samePath(a, b: string): bool =
  let x = normalizedPath(absolutePath(a))
  let y = normalizedPath(absolutePath(b))
  when defined(windows):
    x.toLowerAscii() == y.toLowerAscii()
  else:
    x == y

proc pathKey(p: string): string =
  result = normalizedPath(absolutePath(p))
  when defined(windows):
    result = result.toLowerAscii()

proc checkOutputs*(files: seq[string], tmpl: BatchTemplate,
    inputRoot, outputDir: string, caps: BrandCaps = allBrandCaps()): seq[Problem] =
  ## Refuses an output that would overwrite its own input, and two inputs that
  ## would write the same output (CR-01): parallel workers would race on one
  ## file and its brand temps, and the second result would clobber the first.
  result = @[]
  var seen = initTable[string, string]()
  var badExts: seq[string]
  var webmReported = false
  for f in files:
    let planned = plannedOutput(f, inputRoot, outputDir, tmpl.outputSuffix, tmpl.outputFormat)
    if samePath(planned, f):
      result.add(("outputSuffix", "output would overwrite the input " & f))
    if hasBrandSteps(tmpl.brand) and not isNleKind(tmpl.outputFormat):
      let ext = splitFile(planned).ext.toLowerAscii()
      if not brandContainerOk(planned):
        # Reported once per extension, naming the first input (WR-13).
        if ext notin badExts:
          badExts.add ext
          result.add(("outputFormat", "brand steps cannot write '" & ext & "' files (" & f &
            "); set outputFormat to " & brandContainerList()))
      elif ext == ".webm" and not webmReported and
          normContainer(tmpl.outputFormat) != "webm":
        # Inputs kept as .webm (no outputFormat) need VP9 and Opus, reported
        # once; an explicit outputFormat = webm is covered by brandNeeds.
        webmReported = true
        for enc in ["libvpx-vp9", "libopus"]:
          if enc notin caps.encoders:
            result.add(("outputFormat", "this build lacks the " & enc &
              " encoder needed for .webm output (" & f & "; rebuild with nimble makeff)"))
    let k = pathKey(planned)
    if k in seen:
      result.add(("output", seen[k] & " and " & f & " would both write " & planned &
        " (rename one, or change outputFormat/outputSuffix)"))
    else:
      seen[k] = f

proc formatProblems*(r: ValidationReport): string =
  var lines: seq[string] = @[]
  for p in r.problems:
    lines.add("  " & p.field & ": " & p.msg)
  lines.join("\n")
