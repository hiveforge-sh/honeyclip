import std/[unittest, strutils, typedthreads, atomics, times]
import batch/gpugate
import ml/backend
import util/exe
import batch/exec

var probeCalls: Atomic[int]
var peakHeld: Atomic[int]

proc fakeProbe(): VramInfo {.nimcall, gcsafe.} =
  discard probeCalls.fetchAdd(1)
  (4096, 8192, true)

proc hammer(g: ptr GpuGate) {.thread.} =
  for _ in 0 ..< 2000:
    if g[].tryAcquire() == srGranted:
      let now = g[].inUseNow()
      var cur = peakHeld.load
      while now > cur and not peakHeld.compareExchange(cur, now):
        discard
      g[].release()

proc cudaSettings(): GpuSettings =
  result = defaultGpuSettings()
  result.choice = gcCuda
  result.source = gsFlag

suite "resolveGpu (GPU-04)":
  test "defaults":
    let r = resolveGpu("", "", "")
    check r.choice == gcAuto
    check r.src == gsDefault
    check r.err == ""
  test "template":
    let r = resolveGpu("", "", "cpu")
    check r.choice == gcCpu
    check r.src == gsTemplate
  test "env beats template, case-insensitive":
    let r = resolveGpu("", "AUTO ", "cpu")
    check r.choice == gcAuto
    check r.src == gsEnv
  test "flag beats all":
    let r = resolveGpu("cpu", "auto", "cuda")
    check r.choice == gcCpu
    check r.src == gsFlag
  test "invalid env names its source":
    let r = resolveGpu("", "gpuu", "")
    check "HONEYCLIP_GPU='gpuu'" in r.err
    check "auto, cuda, coreml or cpu" in r.err
  test "invalid template":
    check resolveGpu("", "", "bogus").err.startsWith("gpu = 'bogus'")
  test "invalid flag":
    check resolveGpu("x", "", "").err.startsWith("--gpu 'x'")
  test "blank falls through":
    let r = resolveGpu("  ", " ", "cpu")
    check r.choice == gcCpu
    check r.src == gsTemplate
  test "platform check":
    when not (defined(macosx) and defined(arm64)):
      let r = resolveGpu("", "", "coreml")
      check "gpu = 'coreml'" in r.err
      check "CoreML is only available" in r.err
    else:
      check true
  test "problem field":
    check gpuProblemField(gsFlag) == "--gpu"
    check gpuProblemField(gsEnv) == "HONEYCLIP_GPU"
    check gpuProblemField(gsTemplate) == "gpu"

suite "shownValue":
  test "long value is cut":
    let v = repeat('a', 60)
    check shownValue(v) == repeat('a', 40) & "..."
  test "control chars hidden":
    check shownValue("\e[31m") == "?[31m"

suite "settings (GPU-04/05)":
  test "defaults":
    let r = resolveGpuSettings("", -1, "", "", "", "", "")
    check r.problems.len == 0
    check r.s.workersOverride == -1
    check r.s.reserveMiB == 1024
    check r.s.sessionMiB == 768
  test "flag workers beat env":
    let r = resolveGpuSettings("", 2, "", "5", "", "", "")
    check r.s.workersOverride == 2
    check r.s.overrideSource == "--gpu-workers"
  test "env workers zero":
    let r = resolveGpuSettings("", -1, "", "0", "", "", "")
    check r.s.workersOverride == 0
    check r.s.overrideSource == "HONEYCLIP_GPU_WORKERS"
  test "bad env workers":
    let r = resolveGpuSettings("", -1, "", "abc", "", "", "")
    check r.problems.len == 1
    check r.problems[0].field == "HONEYCLIP_GPU_WORKERS"
    check resolveGpuSettings("", -1, "", "-1", "", "", "").problems.len == 1
  test "reserve zero ok, session zero not":
    let a = resolveGpuSettings("", -1, "", "", "0", "", "")
    check a.problems.len == 0
    check a.s.reserveMiB == 0
    let b = resolveGpuSettings("", -1, "", "", "", "0", "")
    check b.problems.len == 1
    check b.problems[0].field == "HONEYCLIP_GPU_SESSION_MIB"
  test "gpu problems":
    let a = resolveGpuSettings("", -1, "nope", "", "", "", "")
    check a.problems[0].field == "HONEYCLIP_GPU"
    let b = resolveGpuSettings("", -1, "", "", "", "", "nope")
    check b.problems[0].field == "gpu"
  test "several problems":
    let r = resolveGpuSettings("", -1, "nope", "x", "y", "z", "")
    check r.problems.len == 4

