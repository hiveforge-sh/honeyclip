## Cross-platform process peak memory reader.
import std/strutils

when defined(windows):
  type
    ProcessMemoryCounters {.pure.} = object
      cb: uint32
      pageFaultCount: uint32
      peakWorkingSetSize: uint
      workingSetSize: uint
      quotaPeakPagedPoolUsage: uint
      quotaPagedPoolUsage: uint
      quotaPeakNonPagedPoolUsage: uint
      quotaNonPagedPoolUsage: uint
      pagefileUsage: uint
      peakPagefileUsage: uint

  proc getCurrentProcess(): pointer {.importc: "GetCurrentProcess", stdcall, dynlib: "kernel32".}
  proc k32GetProcessMemoryInfo(h: pointer, p: ptr ProcessMemoryCounters,
      cb: uint32): int32 {.importc: "K32GetProcessMemoryInfo", stdcall, dynlib: "kernel32".}

  proc peakMemoryBytes*(): int64 =
    var pmc: ProcessMemoryCounters
    pmc.cb = uint32(sizeof(ProcessMemoryCounters))
    if k32GetProcessMemoryInfo(getCurrentProcess(), addr pmc, pmc.cb) != 0:
      # PeakWorkingSetSize
      result = int64(pmc.peakWorkingSetSize)

elif defined(linux):
  proc peakMemoryBytes*(): int64 =
    try:
      for line in lines("/proc/self/status"):
        if line.startsWith("VmHWM:"):
          let parts = line.splitWhitespace()
          if parts.len >= 2:
            return parseBiggestInt(parts[1]) * 1024
    except CatchableError:
      discard
    result = 0

elif defined(macosx):
  import std/posix
  proc peakMemoryBytes*(): int64 =
    var ru: RUsage
    if getrusage(RUSAGE_SELF, addr ru) == 0:
      result = int64(ru.ru_maxrss)  # bytes on macOS (ru_maxrss)

else:
  proc peakMemoryBytes*(): int64 = 0

proc formatMiB*(bytes: int64): string =
  formatFloat(bytes.float / 1048576.0, ffDecimal, 1) & " MiB"
