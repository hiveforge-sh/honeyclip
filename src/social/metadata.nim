## Social post metadata: placeholder rendering, field precedence and
## per-platform payloads (D-09..D-12, D-18, D-19).
## buildPayload / renderText / resolveFields are pure; loadPlaceholderData reads
## local sidecar files only.

import std/[strutils, unicode, times, sequtils, os, json]
import ../batch/templates
import ../analyze/hooks
import ./types

type
  PlaceholderData* = object
    videoTitle*, filename*, clipIndex*, date*, hook*, chapter*, transcript*: string

  CliMeta* = object
    title*, description*, privacy*: string
    titleSet*, descriptionSet*, tagsSet*: bool
    tags*: seq[string]

const
  YtTitleMax = 100
  YtDescMaxBytes = 5000
  YtTagsMax = 500
  CaptionMaxUnits = 2200
  IgMaxHashtags = 30
  TranscriptMax = 200

proc utf16Len*(s: string): int =
  for r in s.runes:
    result += (if int(r) > 0xFFFF: 2 else: 1)

proc addUnique(w: var seq[string], msg: string) =
  if msg notin w: w.add msg

proc collapseSpaces(s: string): string =
  var prevSpace = false
  for c in s:
    if c == ' ':
      if not prevSpace: result.add c
      prevSpace = true
    else:
      result.add c
      prevSpace = false

const placeholderNames* = ["VIDEO_TITLE", "FILENAME", "CLIP_INDEX", "DATE",
                           "HOOK", "CHAPTER", "TRANSCRIPT"]

proc renderText*(s: string, d: PlaceholderData, warnings: var seq[string]): string =
  var i = 0
  var outp = ""
  while i < s.len:
    if s[i] == '$' and i + 1 < s.len and s[i + 1] == '{':
      let close = s.find('}', i + 2)
      if close < 0:
        # unterminated: drop the rest of the marker so "${" never ships
        warnings.addUnique("unterminated placeholder in text; removed")
        i = s.len
        break
      let name = s[i + 2 ..< close]
      var known = true
      var val = ""
      case name
      of "VIDEO_TITLE": val = d.videoTitle
      of "FILENAME": val = d.filename
      of "CLIP_INDEX": val = d.clipIndex
      of "DATE": val = d.date
      of "HOOK": val = d.hook
      of "CHAPTER": val = d.chapter
      of "TRANSCRIPT": val = d.transcript
      else: known = false
      if not known:
        warnings.addUnique("unknown placeholder ${" & name & "}")
      elif val == "":
        warnings.addUnique("placeholder ${" & name & "} has no data; left empty")
      else:
        outp.add val
      i = close + 1
    else:
      if s[i] == '{':
        # A brace token without the $ (e.g. {hook}) is not a placeholder and
        # would be posted literally; warn with the right spelling (WR-08).
        let close = s.find('}', i + 1)
        if close > i + 1:
          let bare = s[i + 1 ..< close].toUpperAscii
          if bare in placeholderNames:
            warnings.addUnique("'" & s[i .. close] & "' is not a placeholder and " &
              "will be posted as typed; use ${" & bare & "}")
      outp.add s[i]
      inc i
  # collapse spaces per line, keep newlines
  result = outp.split('\n').mapIt(collapseSpaces(it).strip(trailing = true)).join("\n").strip()

proc platformBlock(sec: PostSection, p: Platform): PostOverride =
  case p
  of pYoutube: sec.youtube
  of pTiktok: sec.tiktok
  of pInstagram: sec.instagram

proc resolveFields*(sec: PostSection, p: Platform, cli: CliMeta):
    tuple[title, description, privacy, tagsMode: string, tags: seq[string]] =
  let b = platformBlock(sec, p)
  proc pick(cliV: string, cliSet: bool, plat, shared: string): string =
    if cliSet or cliV != "": cliV
    elif plat != "": plat
    else: shared
  result.title = pick(cli.title, cli.titleSet, b.title, sec.title)
  result.description = pick(cli.description, cli.descriptionSet, b.description, sec.description)
  result.privacy = pick(cli.privacy, false, b.privacy, sec.privacy)
  if result.privacy.strip() == "": result.privacy = "private"
  result.tagsMode = if b.tagsMode != "": b.tagsMode else: sec.tagsMode
  result.tagsMode = result.tagsMode.strip().toLowerAscii()
  if cli.tagsSet: result.tags = cli.tags
  elif b.tags.len > 0: result.tags = b.tags
  else: result.tags = sec.tags

