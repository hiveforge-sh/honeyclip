import std/[strformat, os, strutils, options]
import toml_serialization
import ../exportkinds
export options

type
  WatermarkConfig* = object
    ## Watermark overlay configuration
    enabled*: bool             ## Enable watermark overlay
    imagePath*: string         ## Path to logo PNG/image
    position*: string          ## Position: "top-left", "top-right", "bottom-left", "bottom-right", "center"
    offsetX*: int              ## Pixel offset from edge (default 10)
    offsetY*: int              ## Pixel offset from edge (default 10)
    scale*: float              ## Fraction of video width (default 0.1)
    opacity*: float            ## 0.0-1.0 transparency (default 1.0)

  IntroOutroConfig* = object
    ## Intro/outro clip configuration
    introPath*: string         ## Path to intro clip (empty = none)
    outroPath*: string         ## Path to outro clip (empty = none)

  CaptionStyleConfig* = object
    ## Caption style override configuration
    enabled*: bool             ## Captions are burned only when true (D-07)
    preset*: string           ## Preset name: "traditional", "modern", "tiktok"
    fontPath*: string          ## Custom font path override
    fontSize*: int             ## Size override (0 = use preset default)
    color*: string             ## Hex color override ("" = use preset)
    position*: string          ## Position: "bottom", "center", "top" ("" = use preset)
    outline*: Option[bool]     ## true/false forces the outline on/off; unset = preset default
    shadow*: Option[bool]      ## true/false forces the shadow on/off; unset = preset default
    backgroundBox*: Option[bool] ## true/false forces the box on/off; unset = preset default

  BrandConfig* = object
    ## Brand template configuration
    watermark*: WatermarkConfig
    introOutro*: IntroOutroConfig
    captionStyle*: CaptionStyleConfig

  PostOverride* = object
    ## Per-platform override block ([post.youtube] etc.)
    title*, description*, privacy*, tagsMode*: string
    tags*: seq[string]

  PostSection* = object
    ## Social posting metadata ([post], D-09)
    enabled*: bool
    to*: seq[string]
    title*, description*, privacy*, tagsMode*: string
    tags*: seq[string]
    youtube*, tiktok*, instagram*: PostOverride

  BatchTemplate* = object
    # Editing options (map to --edit, --margin, etc.)
    edit*: string              ## --edit expression (e.g., "audio")
    margin*: string            ## --margin duration (e.g., "0.2s")
    whenSilent*: string        ## --when-silent action (e.g., "cut")
    whenNormal*: string        ## --when-normal action (e.g., "nil")
    # Output options
    outputFormat*: string      ## video container or NLE export kind
    outputSuffix*: string      ## Suffix appended to output filename (e.g., "_edited")
    outputDir*: string         ## Output directory (empty = same as input)
    # Engagement options
    engage*: string            ## --engage value (threshold or preset name)
    # Analysis options
    noFaces*: bool             ## flag for the engage pre-step
    noTranscript*: bool        ## flag for the engage pre-step
    gpu*: string               ## batch face-detection backend: auto, cuda, coreml, cpu (GPU-04; validated in cmds/batch.nim)
    # Brand configuration
    brand*: BrandConfig        ## Brand template (watermark, intro/outro, caption style)
    # Social posting metadata (never part of toArgs)
    post*: PostSection

proc stripTomlComment(line: string): string =
  ## Remove a trailing '#' comment, ignoring '#' inside quoted strings.
  var quote = '\0'
  var i = 0
  while i < line.len:
    let c = line[i]
    if quote != '\0':
      if c == '\\' and quote == '"':
        inc i
      elif c == quote:
        quote = '\0'
    elif c == '"' or c == '\'':
      quote = c
    elif c == '#':
      return line[0 ..< i]
    inc i
  line

