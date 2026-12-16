## ONNX Runtime FFI wrapper
##
## One implementation for Windows, Linux and macOS. ONNX Runtime is loaded at
## run time by absolute path (HONEYCLIP_ORT_DIR, then the executable's
## directory); only its header is needed to compile (-d:enable_ort). The
## OrtApi function table is obtained through OrtGetApiBase found with
## std/dynlib, so there are no link-time ORT symbols.
##
## This module never prints. Callers (backend.nim, detectors) log reasons.

import std/strformat
import gpu_runtime

type
  OrtError* = object of CatchableError
    ## Exception raised when ONNX Runtime operation fails
    code*: int

  OrtProviderError* = object of OrtError
    ## An explicitly requested execution provider failed to append.
    ## The message is ONNX Runtime's own text (e.g. the missing cudnn64_9.dll).

  OrtEnv* = object
    ## ONNX Runtime environment (global context)
    handle: pointer

  OrtSession* = object
    ## Loaded ONNX model session
    handle: pointer

  OrtValue* = object
    ## Tensor value (input/output)
    handle: pointer

  OrtMemoryInfo* = object
    ## Memory allocation info
    handle: pointer

# Move-only: each owns a handle released in =destroy, so a copy would be a
# double release (or leave a dangling borrower). Copies are compile errors;
# pass by (non-sink) parameter or move instead.
proc `=copy`*(dest: var OrtEnv, src: OrtEnv) {.error: "OrtEnv is move-only".}
proc `=copy`*(dest: var OrtSession, src: OrtSession) {.error: "OrtSession is move-only".}
proc `=copy`*(dest: var OrtValue, src: OrtValue) {.error: "OrtValue is move-only".}

type
  CudaMemOptions* = object
    ## Extra ORT CUDA EP memory options (measured in 28-01-SUMMARY.md).
    arenaSameAsRequested*: bool  ## arena_extend_strategy=kSameAsRequested
    noMaxConvWorkspace*: bool    ## cudnn_conv_use_max_workspace=0
    gpuMemLimitMiB*: int         ## gpu_mem_limit in MiB; 0 = unset

const
  ArenaExtendKey = "arena_extend_strategy"
    ## ORT CUDA EP docs: default kNextPowerOfTwo overshoots the request.
  ArenaSameAsRequested = "kSameAsRequested"
    ## ORT CUDA EP docs: grow the arena by exactly the requested size.
  ConvMaxWorkspaceKey = "cudnn_conv_use_max_workspace"
    ## ORT CUDA EP docs: default 1 since ORT 1.14; 0 clamps conv workspace to 32 MB.
  GpuMemLimitKey = "gpu_mem_limit"
    ## ORT CUDA EP docs: caps the arena only; context and cuDNN/cuBLAS handles are outside it.
  NoCudaMemOptions* = CudaMemOptions()
  ProductionCudaMem* = NoCudaMemOptions

