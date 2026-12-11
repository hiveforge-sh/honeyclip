## Script layer for `voiceover`: read .txt / .srt / .vtt / transcript JSON into
## a common seq[ScriptLine] and split text into synthesis units.
import std/[strutils, json, os, algorithm]
import ../log

type
  ScriptLine* = object
    startMs*, endMs*: int64   ## -1 when untimed / unknown
    text*: string

  ScriptFormat* = enum
    sfTxt, sfSrt, sfVtt, sfJson

  Unit* = object
    lineIdx*: int
    text*: string
    startMs*: int64   ## -1 = sequential: start gapMs after the previous unit ends
    gapMs*: int64

const maxScriptBytes* = 1_048_576

proc normalizeNewlines(content: string): string =
  var s = content
  if s.startsWith("\xEF\xBB\xBF"):
    s = s[3 .. ^1]
  s = s.replace("\r\n", "\n").replace('\r', '\n')
  s

proc parseTimestampMs*(s: string): int64 =
  ## [HH:]MM:SS[,.]f{1,3} -> milliseconds, -1 on garbage.
  let t = s.strip()
  if t.len == 0: return -1
  let parts = t.split(':')
  if parts.len < 2 or parts.len > 3: return -1
  for i in 0 ..< parts.len - 1:
    if parts[i].len == 0 or not parts[i].allCharsInSet(Digits): return -1
  let last = parts[^1]
  var secPart = last
  var fracPart = ""
  let sep = last.find({',', '.'})
  if sep >= 0:
    secPart = last[0 ..< sep]
    fracPart = last[sep + 1 .. ^1]
  if secPart.len == 0 or not secPart.allCharsInSet(Digits): return -1
  if fracPart.len > 3 or not fracPart.allCharsInSet(Digits): return -1
  if sep >= 0 and fracPart.len == 0: return -1
  var ms = 0'i64
  if fracPart.len > 0:
    ms = parseInt(fracPart).int64
    case fracPart.len
    of 1: ms *= 100
    of 2: ms *= 10
    else: discard
  let sec = parseInt(secPart).int64
  let mins = parseInt(parts[^2]).int64
  let hours = if parts.len == 3: parseInt(parts[0]).int64 else: 0'i64
  ((hours * 60 + mins) * 60 + sec) * 1000 + ms

