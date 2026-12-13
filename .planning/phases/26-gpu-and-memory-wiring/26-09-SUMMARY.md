---
phase: 26-gpu-and-memory-wiring
plan: 09
subsystem: face-pipeline
tags: [memory, decode-thread, bounded-queue, faces]
requires: [26-03, 26-06]
provides: [bounded decode queue in faces(), exact memory log, peak memory report]
key-files:
  modified: [src/ffmpeg.nim, src/analyze/faces.nim, src/cmds/reframe.nim]
requirements: [MEM-01, MEM-02]
completed: 2026-12-12
---

# Phase 26 Plan 09: Bounded decode queue in the face pipeline Summary

faces() now decodes on its own thread into a FrameQueue (capacity clamp(maxQueueFrames,1,256)), detects on the main thread through pool slots, and logs an exact memory line plus process peak memory.

## Commits
- 9a66b6b4 feat: decode thread + FrameQueue consumer, buffersink bindings, timestamp fix (faces.nim, ffmpeg.nim)
- 69f9f648 feat: reframe passes maxQueueFrames 30
- f3db2331 fix: rewind container before face decode thread (see deviations)

## What changed
- `facesPipeline` iterator replaced by `buildFacesGraph` (main thread), `DecodeCtx` and `decodeWorker {.thread.}`. The worker never calls log or quit procs; failures go through `fail`, and `faces()` raises `error` on the main thread after join.
- Frame size check before copyMem (fails cleanly on mid-stream size change). Row-wise copy honours both strides.
- Timestamps use `av_buffersink_get_time_base` at both former sites. New bindings: `av_buffersink_get_time_base/_w/_h`.
- Shutdown: try/finally `cancel` + `joinThread`, then freeFrameQueue, graph, codec ctx.
- buffer_pool import and the commented sketch removed.

## Verification
- `nim check` clean. Acceptance greps all pass (no facesPipeline, no old time_base math, no log calls in worker).
- engage (audio-stripped copy, 720p): `queue bound 30 frames of 853x480 BGR (~35.1 MiB)`, `peak memory 181.3 MiB (... 35.1 MiB pool, max 8 in flight)`.
- engage on face4k_60s (audio stripped): 853x480 queue, peak memory 576.3 MiB (whole process incl. engage stages), max 2 in flight, 25 s.
- Truncated MPEG-TS (200 KB): terminates in 0.4 s, rc 0, no hang.
- reframe (largest-face): face stage runs (`queue bound 30 ... max 7 in flight`).
- t_framequeue, t_peakmem green; tests/unit.nim 0 FAILED.

## Deviations
1. **[Rule 1 - Bug] Container left at EOF in engage.** engage runs audio and motion before faces on the same container, so face detection saw zero frames (max 0 in flight, face_count 0). Added a best-effort `av_seek_frame(..., -1, 0, BACKWARD)` before starting the worker. After it, engage detects frames normally.
2. **reframe acceptance not met (pre-existing, out of scope).** `reframe` exits 1 after the face stage: `generateCropFilter` emits one `crop=...:enable='between(t,..)'` per frame (35 KB chain, `crop` has no `enable`), which fails first with "filename or extension is too long" (Windows cmdline limit) and, via a filter script file, with "Error splitting the argument list: Option not found". This is in the render stage, not the face pipeline; exposed now that ML detection is real on Windows. My experimental filter_script change was reverted. Logged here for a follow-up (generateCropFilter needs a real sendcmd/expression-based crop).
3. The test clips have AAC audio from `anullsrc`; `engage` fails with "Could not allocate read buffer" in audio.nim on them (pre-existing, even with --no-faces). Engage runs used audio-stripped copies (`ffmpeg -an -c:v copy`).
4. `--no-open` is not an option of engage in this build.

## Notes for next plans
- Detection is still `detectFaces` (libfacedetection); 26-10 swaps in the ONNX facade. Slots are BGR, stride `slotStride(q)`, size `scaledW x scaledH` from the buffersink.
- Final line format: `Face detection: peak memory X MiB (queue bound N frames, Y MiB pool, max K in flight)`.
- honeyclip.exe in the tree was rebuilt from final sources except the last source state matches (built after the seek fix).

## Self-Check: PASSED

## Post-plan fixes (orchestrator-inserted)

Two older bugs that blocked later Phase 26 plans, fixed after plan 26-09.

1. **reframe render for a moving crop** (commit a9944893). `generateCropFilter` emitted one
   `crop=...:enable='between(t,a,b)'` per interpolated step. crop has no timeline support and the
   ~35 KB filter exceeded the Windows command-line limit. New `generateCropCommands`
   (src/reframe/compositor.nim) returns a fixed-size static crop (width/height of the first
   keyframe; crop w/h cannot change at runtime and a target aspect gives a constant size) plus
   sendcmd lines `T.TTT crop x X, crop y Y;` at the same 60 fps interpolation, emitted only when x or
   y changes. `reframe` writes them to `crop.cmd` in a fresh temp dir used as ffmpeg's working dir
   (filter `sendcmd=f=crop.cmd,crop=...,scale=...`, no colon escaping, absolute input/output paths),
   and removes the dir on success and failure. Static/single/all-same cases stay plain `crop=`.
   `generateCropFilter` is unchanged (existing tests and compositor.nim `renderReframe` still use it).
   Unit tests added to tests/unit.nim. Proof: reframe of build/test-media/face720_10s.mp4 exits 0,
   output 404x720; a synthetic moving-face clip also rendered with the crop visibly moving.
2. **engage "Could not allocate read buffer"** (commit ae3b904f). Not silence-related: it failed on
   real-audio resources/testsrc.mp4 too. src/cmds/engagement.nim passed the video stream `time_base`
   (1/15360) as `tb`, but audio/motion/faces treat `tb` as a frame rate (like `levels --timebase 30/1`),
   so the audio chunk became 15360 s and the buffer allocation failed. Now uses `avg_frame_rate`
   (30/1 fallback). engage succeeds on face720_10s.mp4 and resources/testsrc.mp4.
   Not fixed (out of scope): src/cmds/{clips,broll,analyze,chapters}.nim use the same
   `container.video[0].time_base` pattern and likely have the same bug.
