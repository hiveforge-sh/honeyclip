---
phase: 26-gpu-and-memory-wiring
plan: 03
subsystem: memory
tags: [memory, threads, buffer-pool, tdd]
requires: [26-01]
provides: [FrameQueue, peakMemoryBytes, formatMiB]
affects: [26-09]
key-files:
  created:
    - src/ml/framequeue.nim
    - src/util/peakmem.nim
    - tests/ml/t_framequeue.nim
    - tests/ml/t_peakmem.nim
decisions:
  - "slotData returns ptr uint8 per contract; callers cast to ptr UncheckedArray[uint8] to index"
metrics:
  tasks: 2
  completed: 2026-12-12
---

# Phase 26 Plan 03: FrameQueue and peak memory Summary

Lock + 2 Cond frame pool that is also the bounded decode queue (allocShared0, all buffers allocated once), plus a kernel32/proc/getrusage peak-memory reader.

## Commits
- test: add failing tests for FrameQueue
- feat: thread-safe frame pool and bounded decode queue
- test: add tests for peak memory reader
- feat: peak memory reader

## Results
- t_framequeue: 6/6 OK, run 3 times consecutively, no hangs or flakiness.
- t_peakmem: 3/3 OK (peak > 0, grows >= 48 MiB after touching 64 MiB, formatMiB "35.1 MiB").
- Acceptance greps: no alloc(/import ../log/echo in framequeue.nim; initCond x2; no psapi; PeakWorkingSetSize, VmHWM, ru_maxrss present.
- Linux/macOS branches of peakmem.nim are not compiled or tested on this Windows machine.

## Deviations from Plan
None. buffer_pool.nim untouched. Task 2's RED commit contains only the test (it was committed before the implementation file existed, but the implementation was written before the first run).

## Notes for next plans (26-09)
- Consume via `import ml/framequeue`; indexing slot data needs `cast[ptr UncheckedArray[uint8]](slotData(q, idx))`.
- maxDepthSeen = max of (capacity - freeCnt), i.e. queued + checked-out slots.
- After popBlocking returns -1, check `failed(q)`, then joinThread, then `error(errorMessage(q))` on the main thread; free the queue only after join.
- `cancel` wakes both a blocked producer and consumer.

## Self-Check: PASSED