proc truncRunes(s: string, maxRunes: int): string =
  var n = 0
  for r in s.runes:
    if n >= maxRunes: break
    result.add r.toUTF8
    inc n

proc truncBytes(s: string, maxBytes: int): string =
  if s.len <= maxBytes: return s
  var cut = maxBytes
  while cut > 0 and (ord(s[cut]) and 0xC0) == 0x80: dec cut
  s[0 ..< cut]

proc hashtagOf(tag: string): string =
  ## Letters, digits and underscore only; leading '#' dropped.
  for r in tag.strip().runes:
    if r.isAlpha or (int(r) < 128 and char(int(r)) in {'0'..'9', '_'}):
      result.add r.toUTF8

proc hashtagList(tags: seq[string]): seq[string] =
  for t in tags:
    let h = hashtagOf(t)
    if h != "" and ("#" & h) notin result: result.add "#" & h

proc fitCaption(body: string, hashtags: string, warnings: var seq[string],
                label: string): string =
  ## Body first, hashtags kept; trim the body to fit 2200 UTF-16 units.
  let sep = if body != "" and hashtags != "": "\n\n" else: ""
  let full = body & sep & hashtags
  if utf16Len(full) <= CaptionMaxUnits: return full
  let reserve = utf16Len(sep & hashtags)
  var trimmed = body
  while trimmed.len > 0 and utf16Len(trimmed) + reserve > CaptionMaxUnits:
    # drop one rune from the end
    var cut = trimmed.len - 1
    while cut > 0 and (ord(trimmed[cut]) and 0xC0) == 0x80: dec cut
    trimmed = trimmed[0 ..< cut]
  trimmed = trimmed.strip(leading = false)
  warnings.addUnique(label & " caption over " & $CaptionMaxUnits &
                     " characters; text was trimmed")
  if trimmed == "": hashtags else: trimmed & sep & hashtags

proc joinNonEmpty(parts: openArray[string], sep: string): string =
  parts.filterIt(it != "").join(sep)

proc buildPayload*(sec: PostSection, p: Platform, cli: CliMeta,
                   d: PlaceholderData, publishAt: string):
    tuple[payload: PostPayload, warnings: seq[string]] =
  var w: seq[string] = @[]
  let f = resolveFields(sec, p, cli)
  let priv = parsePrivacy(f.privacy)  # ValueError on bad value (exit 2)
  var pl = PostPayload(platform: p, privacy: priv)

  var title = renderText(f.title, d, w)
  let desc = renderText(f.description, d, w)
  if title == "":
    title = d.videoTitle
    w.addUnique(platformLabel(p) & ": title is empty; using the video title")

  case p
  of pYoutube:
    title = title.replace("<", "").replace(">", "")
    if title.runeLen > YtTitleMax:
      title = truncRunes(title, YtTitleMax)
      w.addUnique("YouTube title over " & $YtTitleMax & " characters; trimmed")
    var ydesc = desc.replace("<", "").replace(">", "")
    var tags: seq[string] = @[]
    case f.tagsMode
    of "none": discard
    of "hashtags":
      let ht = hashtagList(f.tags)
      if ht.len > 0: ydesc = joinNonEmpty([ydesc, ht.join(" ")], "\n\n")
    else:
      var total = 0
      var dropped = false
      for t0 in f.tags:
        let t = t0.strip().strip(chars = {'#'})
        if t == "": continue
        let cost = t.runeLen + (if ' ' in t: 2 else: 0)
        if dropped or total + cost > YtTagsMax:
          dropped = true
          continue
        total += cost
        tags.add t
      if dropped:
        w.addUnique("YouTube tags over " & $YtTagsMax & " characters; extra tags dropped")
    if ydesc.len > YtDescMaxBytes:
      ydesc = truncBytes(ydesc, YtDescMaxBytes)
      w.addUnique("YouTube description over " & $YtDescMaxBytes & " characters; trimmed")
    pl.title = title
    pl.description = ydesc
    pl.tags = tags
    if publishAt != "":
      if priv == prPublic:
        pl.privacy = prPrivate
        pl.publishAt = publishAt
        pl.notes.add "YouTube: uploaded as private and becomes public at " & publishAt
      else:
        pl.skipReason = "YouTube: --at schedules a post that YouTube makes public " &
          "at that time (only public can be scheduled); pass --privacy public or " &
          "set [post.youtube] privacy = \"public\" to schedule it"
  of pTiktok, pInstagram:
    let body = joinNonEmpty([title, desc], "\n\n")
    var ht: seq[string] = @[]
    if f.tagsMode != "none": ht = hashtagList(f.tags)
    if p == pInstagram and ht.len > IgMaxHashtags:
      ht = ht[0 ..< IgMaxHashtags]
      w.addUnique("Instagram allows at most " & $IgMaxHashtags &
                  " hashtags; extra hashtags dropped")
    pl.title = title
    pl.description = desc
    pl.caption = fitCaption(body, ht.join(" "), w, platformLabel(p))
    if p == pInstagram:
      if priv == prPublic:
        pl.notes.add "Instagram posts are always public"
      else:
        pl.skipReason = "Instagram: posts are always public, so it is skipped unless " &
          "you pass --privacy public or set [post.instagram] privacy = \"public\""
  result = (pl, w)