suite "no-effect warning":
  test "cases":
    check gpuNoEffectWarning(gsFlag, false, false) == "gpu has no effect without engage"
    check gpuNoEffectWarning(gsTemplate, true, true) == "gpu has no effect with noFaces = true"
    check gpuNoEffectWarning(gsEnv, false, false) == ""
    check gpuNoEffectWarning(gsDefault, true, true) == ""
    check gpuNoEffectWarning(gsFlag, true, false) == ""

suite "gating":
  test "gpuIsGated":
    check not gpuIsGated(gcCpu)
    check not gpuIsGated(gcCoreml)
    check gpuIsGated(gcCuda)
    check gpuIsGated(gcAuto) == (platformAccelerator() == gcCuda)

suite "parseVramLine (GPU-05)":
  test "basic":
    check parseVramLine("19011, 23028") == (19011, 23028, true)
  test "several GPUs: the smallest free VRAM wins (WR-07)":
    check parseVramLine("19011, 23028\r\n8000, 12000\n") == (8000, 12000, true)
    check parseVramLine("0, 3000, 8192\n1, 20000, 24576\n") == (3000, 8192, true)
    check parseVramLine("0, 20000, 24576\r\n1, 3000, 8192\r\n2, 9000, 12288\r\n") ==
      (3000, 8192, true)
  test "index column":
    check parseVramLine("0, 19011, 23028") == (19011, 23028, true)
  test "pick selects a listed index, else smallest":
    let csv = "0, 20000, 24576\n1, 3000, 8192\n"
    check parseVramLine(csv, 0) == (20000, 24576, true)
    check parseVramLine(csv, 1) == (3000, 8192, true)
    check parseVramLine(csv, 7) == (3000, 8192, true)
    check parseVramLine("20000, 24576\n3000, 8192\n", 0) == (20000, 24576, true)
  test "one bad GPU line spoils the probe":
    check not parseVramLine("0, 20000, 24576\n1, [N/A], [N/A]\n").ok
    check not parseVramLine("0, 20000, 24576\n1, 2, 3, 4\n").ok
    check not parseVramLine("-1, 20000, 24576").ok
  test "selectedGpuIndex":
    check selectedGpuIndex("1", "PCI_BUS_ID") == 1
    check selectedGpuIndex(" 2,0 ", "pci_bus_id") == 2
    check selectedGpuIndex("1", "") == -1            # FASTEST_FIRST: unknown
    check selectedGpuIndex("1", "FASTEST_FIRST") == -1
    check selectedGpuIndex("", "PCI_BUS_ID") == -1
    check selectedGpuIndex("GPU-8c2f0e1a-1234", "PCI_BUS_ID") == -1
    check selectedGpuIndex("-1", "PCI_BUS_ID") == -1
    check vramFromProbe("0, 20000, 24576\n1, 3000, 8192\n", "",
                        selectedGpuIndex("0", "PCI_BUS_ID")).v == (20000, 24576, true)
    check vramFromProbe("0, 20000, 24576\n1, 3000, 8192\n", "",
                        selectedGpuIndex("0", "")).v == (3000, 8192, true)
  test "bad":
    check not parseVramLine("").ok
    check not parseVramLine("[N/A], [N/A]").ok
    check not parseVramLine("garbage").ok
  test "spaces":
    check parseVramLine(" 512 , 1024 ") == (512, 1024, true)

