## Thread-safe frame pool that doubles as the bounded decode queue.
##
## All slot buffers are allocated once in `newFrameQueue` (allocShared0) and
## never again. A single Lock guards all state; two Conds implement back
## pressure (`notFree`: producer waits for a free slot, `notReady`: consumer
## waits for a ready frame). Total in-flight frames (queued + being filled +
## being detected) never exceed `capacity`, so `memoryEstimateLine` is exact.
##
## Never call `log` procs (`error` quits) from the producer thread: use `fail`.
## `freeFrameQueue` must only be called after the producer thread is joined.

import std/locks, std/strutils

type
  Slot = object
    data: ptr UncheckedArray[uint8]
    ts: float64
    sceneScore: float
    cutScore: float   # running max scene score since the previous sampled frame

  FrameQueue* = object
    lock: Lock
    notFree, notReady: Cond
    slots: ptr UncheckedArray[Slot]
    n, w, h, stride: int
    free: ptr UncheckedArray[int]
    ready: ptr UncheckedArray[int]
    freeCnt, readyHead, readyCnt: int
    closed, cancelled, hasFailed: bool
    errMsg: array[256, char]
    allocCount, bytesTotal: int
    maxDepth, acquired: int

proc newFrameQueue*(n, width, height, channels: int): ptr FrameQueue =
  let cap = max(1, min(256, n))
  result = cast[ptr FrameQueue](allocShared0(sizeof(FrameQueue)))
  initLock(result.lock)
  initCond(result.notFree)
  initCond(result.notReady)
  result.n = cap
  result.w = width
  result.h = height
  result.stride = width * channels
  result.slots = cast[ptr UncheckedArray[Slot]](allocShared0(cap * sizeof(Slot)))
  result.free = cast[ptr UncheckedArray[int]](allocShared0(cap * sizeof(int)))
  result.ready = cast[ptr UncheckedArray[int]](allocShared0(cap * sizeof(int)))
  let sz = max(1, height * result.stride)
  for i in 0 ..< cap:
    result.slots[i].data = cast[ptr UncheckedArray[uint8]](allocShared0(sz))
    inc result.allocCount
    result.bytesTotal += sz
    result.free[i] = cap - 1 - i  # pop from the end gives 0,1,2...
  result.freeCnt = cap

proc freeFrameQueue*(q: ptr FrameQueue) =
  if q == nil: return
  for i in 0 ..< q.n:
    deallocShared(q.slots[i].data)
  deallocShared(q.slots)
  deallocShared(q.free)
  deallocShared(q.ready)
  deinitCond(q.notFree)
  deinitCond(q.notReady)
  deinitLock(q.lock)
  deallocShared(q)

proc acquireBlocking*(q: ptr FrameQueue): int =
  acquire(q.lock)
  while q.freeCnt == 0 and not q.cancelled:
    wait(q.notFree, q.lock)
  if q.cancelled:
    release(q.lock)
    return -1
  dec q.freeCnt
  result = q.free[q.freeCnt]
  inc q.acquired
  let depth = q.n - q.freeCnt
  if depth > q.maxDepth: q.maxDepth = depth
  release(q.lock)

proc push*(q: ptr FrameQueue, idx: int) =
  acquire(q.lock)
  q.ready[(q.readyHead + q.readyCnt) mod q.n] = idx
  inc q.readyCnt
  let depth = q.n - q.freeCnt
  if depth > q.maxDepth: q.maxDepth = depth
  release(q.lock)
  signal(q.notReady)

proc popBlocking*(q: ptr FrameQueue): int =
  acquire(q.lock)
  while q.readyCnt == 0 and not q.closed and not q.cancelled:
    wait(q.notReady, q.lock)
  if q.readyCnt == 0:
    release(q.lock)
    return -1
  result = q.ready[q.readyHead]
  q.readyHead = (q.readyHead + 1) mod q.n
  dec q.readyCnt
  release(q.lock)

proc release*(q: ptr FrameQueue, idx: int) =
  acquire(q.lock)
  q.free[q.freeCnt] = idx
  inc q.freeCnt
  release(q.lock)
  signal(q.notFree)

proc closeProducer*(q: ptr FrameQueue) =
  acquire(q.lock)
  q.closed = true
  release(q.lock)
  broadcast(q.notReady)

proc cancel*(q: ptr FrameQueue) =
  acquire(q.lock)
  q.cancelled = true
  release(q.lock)
  broadcast(q.notFree)
  broadcast(q.notReady)

proc fail*(q: ptr FrameQueue, msg: string) =
  acquire(q.lock)
  let m = min(msg.len, 255)
  for i in 0 ..< m:
    q.errMsg[i] = msg[i]
  q.errMsg[m] = '\0'
  q.hasFailed = true
  q.closed = true
  release(q.lock)
  broadcast(q.notReady)

proc slotData*(q: ptr FrameQueue, idx: int): ptr uint8 =
  cast[ptr uint8](q.slots[idx].data)

proc slotStride*(q: ptr FrameQueue): int = q.stride

proc setSlotMeta*(q: ptr FrameQueue, idx: int, timestamp: float64, sceneScore: float,
                  cutScore: float = 0.0) =
  q.slots[idx].ts = timestamp
  q.slots[idx].sceneScore = sceneScore
  q.slots[idx].cutScore = cutScore

proc slotTimestamp*(q: ptr FrameQueue, idx: int): float64 = q.slots[idx].ts
proc slotSceneScore*(q: ptr FrameQueue, idx: int): float = q.slots[idx].sceneScore
proc slotCutScore*(q: ptr FrameQueue, idx: int): float = q.slots[idx].cutScore
proc capacity*(q: ptr FrameQueue): int = q.n
proc frameWidth*(q: ptr FrameQueue): int = q.w
proc frameHeight*(q: ptr FrameQueue): int = q.h
proc bytesAllocated*(q: ptr FrameQueue): int = q.bytesTotal
proc allocationCount*(q: ptr FrameQueue): int = q.allocCount

proc maxDepthSeen*(q: ptr FrameQueue): int =
  acquire(q.lock)
  result = q.maxDepth
  release(q.lock)

proc totalAcquired*(q: ptr FrameQueue): int =
  acquire(q.lock)
  result = q.acquired
  release(q.lock)

proc failed*(q: ptr FrameQueue): bool =
  acquire(q.lock)
  result = q.hasFailed
  release(q.lock)

proc errorMessage*(q: ptr FrameQueue): string =
  acquire(q.lock)
  result = ""
  var i = 0
  while i < 255 and q.errMsg[i] != '\0':
    result.add q.errMsg[i]
    inc i
  release(q.lock)

proc memoryEstimateLine*(q: ptr FrameQueue): string =
  let mib = formatFloat(q.bytesTotal.float / 1048576.0, ffDecimal, 1)
  "queue bound " & $q.n & " frames of " & $q.w & "x" & $q.h &
    " BGR (~" & mib & " MiB held at most)"
