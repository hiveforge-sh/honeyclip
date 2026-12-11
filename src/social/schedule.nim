## Schedule parsing and formatting for `--at` (D-07, SOCIAL-04).
## Never calls now(): callers pass the current time so tests stay deterministic.
import std/[times, strutils]

const atHelp = "use YYYY-MM-DD HH:MM (local time) or ISO 8601 with an offset"

proc fail(s: string) {.noreturn.} =
  raise newException(ValueError, "invalid --at time '" & s & "': " & atHelp)

proc parseAt*(s: string): Time =
  ## Local forms ("YYYY-MM-DD HH:MM", "YYYY-MM-DDTHH:MM[:SS]") are read in the
  ## local zone; ISO forms with Z or an offset carry their own zone.
  let t = s.strip()
  if t.len < 16: fail(s)
  var body = t
  var hasZone = false
  if body.endsWith("Z") or body.endsWith("z"):
    body = body[0 ..< body.high] & "+00:00"
    hasZone = true
  elif body.len > 16 and (body[^6] in {'+', '-'}) and body[^3] == ':':
    hasZone = true
  try:
    if hasZone:
      let hasSec = body.len > 6 and body[0 ..< body.len - 6].count(':') >= 2
      let fmt = if hasSec: "yyyy-MM-dd'T'HH:mm:sszzz" else: "yyyy-MM-dd'T'HH:mmzzz"
      return parse(body, fmt).toTime
    let sep = if body.len > 10 and body[10] == 'T': "'T'" else: " "
    let fmt = if body.count(':') >= 2: "yyyy-MM-dd" & sep & "HH:mm:ss"
              else: "yyyy-MM-dd" & sep & "HH:mm"
    return parse(body, fmt, local()).toTime
  except CatchableError:
    fail(s)

proc validateFuture*(t, now: Time): string =
  if t <= now: "scheduled time " & $t.utc & " is in the past" else: ""

proc toRfc3339Utc*(t: Time): string =
  t.utc.format("yyyy-MM-dd'T'HH:mm:ss'Z'")

proc parseRfc3339*(s: string): Time =
  parseAt(s)

proc formatLocal*(t: Time): string =
  t.local.format("yyyy-MM-dd HH:mm zzz")

proc lateBy*(due, now: Time): string =
  let mins = (now - due).inMinutes
  if mins < 1: return "<1m"
  let h = mins div 60
  let m = mins mod 60
  if h > 0: $h & "h " & $m & "m" else: $m & "m"