# ---------------------------------------------------------------- loaders

proc trimTranscript(s: string): string =
  let t = strutils.splitWhitespace(s.strip()).join(" ")
  if t.runeLen <= TranscriptMax: return t
  var cut = truncRunes(t, TranscriptMax)
  let sp = cut.rfind(' ')
  if sp > 0 and t.len > cut.len and t[cut.len] != ' ':
    cut = cut[0 ..< sp]
  cut.strip(leading = false, chars = {' ', ',', ';', ':'}) & "..."

proc firstHook(text: string, patterns: seq[HookPattern]): string =
  if text.strip() == "" or patterns.len == 0: return ""
  var sentences: seq[string] = @[]
  var cur = ""
  for c in text:
    cur.add c
    if c in {'.', '?', '!'}:
      sentences.add cur.strip()
      cur = ""
  if cur.strip() != "": sentences.add cur.strip()
  for s in sentences:
    try:
      if matchTextPatterns(s, patterns).len > 0: return s
    except CatchableError:
      discard
  ""

proc srtText(path: string): string =
  var parts: seq[string] = @[]
  for line in readFile(path).splitLines():
    let l = line.strip()
    if l == "" or "-->" in l: continue
    if l.allIt(it in {'0'..'9'}): continue
    parts.add l
  parts.join(" ")

proc loadPlaceholderData*(clipPath: string, clipsJson = "", clipIndex = 0,
                          chaptersJson = "", videoTitle = "", now: DateTime):
    tuple[data: PlaceholderData, warnings: seq[string]] =
  var d: PlaceholderData
  var w: seq[string] = @[]
  let (dir, stem, ext) = splitFile(clipPath)
  d.filename = stem & ext
  d.videoTitle = if videoTitle != "": videoTitle else: stem
  d.date = now.format("yyyy-MM-dd")
  d.clipIndex = if clipIndex > 0: $clipIndex else: ""

  var clipText = ""
  var clipStartMs = -1'i64
  if clipsJson != "":
    try:
      let j = parseJson(readFile(clipsJson))
      var idx = 0
      for c in j["clips"]:
        inc idx
        let rank = if c.hasKey("rank"): c["rank"].getInt() else: idx
        if clipIndex > 0 and rank == clipIndex:
          if c.hasKey("text"): clipText = c["text"].getStr()
          if c.hasKey("start_ms"): clipStartMs = c["start_ms"].getBiggestInt()
          break
    except CatchableError:
      w.addUnique("could not read clips JSON " & extractFilename(clipsJson) &
                  "; transcript, hook and chapter left empty")
      clipText = ""
      clipStartMs = -1

  var transcriptSrc = clipText
  if transcriptSrc == "" and clipsJson == "":
    let srt = dir / stem & ".srt"
    if fileExists(srt):
      try: transcriptSrc = srtText(srt)
      except CatchableError:
        w.addUnique("could not read " & extractFilename(srt))
  d.transcript = trimTranscript(transcriptSrc)

  try:
    d.hook = firstHook(transcriptSrc, loadAllHooks(videoDir = dir).patterns)
  except CatchableError:
    d.hook = ""

  var chPath = chaptersJson
  if chPath == "":
    let side = dir / stem & "_chapters.json"
    if fileExists(side): chPath = side
  if chPath != "":
    try:
      let j = parseJson(readFile(chPath))
      if j.kind == JArray and j.len > 0:
        if clipStartMs < 0:
          d.chapter = j[0]{"title"}.getStr()
        else:
          for ch in j:
            if ch{"startMs"}.getBiggestInt() <= clipStartMs and
               clipStartMs < ch{"endMs"}.getBiggestInt():
              d.chapter = ch{"title"}.getStr()
              break
    except CatchableError:
      w.addUnique("could not read chapters JSON " & extractFilename(chPath) &
                  "; chapter left empty")
  result = (d, w)