proc cudaMemKeyValues*(o: CudaMemOptions): seq[(string, string)] =
  ## Extra provider option pairs for `o`, fixed order: arena, workspace, limit.
  if o.arenaSameAsRequested: result.add (ArenaExtendKey, ArenaSameAsRequested)
  if o.noMaxConvWorkspace: result.add (ConvMaxWorkspaceKey, "0")
  if o.gpuMemLimitMiB > 0:
    result.add (GpuMemLimitKey, $(int64(o.gpuMemLimitMiB) * 1048576'i64))

var activeCudaMem = ProductionCudaMem

proc setCudaMemOptions*(o: CudaMemOptions) =
  ## Main thread only, before the first session is created.
  activeCudaMem = o

proc cudaMemOptions*(): CudaMemOptions = activeCudaMem

const NotCompiledReason* =
  "ONNX Runtime support not compiled in (run nimble fetchort, then rebuild)"

when not defined(enable_ort):
  # Stubs: same surface, every operation reports why ORT is unavailable.

  proc loadOrt*(): string = NotCompiledReason
  proc loadOrtFrom*(dirs: openArray[string]): string = NotCompiledReason
  proc ortAvailable*(): bool = false
  proc ortVersion*(): string = ""
  proc ortLibraryPath*(): string = ""
  proc prepareCudaSearchPath*() = discard

  proc initOrtEnv*(name: string = "honeyclip", logLevel: int = 3): OrtEnv =
    raise newException(OrtError, NotCompiledReason)

  proc `=destroy`*(env: var OrtEnv) = discard
  proc `=destroy`*(session: var OrtSession) = discard
  proc `=destroy`*(value: var OrtValue) = discard

  proc probeCuda*(env: OrtEnv): string = NotCompiledReason
  proc probeCoreml*(env: OrtEnv): string = NotCompiledReason

  proc loadModel*(env: OrtEnv, modelPath: string): OrtSession =
    raise newException(OrtError, NotCompiledReason)

  proc loadModelWithProviders*(env: OrtEnv, modelPath: string,
                               backend: GpuBackend): OrtSession =
    raise newException(OrtError, NotCompiledReason)

  proc loadModelWithProviders*(env: OrtEnv, modelPath: string,
                               backend: string): OrtSession =
    raise newException(OrtError, NotCompiledReason)

  proc createTensor*(data: ptr float32, shape: openArray[int64],
                     elemType: int = 1): OrtValue =
    raise newException(OrtError, NotCompiledReason)

  proc run*(session: OrtSession, inputs: openArray[OrtValue],
            inputNames: openArray[string],
            outputNames: openArray[string]): seq[OrtValue] =
    raise newException(OrtError, NotCompiledReason)

  proc tensorElementCount*(value: OrtValue): int =
    raise newException(OrtError, NotCompiledReason)

  proc getTensorData*[T](value: OrtValue): ptr UncheckedArray[T] =
    raise newException(OrtError, NotCompiledReason)

else:
  import std/[dynlib, os, strutils]
  when defined(windows):
    import std/widestrs

  # Struct layouts come from the real header; field names must match it.
  type
    OrtStatus {.importc, header: "onnxruntime_c_api.h".} = object
    OrtApiBase {.importc, header: "onnxruntime_c_api.h".} = object
      GetApi*: proc(version: uint32): ptr OrtApi {.cdecl.}
      GetVersionString*: proc(): cstring {.cdecl.}
    OrtApi {.importc, header: "onnxruntime_c_api.h".} = object
      CreateEnv*: proc(logLevel: cint, logid: cstring, env: ptr pointer): ptr OrtStatus {.cdecl.}
      ReleaseEnv*: proc(env: pointer) {.cdecl.}
      CreateSession*: proc(env: pointer, modelPath: pointer, options: pointer,
                           session: ptr pointer): ptr OrtStatus {.cdecl.}
      ReleaseSession*: proc(session: pointer) {.cdecl.}
      CreateSessionOptions*: proc(options: ptr pointer): ptr OrtStatus {.cdecl.}
      ReleaseSessionOptions*: proc(options: pointer) {.cdecl.}
      CreateCpuMemoryInfo*: proc(allocType: cint, memType: cint,
                                 info: ptr pointer): ptr OrtStatus {.cdecl.}
      ReleaseMemoryInfo*: proc(info: pointer) {.cdecl.}
      CreateTensorWithDataAsOrtValue*: proc(
        info: pointer, data: pointer, dataLen: csize_t,
        shape: ptr int64, shapeLen: csize_t, elemType: cint,
        value: ptr pointer): ptr OrtStatus {.cdecl.}
      ReleaseValue*: proc(value: pointer) {.cdecl.}
      Run*: proc(session: pointer, runOptions: pointer,
                 inputNames: ptr cstring, inputs: ptr pointer, inputCount: csize_t,
                 outputNames: ptr cstring, outputCount: csize_t,
                 outputs: ptr pointer): ptr OrtStatus {.cdecl.}
      GetTensorMutableData*: proc(value: pointer, data: ptr pointer): ptr OrtStatus {.cdecl.}
      GetTensorTypeAndShape*: proc(value: pointer, info: ptr pointer): ptr OrtStatus {.cdecl.}
      GetTensorShapeElementCount*: proc(info: pointer, count: ptr csize_t): ptr OrtStatus {.cdecl.}
      ReleaseTensorTypeAndShapeInfo*: proc(info: pointer) {.cdecl.}
      GetErrorMessage*: proc(status: ptr OrtStatus): cstring {.cdecl.}
      ReleaseStatus*: proc(status: ptr OrtStatus) {.cdecl.}
      CreateCUDAProviderOptions*: proc(o: ptr pointer): ptr OrtStatus {.cdecl.}
      UpdateCUDAProviderOptions*: proc(o: pointer, keys: ptr cstring,
                                       values: ptr cstring,
                                       n: csize_t): ptr OrtStatus {.cdecl.}
      SessionOptionsAppendExecutionProvider_CUDA_V2*: proc(
        opts: pointer, cuda: pointer): ptr OrtStatus {.cdecl.}
      ReleaseCUDAProviderOptions*: proc(o: pointer) {.cdecl.}

  const OrtApiVersion = 30'u32  # ORT_API_VERSION of the pinned 1.30.x header

  var
    ortLib: LibHandle
    g_ort: ptr OrtApi
    ortBase: ptr OrtApiBase
    ortLoadReason: string
    ortLoadTried: bool
    ortLoadedPath: string

  proc libNames(): seq[string] =
    when defined(windows): @["onnxruntime.dll"]
    elif defined(macosx): @["libonnxruntime.dylib", "libonnxruntime.1.30.1.dylib"]
    else: @["libonnxruntime.so.1", "libonnxruntime.so"]

  when defined(windows):
    proc SetDllDirectoryW(path: ptr uint16): int32
      {.stdcall, dynlib: "kernel32", importc: "SetDllDirectoryW".}

  var dllSearchHardened = false

  proc hardenDllSearch() =
    ## Windows, once, before ORT or any provider DLL is loaded. An empty
    ## SetDllDirectoryW removes the current directory from the standard and
    ## LOAD_WITH_ALTERED_SEARCH_PATH search orders, so a cublas64_12.dll or
    ## cudnn64_9.dll planted where honeyclip is run is never loaded when the
    ## CUDA provider resolves its dependencies (PATH entries still apply).
    when defined(windows):
      if dllSearchHardened: return
      dllSearchHardened = true
      var empty = [0'u16]
      discard SetDllDirectoryW(addr empty[0])
    else:
      discard

  proc loadOrtFrom*(dirs: openArray[string]): string =
    ## Try each directory (absolute paths only, never a bare library name).
    ## Does not use the cached result of loadOrt. "" on success, else reason.
    hardenDllSearch()
    var tried: seq[string]
    var lastErr = ""
    for d in dirs:
      if d.len == 0: continue
      let dir = absolutePath(d)
      for n in libNames():
        let p = dir / n
        if not fileExists(p): continue
        tried.add p
        let lib = loadLib(p)
        if lib == nil:
          lastErr = &"could not load {p}"
          continue
        # symAddr("OrtGetApiBase"): no link-time ORT symbols
        let getBase = cast[proc(): ptr OrtApiBase {.cdecl.}](
          symAddr(lib, "OrtGetApiBase"))
        if getBase == nil:
          lastErr = &"{p} does not export OrtGetApiBase"
          unloadLib(lib)
          continue
        let base = getBase()
        let api = base.GetApi(OrtApiVersion)
        if api == nil:
          lastErr = &"ONNX Runtime at {p} is older than 1.30 (this build needs 1.30.x)"
          unloadLib(lib)
          continue
        if g_ort == nil:
          ortLib = lib
          ortBase = base
          g_ort = api
          ortLoadedPath = p
        return ""
    if lastErr.len > 0: return lastErr
    var looked: seq[string]
    for d in dirs:
      if d.len > 0: looked.add absolutePath(d)
    result = "ONNX Runtime library not found (looked in: " &
             looked.join(", ") & ")"

  proc loadOrt*(): string =
    ## Idempotent. "" when ORT is loaded, else the reason it is not.
    if ortLoadTried: return ortLoadReason
    ortLoadTried = true
    var dirs: seq[string]
    let envDir = getEnv("HONEYCLIP_ORT_DIR")
    if envDir.len > 0: dirs.add envDir
    dirs.add getAppDir()
    ortLoadReason = loadOrtFrom(dirs)
    result = ortLoadReason

  proc ortAvailable*(): bool = loadOrt() == ""

  proc ortVersion*(): string =
    if g_ort == nil: "" else: $ortBase.GetVersionString()

  proc ortLibraryPath*(): string = ortLoadedPath

  proc getApi(): ptr OrtApi =
    let r = loadOrt()
    if r.len > 0: raise newException(OrtError, r)
    g_ort

  proc takeMsg(api: ptr OrtApi, st: ptr OrtStatus): string =
    ## Message of a non-nil status (released); "" for nil.
    if st == nil: return ""
    result = $api.GetErrorMessage(st)
    api.ReleaseStatus(st)
    if result.len == 0: result = "unknown ONNX Runtime error"

  proc checkOrt(status: ptr OrtStatus) =
    if status != nil:
      let msg = takeMsg(getApi(), status)
      raise newException(OrtError, "ONNX Runtime error: " & msg)

  proc initOrtEnv*(name: string = "honeyclip", logLevel: int = 3): OrtEnv =
    ## Initialize ONNX Runtime environment (do this once at startup)
    let api = getApi()
    var handle: pointer
    checkOrt(api.CreateEnv(logLevel.cint, name.cstring, addr handle))
    result.handle = handle

  proc `=destroy`*(env: var OrtEnv) =
    if env.handle != nil and g_ort != nil:
      g_ort.ReleaseEnv(env.handle)
    env.handle = nil

  proc `=destroy`*(session: var OrtSession) =
    if session.handle != nil and g_ort != nil:
      g_ort.ReleaseSession(session.handle)
    session.handle = nil

  proc `=destroy`*(value: var OrtValue) =
    if value.handle != nil and g_ort != nil:
      g_ort.ReleaseValue(value.handle)
    value.handle = nil


  # --- execution providers -------------------------------------------------

  var cudaPathPrepared = false

  proc prepareCudaSearchPath*() =
    ## Windows only, once. ORT loads onnxruntime_providers_cuda.dll from its own
    ## directory and that DLL's CUDA/cuDNN dependencies through the normal
    ## Windows search order, which includes PATH (CUDA_PATH alone is not
    ## consulted). Prepend existing HONEYCLIP_CUDA_DIR, %CUDA_PATH%\bin and the
    ## ORT directory.
    when defined(windows):
      hardenDllSearch()  # the CWD must never be searched for CUDA/cuDNN DLLs
      if cudaPathPrepared: return
      cudaPathPrepared = true
      var prefix: seq[string]
      let cd = getEnv("HONEYCLIP_CUDA_DIR")
      if cd.len > 0 and dirExists(cd): prefix.add absolutePath(cd)
      let cp = getEnv("CUDA_PATH")
      if cp.len > 0 and dirExists(cp / "bin"): prefix.add absolutePath(cp / "bin")
      if ortLoadedPath.len > 0: prefix.add parentDir(ortLoadedPath)
      if prefix.len > 0:
        putEnv("PATH", prefix.join(";") & ";" & getEnv("PATH"))
    else:
      discard

  proc appendCuda(api: ptr OrtApi, opts: pointer, mem: CudaMemOptions): string =
    ## "" on success, else ORT's message.
    var cuda: pointer
    var msg = takeMsg(api, api.CreateCUDAProviderOptions(addr cuda))
    if msg.len > 0: return msg
    defer: api.ReleaseCUDAProviderOptions(cuda)
    var pairs = @[("device_id", "0"), ("use_tf32", "0"),
                  ("cudnn_conv_algo_search", "HEURISTIC")]
    pairs.add cudaMemKeyValues(mem)  # `pairs` keeps the strings alive below
    var keys, vals: seq[cstring]
    for i in 0 ..< pairs.len:  # index `pairs` itself: no loop-variable copies (IN-01)
      keys.add pairs[i][0].cstring
      vals.add pairs[i][1].cstring
    msg = takeMsg(api, api.UpdateCUDAProviderOptions(
      cuda, addr keys[0], addr vals[0], keys.len.csize_t))
    if msg.len > 0: return msg
    result = takeMsg(api, api.SessionOptionsAppendExecutionProvider_CUDA_V2(opts, cuda))

  proc appendCoreml(opts: pointer): string =
    when defined(macosx):
      let fn = cast[proc(o: pointer, flags: uint32): ptr OrtStatus {.cdecl.}](
        symAddr(ortLib, "OrtSessionOptionsAppendExecutionProvider_CoreML"))
      if fn == nil:
        return "CoreML provider not present in this ONNX Runtime build"
      result = takeMsg(g_ort, fn(opts, 0'u32))
    else:
      result = "CoreML is only available on macOS (Apple Silicon)"

  proc newOptions(api: ptr OrtApi): pointer =
    checkOrt(api.CreateSessionOptions(addr result))

  proc probeWith(backend: GpuBackend): string =
    let r = loadOrt()
    if r.len > 0: return r
    when defined(macosx):
      if backend == CUDA: return "CUDA is not available on macOS"
    if backend == CUDA: prepareCudaSearchPath()
    let api = g_ort
    var opts: pointer
    let m = takeMsg(api, api.CreateSessionOptions(addr opts))
    if m.len > 0: return m
    defer: api.ReleaseSessionOptions(opts)
    case backend
    of CUDA: result = appendCuda(api, opts, activeCudaMem)
    of CoreML: result = appendCoreml(opts)
    of CPU: result = ""

  proc probeCuda*(env: OrtEnv): string =
    ## "" when the CUDA provider can be appended, else ORT's reason.
    probeWith(CUDA)

  proc probeCoreml*(env: OrtEnv): string =
    probeWith(CoreML)

  proc createSession(env: OrtEnv, modelPath: string, opts: pointer): OrtSession =
    let api = getApi()
    var handle: pointer
    when defined(windows):
      let w = newWideCString(modelPath)
      checkOrt(api.CreateSession(env.handle, cast[pointer](w[0].addr), opts, addr handle))
    else:
      checkOrt(api.CreateSession(env.handle, cast[pointer](modelPath.cstring), opts, addr handle))
    result.handle = handle

  proc loadModelWithProviders*(env: OrtEnv, modelPath: string,
                               backend: GpuBackend): OrtSession =
    ## CPU is always the base provider. CUDA/CoreML append failures raise
    ## OrtProviderError with ORT's message; there is no silent fallback.
    let api = getApi()
    let opts = newOptions(api)
    defer: api.ReleaseSessionOptions(opts)
    case backend
    of CUDA:
      when defined(macosx):
        raise newException(OrtProviderError, "CUDA is not available on macOS")
      else:
        prepareCudaSearchPath()
        let m = appendCuda(api, opts, activeCudaMem)
        if m.len > 0: raise newException(OrtProviderError, m)
    of CoreML:
      let m = appendCoreml(opts)
      if m.len > 0: raise newException(OrtProviderError, m)
    of CPU: discard
    result = createSession(env, modelPath, opts)

  proc loadModelWithProviders*(env: OrtEnv, modelPath: string,
                               backend: string): OrtSession =
    ## Compat overload: "cuda" / "coreml" / "cpu".
    let b = case backend.toLowerAscii
      of "cuda": CUDA
      of "coreml": CoreML
      of "cpu": CPU
      else: raise newException(OrtError, &"Unknown backend '{backend}'")
    loadModelWithProviders(env, modelPath, b)

  proc loadModel*(env: OrtEnv, modelPath: string): OrtSession =
    ## CPU-only session.
    loadModelWithProviders(env, modelPath, CPU)

  proc createTensor*(data: ptr float32, shape: openArray[int64],
                     elemType: int = 1): OrtValue =
    ## Create input tensor over caller-owned float32 memory (not copied).
    let api = getApi()
    var memInfoHandle: pointer
    checkOrt(api.CreateCpuMemoryInfo(1, 0, addr memInfoHandle))
    defer:
      if memInfoHandle != nil:
        api.ReleaseMemoryInfo(memInfoHandle)

    var totalElements: int64 = 1
    for dim in shape:
      totalElements *= dim

    var handle: pointer
    checkOrt(api.CreateTensorWithDataAsOrtValue(
      memInfoHandle, data,
      (totalElements * sizeof(float32)).csize_t,
      cast[ptr int64](unsafeAddr shape[0]),
      shape.len.csize_t, elemType.cint, addr handle))
    result.handle = handle

  proc run*(session: OrtSession, inputs: openArray[OrtValue],
            inputNames: openArray[string],
            outputNames: openArray[string]): seq[OrtValue] =
    ## Run inference on the model
    if inputs.len != inputNames.len:
      raise newException(ValueError,
        &"Input count mismatch: {inputs.len} tensors but {inputNames.len} names")

    let api = getApi()
    var inputNamesCStr = newSeq[cstring](inputNames.len)
    for i, name in inputNames:
      inputNamesCStr[i] = name.cstring
    var outputNamesCStr = newSeq[cstring](outputNames.len)
    for i, name in outputNames:
      outputNamesCStr[i] = name.cstring
    var inputHandles = newSeq[pointer](inputs.len)
    for i in 0 ..< inputs.len:
      inputHandles[i] = inputs[i].handle  # raw handles: no OrtValue copies
    var outputHandles = newSeq[pointer](outputNames.len)

    checkOrt(api.Run(
      session.handle, nil,
      cast[ptr cstring](addr inputNamesCStr[0]),
      cast[ptr pointer](addr inputHandles[0]),
      inputs.len.csize_t,
      cast[ptr cstring](addr outputNamesCStr[0]),
      outputNames.len.csize_t,
      cast[ptr pointer](addr outputHandles[0])))

    result = newSeq[OrtValue](outputNames.len)
    for i in 0 ..< outputNames.len:
      result[i] = OrtValue(handle: outputHandles[i])

  proc tensorElementCount*(value: OrtValue): int =
    ## Number of elements in a tensor value (product of its shape).
    let api = getApi()
    var info: pointer
    checkOrt(api.GetTensorTypeAndShape(value.handle, addr info))
    defer: api.ReleaseTensorTypeAndShapeInfo(info)
    var n: csize_t
    checkOrt(api.GetTensorShapeElementCount(info, addr n))
    result = int(n)

  proc getTensorData*[T](value: OrtValue): ptr UncheckedArray[T] =
    let api = getApi()
    var dataPtr: pointer
    checkOrt(api.GetTensorMutableData(value.handle, addr dataPtr))
    result = cast[ptr UncheckedArray[T]](dataPtr)
