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
import ../util/exe
import ../util/videocodec
import ./templates
import ./discover

type
  Problem* = tuple[field, msg: string]

  ValidateCtx* = object
    whisperFilter*: bool
    whisperModel*: string
    ffmpeg*: string          ## ffmpegBin(); "" when none can be found (WR-06)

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

proc defaultValidateCtx*(): ValidateCtx =
  ValidateCtx(whisperFilter: avfilter_get_by_name("whisper") != nil,
              whisperModel: findWhisperModel(), ffmpeg: ffmpegBin())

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

proc hasBrandSteps(b: BrandConfig): bool =
  b.watermark.enabled or b.introOutro.introPath != "" or
    b.introOutro.outroPath != "" or b.captionStyle.enabled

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

  # Captions, watermark and intro/outro all run an external ffmpeg. Without one
  # every file would be edited first and then fail, so refuse up front (WR-06).
  if hasBrandSteps(b) and ctx.ffmpeg == "":
    r.problems.add(("brand", "captions/watermark/intro/outro need ffmpeg, and none was " &
      "found beside honeyclip or on PATH (set HONEYCLIP_FFMPEG)"))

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
    inputRoot, outputDir: string): seq[Problem] =
  ## Refuses an output that would overwrite its own input, and two inputs that
  ## would write the same output (CR-01): parallel workers would race on one
  ## file and its brand temps, and the second result would clobber the first.
  result = @[]
  var seen = initTable[string, string]()
  var badExts: seq[string]
  for f in files:
    let planned = plannedOutput(f, inputRoot, outputDir, tmpl.outputSuffix, tmpl.outputFormat)
    if samePath(planned, f):
      result.add(("outputSuffix", "output would overwrite the input " & f))
    if hasBrandSteps(tmpl.brand) and not isNleKind(tmpl.outputFormat) and
        not brandContainerOk(planned):
      # Reported once per extension, naming the first input (WR-13).
      let ext = splitFile(planned).ext.toLowerAscii()
      if ext notin badExts:
        badExts.add ext
        result.add(("outputFormat", "brand steps cannot write '" & ext & "' files (" & f &
          "); set outputFormat to mp4, mov, mkv, m4v, ts, avi or webm"))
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
