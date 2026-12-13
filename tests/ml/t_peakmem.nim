import std/unittest
import util/peakmem

suite "peakmem":
  test "peak is readable":
    check peakMemoryBytes() > 0

  test "peak grows with touched memory and never decreases":
    let before = peakMemoryBytes()
    var after: int64
    block:
      var big = newSeq[uint8](64 * 1024 * 1024)
      var i = 0
      while i < big.len:
        big[i] = 1
        i += 4096
      after = peakMemoryBytes()
      check big[4096] == 1
    check after - before >= 48'i64 * 1024 * 1024
    check peakMemoryBytes() >= after

  test "formatMiB":
    check formatMiB(36_849_600) == "35.1 MiB"
    check formatMiB(0) == "0.0 MiB"
