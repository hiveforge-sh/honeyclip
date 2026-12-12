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
