import std/[unittest, times, strutils]
import ../../src/social/schedule

suite "schedule":
  test "ISO with Z and offset":
    check parseAt("2026-12-25T18:30:00Z") == dateTime(2026, mDec, 25, 18, 30, zone = utc()).toTime
    check parseAt("2026-12-25T18:30+02:00") == dateTime(2026, mDec, 25, 16, 30, zone = utc()).toTime
    check parseAt("2026-12-25T18:30:15+02:00") == dateTime(2026, mDec, 25, 16, 30, 15, zone = utc()).toTime
  test "local forms":
    let want = dateTime(2026, mDec, 25, 18, 30, zone = local()).toTime
    check parseAt("2026-12-25 18:30") == want
    check parseAt("2026-12-25T18:30") == want
  test "invalid":
    for s in ["25/12/2026", "", "2026-13-01 10:00"]:
      try:
        discard parseAt(s)
        fail()
      except ValueError as e:
        check "YYYY-MM-DD HH:MM" in e.msg
  test "future":
    let now = dateTime(2026, mDec, 1, zone = utc()).toTime
    check validateFuture(now + initDuration(hours = 1), now) == ""
    check "in the past" in validateFuture(now, now)
    check "in the past" in validateFuture(now - initDuration(hours = 1), now)
  test "rfc3339":
    let t = parseAt("2026-12-25T18:30+02:00")
    check toRfc3339Utc(t) == "2026-12-25T16:30:00Z"
    check parseRfc3339(toRfc3339Utc(t)) == t
  test "lateBy":
    let due = dateTime(2026, mDec, 1, 10, 0, zone = utc()).toTime
    check lateBy(due, due + initDuration(hours = 2, minutes = 5)) == "2h 5m"
    check lateBy(due, due + initDuration(seconds = 30)) == "<1m"
  test "formatLocal":
    let t = dateTime(2026, mDec, 25, 18, 30, zone = local()).toTime
    let s = formatLocal(t)
    check "2026-12-25 18:30" in s
    check s.len > 16
