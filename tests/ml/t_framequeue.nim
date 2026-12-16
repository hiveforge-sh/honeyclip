import std/[unittest, typedthreads, atomics, os, strutils]
import ml/framequeue

type
  ProdArgs = object
    q: ptr FrameQueue
    frames: int
    failAfter: int      # -1 = never
    longMsg: bool
    progress: ptr Atomic[int]

proc producer(a: ProdArgs) {.thread.} =
  var n = 0
  while n < a.frames:
    if a.failAfter >= 0 and n == a.failAfter:
      if a.longMsg:
        fail(a.q, repeat('x', 1000))
      else:
        fail(a.q, "decode error: boom")
      return
    let idx = acquireBlocking(a.q)
    if idx < 0:
      return
    let p = cast[ptr UncheckedArray[uint8]](slotData(a.q, idx))
    p[0] = uint8(n and 0xFF)
    setSlotMeta(a.q, idx, float64(n) * 0.5, float(n), float(n) * 2.0)
    push(a.q, idx)
    inc n
    if a.progress != nil:
      a.progress[].store(n)
  closeProducer(a.q)

suite "FrameQueue":
  test "construction and clamping":
    let q = newFrameQueue(4, 64, 48, 3)
    check capacity(q) == 4
    check slotStride(q) == 192
    check bytesAllocated(q) == 4 * 48 * 192
    check allocationCount(q) == 4
    freeFrameQueue(q)
    let q0 = newFrameQueue(0, 8, 8, 3)
    check capacity(q0) == 1
    freeFrameQueue(q0)
    let qb = newFrameQueue(10000, 2, 2, 3)
    check capacity(qb) == 256
    freeFrameQueue(qb)

  test "fast producer, slow consumer: ordered, bounded, no new allocations":
    let q = newFrameQueue(4, 64, 48, 3)
    var t: Thread[ProdArgs]
    createThread(t, producer, ProdArgs(q: q, frames: 200, failAfter: -1))
    var got = 0
    while true:
      let idx = popBlocking(q)
      if idx < 0: break
      check cast[ptr UncheckedArray[uint8]](slotData(q, idx))[0] == uint8(got and 0xFF)
      check slotTimestamp(q, idx) == float64(got) * 0.5
      check slotSceneScore(q, idx) == float(got)
      check slotCutScore(q, idx) == float(got) * 2.0
      inc got
      release(q, idx)
      sleep(1)
    joinThread(t)
    check got == 200
    check maxDepthSeen(q) <= 4
    check totalAcquired(q) == 200
    check allocationCount(q) == 4
    check not failed(q)
    freeFrameQueue(q)

  test "producer blocks when all slots are in use; cancel releases it":
    let q = newFrameQueue(2, 16, 16, 3)
    var prog: Atomic[int]
    prog.store(0)
    var t: Thread[ProdArgs]
    createThread(t, producer, ProdArgs(q: q, frames: 100, failAfter: -1, progress: addr prog))
    sleep(100)
    check prog.load() == 2
    check maxDepthSeen(q) <= 2
    cancel(q)
    joinThread(t)
    check prog.load() == 2
    freeFrameQueue(q)

  test "producer failure delivers the message after draining":
    let q = newFrameQueue(8, 16, 16, 3)
    var t: Thread[ProdArgs]
    createThread(t, producer, ProdArgs(q: q, frames: 100, failAfter: 5))
    var got = 0
    while true:
      let idx = popBlocking(q)
      if idx < 0: break
      inc got
      release(q, idx)
    joinThread(t)
    check got == 5
    check failed(q)
    check errorMessage(q) == "decode error: boom"
    freeFrameQueue(q)

  test "overlong error message is truncated":
    let q = newFrameQueue(2, 4, 4, 3)
    var t: Thread[ProdArgs]
    createThread(t, producer, ProdArgs(q: q, frames: 10, failAfter: 0, longMsg: true))
    joinThread(t)
    check failed(q)
    check errorMessage(q).len == 255
    check popBlocking(q) == -1
    freeFrameQueue(q)

  test "memory estimate line":
    let q = newFrameQueue(30, 853, 480, 3)
    check bytesAllocated(q) == 36849600
    let line = memoryEstimateLine(q)
    check "queue bound 30 frames of 853x480" in line
    check "~35.1 MiB" in line
    freeFrameQueue(q)

  test "cut score defaults to 0 when setSlotMeta omits it":
    let q = newFrameQueue(2, 8, 8, 3)
    let idx = acquireBlocking(q)
    setSlotMeta(q, idx, 1.0, 0.3)
    check slotCutScore(q, idx) == 0.0
    check slotSceneScore(q, idx) == 0.3
    release(q, idx)
    freeFrameQueue(q)