proc bracketDelta(line: string): int =
  ## Net change in [ ] / { } nesting on this line, ignoring quoted text.
  var quote = '\0'
  var i = 0
  while i < line.len:
    let c = line[i]
    if quote != '\0':
      if c == '\\' and quote == '"':
        inc i
      elif c == quote:
        quote = '\0'
    elif c == '"' or c == '\'':
      quote = c
    elif c == '[' or c == '{':
      inc result
    elif c == ']' or c == '}':
      dec result
    inc i

proc flattenSubtables*(text, parent: string): string =
  ## toml_serialization cannot read nested headers such as [post.youtube], so
  ## rewrite each [<parent>.<name>] block as an inline table inside [<parent>].
  let prefix = parent & "."
  let anchor = "[" & parent & "]"
  var main: seq[string] = @[]
  var inlines: seq[string] = @[]
  var curName = ""
  var curPairs: seq[string] = @[]
  var depth = 0
  var inSub = false
  proc flush() =
    if inSub:
      inlines.add(curName & " = {" & curPairs.join(", ") & "}")
    inSub = false
    curPairs = @[]
  for raw in text.splitLines():
    let line = stripTomlComment(raw).strip()
    if depth == 0 and line.startsWith("[") and not line.startsWith("[["):
      flush()
      let hdr = line.strip(chars = {'[', ']', ' '})
      if hdr.startsWith(prefix) and hdr.len > prefix.len and line.endsWith("]"):
        inSub = true
        curName = hdr[prefix.len .. ^1].strip()
        continue
    if inSub:
      if line == "": continue
      if depth == 0:
        curPairs.add(line)
      else:
        curPairs[^1] = curPairs[^1] & " " & line
      depth += bracketDelta(line)
    else:
      main.add(raw)
      depth += bracketDelta(line)
  flush()
  if inlines.len == 0: return text
  var out2: seq[string] = @[]
  var placed = false
  for l in main:
    out2.add(l)
    if not placed and l.strip() == anchor:
      out2.add(inlines)
      placed = true
  if not placed:
    out2.add(anchor)
    out2.add(inlines)
  out2.join("\n") & "\n"

proc flattenPostSubtables*(text: string): string =
  flattenSubtables(text, "post")

proc quoteNumericEngage*(text: string): string =
  ## Rewrite a top-level `engage = 50` to `engage = "50"` (D-12). Only lines
  ## before the first table header are considered.
  var lines = text.splitLines()
  for i in 0 ..< lines.len:
    let raw = lines[i]
    let code = stripTomlComment(raw).strip()
    if code.startsWith("["): break
    let eq = code.find('=')
    if eq < 0 or code[0 ..< eq].strip() != "engage": continue
    let val = code[eq + 1 .. ^1].strip()
    var ok = val.len > 0
    var digits = 0
    for j, c in val:
      if c in Digits: inc digits
      elif (c in {'+', '-'} and j == 0) or c == '.': discard
      else: ok = false
    if ok and digits > 0:
      let comment = raw[stripTomlComment(raw).len .. ^1]
      lines[i] = "engage = \"" & val & "\"" &
        (if comment.len > 0: " " & comment else: "")
  lines.join("\n")

proc applyBrandDefaults*(b: var BrandConfig) =
  ## Fill unset watermark values (toml_serialization ignores Nim defaults).
  ## 0 cannot be requested explicitly for scale/opacity/offsets.
  if b.watermark.scale <= 0: b.watermark.scale = 0.1
  if b.watermark.opacity <= 0: b.watermark.opacity = 1.0
  if b.watermark.offsetX == 0: b.watermark.offsetX = 10
  if b.watermark.offsetY == 0: b.watermark.offsetY = 10
  if b.watermark.position == "": b.watermark.position = "bottom-right"

proc resolveBrandPaths*(b: var BrandConfig, baseDir: string) =
  ## Relative brand paths resolve against the template's directory (D-21).
  proc fix(p: var string) =
    if p != "" and not isAbsolute(p):
      p = normalizedPath(baseDir / p)
  fix(b.watermark.imagePath)
  fix(b.introOutro.introPath)
  fix(b.introOutro.outroPath)
  fix(b.captionStyle.fontPath)