suite "cap math (GPU-05)":
  test "vram not binding":
    let r = cudaSlotsFrom(6, (19011, 23028, true), defaultGpuSettings())
    check r.slots == 6
    check "free VRAM 19011 MiB" in r.why
  test "vram binding":
    check cudaSlotsFrom(8, (3000, 8000, true), defaultGpuSettings()).slots == (3000 - 1024) div 768
  test "below reserve":
    check cudaSlotsFrom(8, (1000, 8000, true), defaultGpuSettings()).slots == 0
  test "override clamped":
    var s = defaultGpuSettings()
    s.workersOverride = 3
    s.overrideSource = "--gpu-workers"
    let r = cudaSlotsFrom(2, (0, 0, false), s)
    check r.slots == 2
    check "--gpu-workers" in r.why
    s.workersOverride = 0
    check cudaSlotsFrom(2, (0, 0, false), s).slots == 0
  test "no probe":
    let r = cudaSlotsFrom(4, (0, 0, false), defaultGpuSettings())
    check r.slots == 1
    check "nvidia-smi" in r.why
    check cudaSlotsFrom(1, (0, 0, false), defaultGpuSettings()).slots == 1
  test "probe failure reason reaches the plan line (WR-05)":
    let t = vramFromProbe("", "nvidia-smi timed out after 10s")
    check not t.v.ok
    let r = cudaSlotsFrom(4, t.v, defaultGpuSettings(), t.why)
    check r.slots == 1
    check r.why == "nvidia-smi timed out after 10s, conservative default of 1"
    let f = vramFromProbe("NVIDIA-SMI has failed because it couldn't communicate with the NVIDIA driver",
                          "nvidia-smi failed (exit code 9)")
    check not f.v.ok
    check f.why == "nvidia-smi failed (exit code 9)"
    let g = vramFromProbe("No devices were found", "")
    check not g.v.ok
    check g.why == "nvidia-smi output not understood"
    check vramFromProbe("19011, 23028", "") == ((19011, 23028, true), "")
  test "a hung probe is killed at the deadline (WR-05)":
    let slow = when defined(windows): findExeOnPath("ping") else: findExeOnPath("sleep")
    if slow.len == 0:
      skip()
    else:
      let args = when defined(windows): @["-n", "30", "127.0.0.1"] else: @["30"]
      let t0 = epochTime()
      let r = runProbe(slow, args, timeoutMs = 500)
      let took = epochTime() - t0
      check r.code == TimedOutCode
      check "timed out after" in r.err
      check took < 8.0
      let v = vramFromProbe(r.output, r.err)
      check not v.v.ok
      let c = cudaSlotsFrom(3, v.v, defaultGpuSettings(), v.why)
      check c.slots == NoProbeCudaSlots
      check "timed out" in c.why
  test "runProbe reports a non-zero exit":
    let tool = when defined(windows): findExeOnPath("cmd") else: findExeOnPath("false")
    if tool.len == 0:
      skip()
    else:
      let args = when defined(windows): @["/c", "exit 9"] else: newSeq[string]()
      let r = runProbe(tool, args)
      check r.code != 0
      check "failed (exit code" in r.err
  test "custom constants":
    var s = defaultGpuSettings()
    s.reserveMiB = 0
    s.sessionMiB = 1000
    check cudaSlotsFrom(8, (5000, 8000, true), s).slots == 5
    check cudaSlotsFrom(3, (5000, 8000, true), s).slots == 3
  test "computeCudaSlots uses the probe":
    var s = defaultGpuSettings()
    s.probe = fakeProbe
    check computeCudaSlots(4, s).slots == (4096 - 1024) div 768
  test "override never probes":
    var s = defaultGpuSettings()
    s.probe = fakeProbe
    s.workersOverride = 2
    s.overrideSource = "--gpu-workers"
    probeCalls.store(0)
    check computeCudaSlots(4, s).slots == 2
    check probeCalls.load == 0