proc stripCueMarkup*(s: string): string =
  var tmp = ""
  var i = 0
  # <...> tags and ASS {\...} blocks
  while i < s.len:
    if s[i] == '<':
      let e = s.find('>', i)
      if e < 0:
        tmp.add s[i]
        inc i
      else:
        i = e + 1
    elif s[i] == '{' and i + 1 < s.len and s[i + 1] == '\\':
      let e = s.find('}', i)
      if e < 0:
        tmp.add s[i]
        inc i
      else:
        i = e + 1
    else:
      tmp.add s[i]
      inc i
  tmp = tmp.multiReplace(("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"),
                         ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&"))
  # leading "- Speaker N:" prefix
  let lead = tmp.strip(trailing = false)
  if lead.startsWith("- Speaker "):
    var j = "- Speaker ".len
    let d0 = j
    while j < lead.len and lead[j] in Digits: inc j
    if j > d0 and j < lead.len and lead[j] == ':':
      tmp = lead[j + 1 .. ^1]
  tmp = tmp.replace("[?]", "")
  tmp.splitWhitespace().join(" ")

proc splitBlocks(content: string): seq[seq[string]] =
  var cur: seq[string]
  for line in normalizeNewlines(content).split('\n'):
    if line.strip().len == 0:
      if cur.len > 0:
        result.add cur
        cur = @[]
    else:
      cur.add line
  if cur.len > 0: result.add cur

proc sortByStart(lines: var seq[ScriptLine]) =
  lines.sort(proc(a, b: ScriptLine): int = cmp(a.startMs, b.startMs),
             SortOrder.Ascending)

proc parseCueBlocks(blocks: seq[seq[string]]; who: string): seq[ScriptLine] =
  var n = 0
  for blk in blocks:
    inc n
    var arrow = -1
    for i, l in blk:
      if "-->" in l:
        arrow = i
        break
    if arrow < 0: continue
    var label = $n
    if arrow > 0 and blk[0].strip().allCharsInSet(Digits) and blk[0].strip().len > 0:
      label = blk[0].strip()
    let sides = blk[arrow].split("-->", 1)
    let startMs = parseTimestampMs(sides[0])
    var rhs = sides[1].strip()
    let ws = rhs.find(Whitespace)
    if ws >= 0: rhs = rhs[0 ..< ws]
    let endMs = parseTimestampMs(rhs)
    if startMs < 0:
      warning "voiceover: skipping cue " & label & ": bad timestamp"
      continue
    let text = stripCueMarkup(blk[arrow + 1 .. ^1].join(" "))
    if text.len == 0: continue
    result.add ScriptLine(startMs: startMs, endMs: endMs, text: text)
  sortByStart(result)

proc parseSrt*(content: string): seq[ScriptLine] =
  parseCueBlocks(splitBlocks(content), "srt")

proc parseVtt*(content: string): seq[ScriptLine] =
  var blocks: seq[seq[string]]
  for blk in splitBlocks(content):
    let first = blk[0].strip()
    if first.startsWith("WEBVTT") or first.startsWith("NOTE") or
       first.startsWith("STYLE") or first.startsWith("REGION"):
      continue
    blocks.add blk
  parseCueBlocks(blocks, "vtt")

proc parseTranscriptJson*(content: string): seq[ScriptLine] =
  var root: JsonNode
  try:
    root = parseJson(content)
  except CatchableError:
    raise newException(ValueError, "transcript JSON is not valid JSON")
  if root.kind != JObject or not root.hasKey("captions") or
     root["captions"].kind != JArray or root["captions"].len == 0:
    raise newException(ValueError,
      "transcript JSON has no captions[] (word-only files are not supported; " &
      "re-export with honeyclip transcript)")
  var idx = 0
  for c in root["captions"]:
    inc idx
    if c.kind != JObject:
      warning "voiceover: skipping caption " & $idx & ": not an object"
      continue
    let text = stripCueMarkup(c{"text"}.getStr())
    let st = c{"start_ms"}.getBiggestInt(-1).int64
    let en = c{"end_ms"}.getBiggestInt(-1).int64
    if text.len == 0 or st < 0:
      warning "voiceover: skipping caption " & $idx & ": empty text or bad start"
      continue
    result.add ScriptLine(startMs: st, endMs: en, text: text)
  sortByStart(result)

proc parseTxt*(content: string): seq[ScriptLine] =
  for blk in splitBlocks(content):
    let text = blk.join(" ").splitWhitespace().join(" ")
    if text.len > 0:
      result.add ScriptLine(startMs: -1, endMs: -1, text: text)

proc detectFormat*(path, content: string): ScriptFormat =
  case splitFile(path).ext.toLowerAscii()
  of ".srt": return sfSrt
  of ".vtt": return sfVtt
  of ".json": return sfJson
  of ".txt": return sfTxt
  else: discard
  let c = normalizeNewlines(content).strip(trailing = false)
  if c.startsWith("WEBVTT"): return sfVtt
  if c.startsWith("{"): return sfJson
  for l in c.split('\n'):
    if "-->" in l: return sfSrt
  sfTxt

proc isMediaPath*(path: string): bool =
  splitFile(path).ext.toLowerAscii() in [".mp4", ".mkv", ".mov", ".webm", ".avi",
    ".m4v", ".mp3", ".wav", ".m4a", ".flac", ".aac", ".ogg", ".opus"]

proc loadScript*(path: string): tuple[format: ScriptFormat, lines: seq[ScriptLine]] =
  if isMediaPath(path):
    raise newException(ValueError,
      "voiceover needs a script, not a media file; run `honeyclip transcript " &
      path & "` and pass its .srt/.vtt/.json output (edit it first if you like)")
  if not fileExists(path):
    raise newException(ValueError, "script not found: " & path)
  if getFileSize(path) > maxScriptBytes:
    raise newException(ValueError, "script is larger than 1 MB")
  let content = readFile(path)
  result.format = detectFormat(path, content)
  case result.format
  of sfTxt: result.lines = parseTxt(content)
  of sfSrt: result.lines = parseSrt(content)
  of sfVtt: result.lines = parseVtt(content)
  of sfJson: result.lines = parseTranscriptJson(content)
  if result.lines.len == 0:
    raise newException(ValueError, "script has no speakable text")

proc hardSplit(s: string; maxChars: int): seq[string] =
  var rest = s.strip()
  while rest.len > maxChars:
    var cut = rest.rfind(' ', 0, maxChars)
    if cut <= 0: cut = maxChars
    result.add rest[0 ..< cut].strip()
    rest = rest[cut .. ^1].strip()
  if rest.len > 0: result.add rest

proc sentences(p: string): seq[string] =
  var start = 0
  var i = 0
  while i < p.len:
    if p[i] in {'.', '?', '!'} and i + 1 < p.len and p[i + 1] in Whitespace:
      result.add p[start .. i].strip()
      start = i + 1
    inc i
  if start < p.len:
    let tail = p[start .. ^1].strip()
    if tail.len > 0: result.add tail

proc splitUnits*(lines: seq[ScriptLine]; format: ScriptFormat;
                 maxChars: int): seq[Unit] =
  if format != sfTxt:
    for i, l in lines:
      result.add Unit(lineIdx: i, text: l.text.splitWhitespace().join(" "),
                      startMs: l.startMs, gapMs: 0)
    return
  let cap = max(maxChars, 1)
  for pi, l in lines:
    let para = l.text.splitWhitespace().join(" ")
    if para.len == 0: continue
    var chunks: seq[string]
    if para.len <= cap:
      chunks.add para
    else:
      var cur = ""
      for s in sentences(para):
        for piece in (if s.len > cap: hardSplit(s, cap) else: @[s]):
          if cur.len == 0:
            cur = piece
          elif cur.len + 1 + piece.len <= cap:
            cur &= " " & piece
          else:
            chunks.add cur
            cur = piece
      if cur.len > 0: chunks.add cur
    for ci, c in chunks:
      let gap =
        if result.len == 0: 0'i64
        elif ci == 0: 400'i64
        else: 150'i64
      result.add Unit(lineIdx: pi, text: c, startMs: -1, gapMs: gap)