proc loadTemplate*(path: string): BatchTemplate =
  ## Load TOML template from file path
  try:
    let raw = readFile(path)
    let text = flattenSubtables(
      flattenSubtables(quoteNumericEngage(raw), "post"), "brand")
    result = Toml.decode(text, BatchTemplate)
    applyBrandDefaults(result.brand)
    resolveBrandPaths(result.brand, parentDir(absolutePath(path)))
  except CatchableError as e:
    raise newException(IOError, &"Failed to load template: {path}: {e.msg}")

proc normaliseAction*(v: string): tuple[val, note: string] =
  ## Normalise old "cut()" / "nil()" syntax to "cut" / "nil" (D-12).
  let orig = v.strip()
  var parts: seq[string] = @[]
  for p in orig.split(','):
    var s = p.strip()
    if s.endsWith("()"): s = s[0 ..< s.len - 2]
    parts.add(s)
  let fixed = parts.join(",")
  result.val = fixed
  if fixed != orig:
    result.note = "'" & orig & "' is old syntax; use '" & fixed & "'"

proc legacyNotices*(tmpl: BatchTemplate): seq[string] =
  result = @[]
  let s = normaliseAction(tmpl.whenSilent)
  if s.note != "": result.add("whenSilent: " & s.note)
  let n = normaliseAction(tmpl.whenNormal)
  if n.note != "": result.add("whenNormal: " & n.note)

proc toArgs*(tmpl: BatchTemplate): seq[string] =
  ## Convert template fields to editor-valid argv. Brand (D-01) and analysis
  ## flags (D-10) are never passed to the editor.
  result = @[]
  if tmpl.edit != "":
    result.add("--edit")
    result.add(tmpl.edit)
  if tmpl.margin != "":
    result.add("--margin")
    result.add(tmpl.margin)
  if tmpl.whenSilent.strip() != "":
    result.add("--when-silent")
    result.add(normaliseAction(tmpl.whenSilent).val)
  if tmpl.whenNormal.strip() != "":
    result.add("--when-normal")
    result.add(normaliseAction(tmpl.whenNormal).val)
  if tmpl.engage.strip() != "":
    result.add("--engage=" & tmpl.engage.strip())
  if isNleKind(tmpl.outputFormat):
    result.add("-ex")
    result.add(tmpl.outputFormat.strip())

proc validateTemplate*(tmpl: BatchTemplate): seq[string] =
  ## Returns list of validation warnings (empty = valid)
  result = @[]

  if tmpl.brand.watermark.enabled and tmpl.brand.watermark.imagePath == "":
    result.add("Watermark enabled but no image path specified")

  # Validate social posting section
  const privacyOk = ["", "private", "unlisted", "public"]
  const tagsModeOk = ["", "hashtags", "none"]
  const platformOk = ["youtube", "tiktok", "instagram"]

  proc checkBlock(label, privacy, tagsMode: string, warns: var seq[string]) =
    if privacy.toLowerAscii() notin privacyOk:
      warns.add(&"{label}: privacy '{privacy}' is not valid (use private, unlisted or public)")
    if tagsMode.toLowerAscii() notin tagsModeOk:
      warns.add(&"{label}: tagsMode '{tagsMode}' is not valid (use hashtags or none)")

  checkBlock("[post]", tmpl.post.privacy, tmpl.post.tagsMode, result)
  checkBlock("[post.youtube]", tmpl.post.youtube.privacy, tmpl.post.youtube.tagsMode, result)
  checkBlock("[post.tiktok]", tmpl.post.tiktok.privacy, tmpl.post.tiktok.tagsMode, result)
  checkBlock("[post.instagram]", tmpl.post.instagram.privacy, tmpl.post.instagram.tagsMode, result)
  for t in tmpl.post.to:
    if t.strip().toLowerAscii() notin platformOk:
      result.add(&"[post] to: unknown platform '{t}' (use youtube, tiktok, instagram)")
