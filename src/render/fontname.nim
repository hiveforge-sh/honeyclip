## Reads a font's family name from its OpenType/TrueType `name` table, so an
## ASS `Style:` line can name the exact font file the user picked (CR-03).
## Handles .ttf/.otf and the first face of a .ttc collection.

import std/[os, strutils]

proc u16(s: string, o: int): int =
  if o < 0 or o + 2 > s.len: raise newException(ValueError, "truncated font")
  (ord(s[o]) shl 8) or ord(s[o + 1])

proc u32(s: string, o: int): int =
  (u16(s, o) shl 16) or u16(s, o + 2)

proc decodeUtf16BE(s: string): string =
  result = ""
  var i = 0
  while i + 1 < s.len:
    let c = (ord(s[i]) shl 8) or ord(s[i + 1])
    i += 2
    if c < 0x80:
      result.add char(c)
    elif c < 0x800:
      result.add char(0xC0 or (c shr 6))
      result.add char(0x80 or (c and 0x3F))
    elif c >= 0xD800 and c <= 0xDFFF:
      result.add '?'   # surrogates: family names are BMP in practice
    else:
      result.add char(0xE0 or (c shr 12))
      result.add char(0x80 or ((c shr 6) and 0x3F))
      result.add char(0x80 or (c and 0x3F))

proc fontFamilyName*(path: string): string =
  ## Family name (name ID 1, else full name ID 4) of the font file; libass
  ## matches a Style font name against exactly these two.
  ## Prefers Windows/Unicode (platform 3/0) records, else Macintosh (1).
  ## Returns "" when the file cannot be read or has no usable name.
  try:
    if not fileExists(path): return ""
    let s = readFile(path)
    var base = 0
    if s.len >= 12 and s[0 ..< 4] == "ttcf":
      base = u32(s, 12)
    let numTables = u16(s, base + 4)
    var nameOff = -1
    for i in 0 ..< numTables:
      let rec = base + 12 + i * 16
      if rec + 16 > s.len: break
      if s[rec ..< rec + 4] == "name":
        nameOff = u32(s, rec + 8)
        break
    if nameOff < 0: return ""
    let count = u16(s, nameOff + 2)
    let strBase = nameOff + u16(s, nameOff + 4)
    var best = ""
    var bestRank = high(int)
    for i in 0 ..< count:
      let r = nameOff + 6 + i * 12
      let platform = u16(s, r)
      let nameId = u16(s, r + 6)
      if nameId != 1 and nameId != 4: continue
      let length = u16(s, r + 8)
      let off = strBase + u16(s, r + 10)
      if off + length > s.len: continue
      let raw = s[off ..< off + length]
      var text = ""
      var rank = 0
      case platform
      of 3, 0:
        text = decodeUtf16BE(raw)
        rank = 0
      of 1:
        text = raw
        rank = 2
      else:
        continue
      # Prefer ID 1 over ID 4, and English (0x409 / Mac 0) over other languages.
      if nameId == 4: rank += 3
      let lang = u16(s, r + 4)
      if not (lang == 0x409 or (platform == 1 and lang == 0)): rank += 4
      text = text.strip()
      if text.len > 0 and rank < bestRank:
        best = text
        bestRank = rank
    result = best
  except CatchableError:
    result = ""

type FontCmap* = object
  ## One Unicode `cmap` subtable of a font file (format 4 or 12), for
  ## checking which characters the font can draw (WR-04).
  data: string
  off: int      # absolute offset of the subtable; -1 when none was found
  format: int

proc readFontCmap*(path: string): FontCmap =
  ## The best Unicode cmap subtable of the font: format 12 (full Unicode)
  ## before format 4 (BMP). A file that cannot be read gives an empty cmap
  ## (glyphIndex is always 0).
  result = FontCmap(off: -1)
  try:
    if not fileExists(path): return
    let s = readFile(path)
    var base = 0
    if s.len >= 12 and s[0 ..< 4] == "ttcf":
      base = u32(s, 12)
    let numTables = u16(s, base + 4)
    var cmapOff = -1
    for i in 0 ..< numTables:
      let rec = base + 12 + i * 16
      if rec + 16 > s.len: break
      if s[rec ..< rec + 4] == "cmap":
        cmapOff = u32(s, rec + 8)
        break
    if cmapOff < 0: return
    var bestRank = high(int)
    for i in 0 ..< u16(s, cmapOff + 2):
      let rec = cmapOff + 4 + i * 8
      let platform = u16(s, rec)
      let encoding = u16(s, rec + 2)
      let sub = cmapOff + u32(s, rec + 4)
      let fmt = u16(s, sub)
      let unicode = platform == 0 or (platform == 3 and encoding in [1, 10])
      if not unicode: continue
      let rank = case fmt
        of 12: 0
        of 4: 1
        else: continue
      if rank < bestRank:
        bestRank = rank
        result = FontCmap(data: s, off: sub, format: fmt)
  except CatchableError:
    result = FontCmap(off: -1)

proc glyphIndex*(c: FontCmap, cp: int): int =
  ## The glyph id the font maps code point `cp` to; 0 (.notdef) when the
  ## font has no glyph for it.
  if c.off < 0: return 0
  let s = c.data
  let t = c.off
  try:
    case c.format
    of 4:
      if cp > 0xFFFF: return 0
      let segX2 = u16(s, t + 6)
      let endBase = t + 14
      let startBase = endBase + segX2 + 2
      let deltaBase = startBase + segX2
      let rangeBase = deltaBase + segX2
      for i in 0 ..< segX2 div 2:
        if cp > u16(s, endBase + 2 * i): continue
        let start = u16(s, startBase + 2 * i)
        if cp < start: return 0
        let delta = u16(s, deltaBase + 2 * i)
        let rangeOff = u16(s, rangeBase + 2 * i)
        if rangeOff == 0: return (cp + delta) and 0xFFFF
        let g = u16(s, rangeBase + 2 * i + rangeOff + 2 * (cp - start))
        if g == 0: return 0
        return (g + delta) and 0xFFFF
      0
    of 12:
      for i in 0 ..< u32(s, t + 12):
        let g = t + 16 + 12 * i
        let first = u32(s, g)
        if cp >= first and cp <= u32(s, g + 4):
          return u32(s, g + 8) + (cp - first)
      0
    else: 0
  except CatchableError:
    0

proc hasGlyph*(c: FontCmap, cp: int): bool =
  glyphIndex(c, cp) != 0