suite "gate (GPU-05)":
  test "cap 2":
    var g: GpuGate
    initGpuGate(g, 2)
    check g.tryAcquire() == srGranted
    check g.tryAcquire() == srGranted
    check g.tryAcquire() == srFull
    g.release()
    check g.tryAcquire() == srGranted
  test "cap 0":
    var g: GpuGate
    initGpuGate(g, 0)
    check g.tryAcquire() == srFull
  test "close":
    var g: GpuGate
    initGpuGate(g, 2)
    check g.close()
    check not g.close()
    check g.tryAcquire() == srClosed
  test "16 threads never exceed cap":
    var g: GpuGate
    initGpuGate(g, 3)
    peakHeld.store(0)
    var ts: array[16, Thread[ptr GpuGate]]
    for i in 0 ..< 16: createThread(ts[i], hammer, addr g)
    joinThreads(ts)
    check peakHeld.load <= 3
    check peakHeld.load >= 1
    check g.inUseNow() == 0

suite "classifier (GPU-06)":
  const marked = "Error! [gpu-failure] --gpu cuda requested but CUDA is unavailable: x"
  test "marker":
    check isGpuFailure(marked, 1, gcCuda)
    check not isGpuFailure(marked, 1, gcCpu)
    check isGpuFailure("\e[31m\e[40m" & marked & "\e[0m", 1, gcCuda)
  test "non gpu":
    check not isGpuFailure("Error! Failed to open media file", 1, gcCuda)
    check not isGpuFailure("", 124, gcCuda)
    check not isGpuFailure("", 127, gcCuda)
  test "native crash":
    check isGpuFailure("", -1073741819, gcAuto, windows = true)
    check not isGpuFailure("", -1073741819, gcCpu, windows = true)
    check isGpuFailure("", 139, gcCuda, windows = false)
    check not isGpuFailure("", 139, gcCuda, windows = true)
  test "native crash classification table (WR-02)":
    # Windows NTSTATUS crash values
    check isNativeCrash(-1073741819, windows = true)        # 0xC0000005 access violation
    check isNativeCrash(int(0xC0000005'u32), windows = true) # same, unsigned spelling
    check isNativeCrash(-1073740791, windows = true)        # 0xC0000409 fast-fail
    check isNativeCrash(-1073741571, windows = true)        # 0xC00000FD stack overflow
    check isNativeCrash(-1073741795, windows = true)        # 0xC000001D illegal instruction
    # Windows: Ctrl-C and ordinary exits are not crashes
    check not isNativeCrash(-1073741510, windows = true)    # 0xC000013A STATUS_CONTROL_C_EXIT
    check not isNativeCrash(int(0xC000013A'u32), windows = true)
    check not isNativeCrash(int(0x40010005'u32), windows = true) # DBG_CONTROL_C
    for c in [0, 1, 2, 3, 124, 127, 255, 300]:
      check not isNativeCrash(c, windows = true)
    # POSIX: 128+signal and -signal for SIGILL/SIGABRT/SIGBUS/SIGFPE/SIGSEGV
    for sig in [4, 6, 7, 8, 11]:
      check isNativeCrash(128 + sig, windows = false)
      check isNativeCrash(-sig, windows = false)
    # POSIX: SIGINT (130), SIGKILL (137), SIGTERM (143), timeouts, errors
    for c in [0, 1, 2, 124, 127, 130, 137, 143, -2, -9, -15, 255]:
      check not isNativeCrash(c, windows = false)
    check not isNativeCrash(-1073741819, windows = false)
  test "cancel flag":
    check not cancelRequested()
    requestCancel()
    check cancelRequested()
  test "unavailable and fallback":
    check cudaUnavailable(marked)
    check not cudaUnavailable("[gpu-failure] --gpu cuda face detection failed mid-run: out of memory")
    check not cudaUnavailable("[gpu-failure] --gpu cuda requested but the face model is unavailable: x")
    check not cudaUnavailable("Error! --gpu cuda requested but the face model is unavailable: x")
    check not cudaUnavailable("CUDA is unavailable: x")  # no marker
  test "missing face model is not a GPU failure (WR-03)":
    let model = "Error! --gpu cuda requested but the face model is unavailable: download failed"
    check not isGpuFailure(model, 1, gcCuda)
    let e = newException(FaceModelUnavailable, "--gpu cuda requested but the face model is unavailable: x")
    check fatalBackendMessage(e) == e.msg
    check GpuFailureMarker notin fatalBackendMessage(e)
    let c = newException(BackendUnavailable, "--gpu cuda requested but CUDA is unavailable: x")
    check fatalBackendMessage(c) == GpuFailureMarker & " " & c.msg
    check cudaUnavailable("Error! " & fatalBackendMessage(c))
    check hasGpuFallback("[gpu-fallback] face detection fell back to CPU: CUDA unavailable: x")
    check not hasGpuFallback("nothing here")
  test "reason":
    check gpuFailureReason(marked, 1) == "--gpu cuda requested but CUDA is unavailable: x"
    check "0xC0000005" in gpuFailureReason("", -1073741819)

suite "formatters":
  test "plan":
    var s = cudaSettings()
    check formatGpuPlan(s, 4, 6, "free VRAM 19011 MiB, reserve 1024 MiB, 768 MiB per session") ==
      "[batch] GPU: cuda (from flag); CUDA slots 4 of 6 worker(s) (free VRAM 19011 MiB, reserve 1024 MiB, 768 MiB per session)"
    s.choice = gcCpu
    s.source = gsEnv
    check formatGpuPlan(s, 0, 6, "") ==
      "[batch] GPU: cpu (from HONEYCLIP_GPU); face detection does not use CUDA slots"
  test "lines":
    check overflowLine("a.mp4", 0) == "[batch] a.mp4: no free CUDA slot (cap 0); face detection on CPU"
    check closedLine("a.mp4") == "[batch] a.mp4: CUDA was unavailable earlier in this run; face detection on CPU"
    check retryLine("a.mp4", "r") == "[batch] a.mp4: GPU face detection failed (r); retrying on CPU"
  test "summary":
    check formatGpuSummary(0, 0, 0) == ""
    check formatGpuSummary(1, 2, 3) ==
      "[batch] GPU: 3 file(s) fell back to CPU (1 retried on CPU after a GPU failure, 2 recovered in-process); 3 ran on CPU (no free CUDA slot)"
    check formatGpuSummary(1, 0, 0) ==
      "[batch] GPU: 1 file(s) fell back to CPU (1 retried on CPU after a GPU failure, 0 recovered in-process)"
    check formatGpuSummary(0, 0, 2) == "[batch] GPU: 2 ran on CPU (no free CUDA slot)"
  test "summary: gate-closed and failed retries are separate (WR-04)":
    check formatGpuSummary(1, 0, 0, 99) ==
      "[batch] GPU: 1 file(s) fell back to CPU (1 retried on CPU after a GPU failure, 0 recovered in-process); 99 ran on CPU (CUDA unavailable earlier in this run)"
    check formatGpuSummary(0, 0, 0, 0, 1) ==
      "[batch] GPU: 1 failed on GPU and again on CPU"
    check formatGpuSummary(2, 1, 3, 4, 5) ==
      "[batch] GPU: 3 file(s) fell back to CPU (2 retried on CPU after a GPU failure, 1 recovered in-process); 5 failed on GPU and again on CPU; 3 ran on CPU (no free CUDA slot); 4 ran on CPU (CUDA unavailable earlier in this run)"
    check "no free CUDA slot" notin formatGpuSummary(0, 0, 0, 7)
  test "real nvidia-smi probe returns both columns":
    # Regression: outputStream.readAll returned only "15872" of "15872, 23028".
    if findExeOnPath("nvidia-smi").len == 0:
      skip()
    else:
      let v = probeVram()
      check v.ok
      check v.totalMiB >= v.freeMiB
      check v.totalMiB > 0
