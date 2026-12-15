## Pure unit test of the CUDA memory option key/value pairs (no GPU needed).
import std/unittest
import ml/onnx

suite "cudaMemKeyValues":
  test "none is empty":
    check cudaMemKeyValues(NoCudaMemOptions).len == 0
  test "arena only":
    check cudaMemKeyValues(CudaMemOptions(arenaSameAsRequested: true)) ==
      @[("arena_extend_strategy", "kSameAsRequested")]
  test "workspace only":
    check cudaMemKeyValues(CudaMemOptions(noMaxConvWorkspace: true)) ==
      @[("cudnn_conv_use_max_workspace", "0")]
  test "both plus limit, fixed order":
    check cudaMemKeyValues(CudaMemOptions(arenaSameAsRequested: true,
        noMaxConvWorkspace: true, gpuMemLimitMiB: 512)) ==
      @[("arena_extend_strategy", "kSameAsRequested"),
        ("cudnn_conv_use_max_workspace", "0"),
        ("gpu_mem_limit", "536870912")]
  test "set/get round trip":
    let saved = cudaMemOptions()
    let o = CudaMemOptions(noMaxConvWorkspace: true, gpuMemLimitMiB: 64)
    setCudaMemOptions(o)
    check cudaMemOptions() == o
    setCudaMemOptions(saved)
  test "production is a const":
    const p = ProductionCudaMem
    check p.gpuMemLimitMiB >= 0
