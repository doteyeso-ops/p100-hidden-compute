// project-gp100 :: GP100 microbenchmark suite (read-only, bounded, non-destructive)
//
// Measures sustained throughput for FP32 / FP64 / packed-FP16 / INT arithmetic,
// global-memory, L2 and shared-memory bandwidth, kernel launch latency, and
// concurrent-kernel overlap.  For every arithmetic test it additionally derives
// the *effective number of Streaming Multiprocessors* that contributed:
//
//   SMs_effective = achieved_FLOPs_per_second / (flops_per_SM_per_cycle * SM_clock)
//
// flops_per_SM_per_cycle is the architectural hard ceiling (GP100: 128 FP32,
// 64 FP64, 256 FP16 via packed half2).  If the GPU were secretly running more
// than the 56 driver-reported SMs, SMs_effective would come out measurably > 56.
// If the driver were rate-limiting, the ratio to spec would collapse.
//
// Build: nvcc -O3 -arch=sm_60 -lineinfo bench.cu -o bench -lcublas
// Usage: ./bench [--json out.json] [--quick]
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <cuda.h>
#include <cuda_runtime.h>
#include <cublas_v2.h>
#include <cuda_fp16.h>
#include <vector>
#include <string>
#include <algorithm>
#include <numeric>
#include <chrono>
#include <cstdarg>

#define CK(x) do { cudaError_t e = (x); if (e != cudaSuccess) { \
  printf("CUDA ERROR %s at %s:%d -> %s\n", #x, __FILE__, __LINE__, cudaGetErrorString(e)); \
  exit(2);} } while (0)

static std::string g_json;
static void jadd(const char *fmt, ...) {
  char buf[4096]; va_list ap; va_start(ap, fmt);
  vsnprintf(buf, sizeof buf, fmt, ap); va_end(ap);
  g_json += buf;
}

// ------------------------------------------------------------------ kernels
// 8 independent accumulators per thread -> hides FMA latency, keeps all
// FP32 pipes fed.  Volatile sink prevents dead-code elimination.
__global__ void k_fma_f32(float *out, int iters) {
  float a0 = threadIdx.x * 1e-7f + 1.0f, a1 = a0 + 0.1f, a2 = a0 + 0.2f, a3 = a0 + 0.3f;
  float a4 = a0 + 0.4f, a5 = a0 + 0.5f, a6 = a0 + 0.6f, a7 = a0 + 0.7f;
  const float b = 1.0000001f, c = 1e-9f;
  long long t0 = clock64();
  for (int i = 0; i < iters; ++i) {
    a0 = fmaf(a0, b, c); a1 = fmaf(a1, b, c); a2 = fmaf(a2, b, c); a3 = fmaf(a3, b, c);
    a4 = fmaf(a4, b, c); a5 = fmaf(a5, b, c); a6 = fmaf(a6, b, c); a7 = fmaf(a7, b, c);
  }
  long long t1 = clock64();
  float s = a0 + a1 + a2 + a3 + a4 + a5 + a6 + a7;
  if (s == -1.0f) out[0] = s;               // never true; keeps code alive
  if (blockIdx.x == 0 && threadIdx.x == 0) out[1] = (float)(t1 - t0); // cycles
}

__global__ void k_fma_f64(double *out, int iters) {
  double a0 = threadIdx.x * 1e-7 + 1.0, a1 = a0 + 0.1, a2 = a0 + 0.2, a3 = a0 + 0.3;
  double a4 = a0 + 0.4, a5 = a0 + 0.5, a6 = a0 + 0.6, a7 = a0 + 0.7;
  const double b = 1.0000001, c = 1e-12;
  long long t0 = clock64();
  for (int i = 0; i < iters; ++i) {
    a0 = fma(a0, b, c); a1 = fma(a1, b, c); a2 = fma(a2, b, c); a3 = fma(a3, b, c);
    a4 = fma(a4, b, c); a5 = fma(a5, b, c); a6 = fma(a6, b, c); a7 = fma(a7, b, c);
  }
  long long t1 = clock64();
  double s = a0 + a1 + a2 + a3 + a4 + a5 + a6 + a7;
  if (s == -1.0) out[0] = s;
  if (blockIdx.x == 0 && threadIdx.x == 0) out[1] = (double)(t1 - t0);
}

// packed half2 FMA: 4 FLOPs per instruction (2 lanes x mul+add)
__global__ void k_fma_f16x2(float *out, int iters) {
  __half2 a0 = __float2half2_rn(threadIdx.x * 1e-4f + 1.0f), a1 = a0, a2 = a0, a3 = a0;
  __half2 a4 = a0, a5 = a0, a6 = a0, a7 = a0;
  // NOTE: constants must not round-trip to {1.0, 0.0} in binary16, otherwise the
  // compiler strength-reduces the FMA to a packed ADD and the test measures the
  // wrong pipe.  1.5 and 0.25 are exact in fp16 and cannot be folded.
  const __half2 b = __float2half2_rn(1.5f), c = __float2half2_rn(0.25f);
  long long t0 = clock64();
  for (int i = 0; i < iters; ++i) {
    a0 = __hfma2(a0, b, c); a1 = __hfma2(a1, b, c); a2 = __hfma2(a2, b, c); a3 = __hfma2(a3, b, c);
    a4 = __hfma2(a4, b, c); a5 = __hfma2(a5, b, c); a6 = __hfma2(a6, b, c); a7 = __hfma2(a7, b, c);
  }
  long long t1 = clock64();
  float s = __low2float(a0) + __low2float(a1) + __low2float(a2) + __low2float(a3) +
            __low2float(a4) + __low2float(a5) + __low2float(a6) + __low2float(a7);
  if (s == -1.0f) out[0] = s;
  if (blockIdx.x == 0 && threadIdx.x == 0) out[1] = (float)(t1 - t0);
}

// INT32: IMAD (multiply-add) — 2 IOPS per instruction on GP100
__global__ void k_imad_i32(int *out, int iters) {
  int a0 = threadIdx.x + 1, a1 = a0 + 1, a2 = a0 + 2, a3 = a0 + 3;
  int a4 = a0 + 4, a5 = a0 + 5, a6 = a0 + 6, a7 = a0 + 7;
  const int b = 1000003, c = 7;
  long long t0 = clock64();
  for (int i = 0; i < iters; ++i) {
    a0 = a0 * b + c; a1 = a1 * b + c; a2 = a2 * b + c; a3 = a3 * b + c;
    a4 = a4 * b + c; a5 = a5 * b + c; a6 = a6 * b + c; a7 = a7 * b + c;
  }
  long long t1 = clock64();
  int s = a0 ^ a1 ^ a2 ^ a3 ^ a4 ^ a5 ^ a6 ^ a7;
  if (s == -12345) out[0] = s;
  if (blockIdx.x == 0 && threadIdx.x == 0) out[1] = (int)(t1 - t0);
}

// global memory: read-only streaming (float4)
__global__ void k_mem_read(const float4 *__restrict__ in, float *out, size_t n4) {
  size_t i = blockIdx.x * (size_t)blockDim.x + threadIdx.x;
  size_t stride = (size_t)gridDim.x * blockDim.x;
  float4 acc = make_float4(0, 0, 0, 0);
  for (; i < n4; i += stride) {
    float4 v = in[i];
    acc.x += v.x; acc.y += v.y; acc.z += v.z; acc.w += v.w;
  }
  float s = acc.x + acc.y + acc.z + acc.w;
  if (s == -1e30f) out[0] = s;
}

// global memory: copy (read + write)  -> effective bandwidth = 2 * bytes
__global__ void k_mem_copy(const float4 *__restrict__ in, float4 *__restrict__ o, size_t n4) {
  size_t i = blockIdx.x * (size_t)blockDim.x + threadIdx.x;
  size_t stride = (size_t)gridDim.x * blockDim.x;
  for (; i < n4; i += stride) o[i] = in[i];
}

// L2-resident read: 4 MiB working set
__global__ void k_l2_read(const float4 *__restrict__ in, float *out, size_t n4, int reps) {
  float4 acc = make_float4(0, 0, 0, 0);
  size_t stride = (size_t)gridDim.x * blockDim.x;
  for (int r = 0; r < reps; ++r) {
    for (size_t i = blockIdx.x * (size_t)blockDim.x + threadIdx.x; i < n4; i += stride) {
      float4 v = in[i];
      acc.x += v.x; acc.y += v.y; acc.z += v.z; acc.w += v.w;
    }
  }
  float s = acc.x + acc.y + acc.z + acc.w;
  if (s == -1e30f) out[0] = s;
}

// shared memory bandwidth: repeatedly walk an SM-resident buffer
__global__ void k_smem(float *out, int iters) {
  extern __shared__ float s[];
  const int n = 4096;                     // 16 KiB
  for (int i = threadIdx.x; i < n; i += blockDim.x) s[i] = i * 1e-3f;
  __syncthreads();
  float acc = 0.f;
  int idx = threadIdx.x;
  long long t0 = clock64();
  for (int it = 0; it < iters; ++it) {
    // 8 independent shared loads, bank-conflict-free stride
    acc += s[idx];            acc += s[idx + 512];
    acc += s[idx + 1024];     acc += s[idx + 1536];
    acc += s[idx + 2048];     acc += s[idx + 2560];
    acc += s[idx + 3072];     acc += s[idx + 3584];
    idx = (idx + 1) & 511;
  }
  long long t1 = clock64();
  if (acc == -1.f) out[0] = acc;
  if (blockIdx.x == 0 && threadIdx.x == 0) out[1] = (float)(t1 - t0);
  out[2] = s[threadIdx.x];
}

__global__ void k_empty() { }

__global__ void k_spin(float *out, long long cycles) {
  long long t0 = clock64();
  while (clock64() - t0 < cycles) {}
  if (out) out[0] = 1.f;
}

// ------------------------------------------------------------------ helpers
struct Stat { double median, mean, min, max, sd; };

static double now_s() {
  using namespace std::chrono;
  return duration_cast<duration<double>>(steady_clock::now().time_since_epoch()).count();
}

template <typename F>
static Stat timeit(F fn, int reps) {
  std::vector<double> v;
  fn();                                    // warm-up
  for (int i = 0; i < reps; ++i) {
    double t0 = now_s(); fn(); v.push_back(now_s() - t0);
  }
  Stat s{}; std::sort(v.begin(), v.end());
  s.median = v[v.size() / 2];
  s.mean = std::accumulate(v.begin(), v.end(), 0.0) / v.size();
  s.min = v.front(); s.max = v.back();
  double acc = 0; for (double x : v) acc += (x - s.mean) * (x - s.mean);
  s.sd = std::sqrt(acc / v.size());
  return s;
}

// run a kernel a few times with events -> best (min) seconds, least noise
template <typename F>
static double best_time(F launch, int reps) {
  cudaEvent_t a, b; CK(cudaEventCreate(&a)); CK(cudaEventCreate(&b));
  launch(); CK(cudaDeviceSynchronize());
  double best = 1e30;
  for (int i = 0; i < reps; ++i) {
    CK(cudaEventRecord(a));
    launch();
    CK(cudaEventRecord(b));
    CK(cudaEventSynchronize(b));
    float ms = 0; CK(cudaEventElapsedTime(&ms, a, b));
    best = std::min(best, (double)ms / 1000.0);
  }
  cudaEventDestroy(a); cudaEventDestroy(b);
  return best;
}

int main(int argc, char **argv) {
  bool quick = false; const char *json_out = "bench-results.json";
  for (int i = 1; i < argc; ++i) {
    if (!strcmp(argv[i], "--quick")) quick = true;
    else if (!strcmp(argv[i], "--json") && i + 1 < argc) json_out = argv[++i];
  }
  const int REPS = quick ? 3 : 7;
  const int ITERS = quick ? 20000 : 60000;

  cudaDeviceProp p{}; CK(cudaGetDeviceProperties(&p, 0));
  int drv = 0, rt = 0; CK(cudaDriverGetVersion(&drv)); CK(cudaRuntimeGetVersion(&rt));

  printf("=== device ===\n");
  printf("%-34s %s\n", "name", p.name);
  printf("%-34s %d.%d\n", "compute capability", p.major, p.minor);
  printf("%-34s %d\n", "multiProcessorCount", p.multiProcessorCount);
  printf("%-34s %d\n", "maxThreadsPerMultiProcessor", p.maxThreadsPerMultiProcessor);
  printf("%-34s %d\n", "regsPerMultiprocessor", p.regsPerMultiprocessor);
  printf("%-34s %zu\n", "sharedMemPerMultiprocessor", p.sharedMemPerMultiprocessor);
  printf("%-34s %d\n", "warpSize", p.warpSize);
  printf("%-34s %d\n", "memoryClockRate(kHz)", p.memoryClockRate);
  printf("%-34s %d\n", "memoryBusWidth(bits)", p.memoryBusWidth);
  printf("%-34s %d\n", "l2CacheSize(bytes)", p.l2CacheSize);
  printf("%-34s %d\n", "clockRate(kHz)", p.clockRate);
  printf("%-34s %d\n", "persistingL2CacheMaxSize", (int)p.persistingL2CacheMaxSize);
  printf("%-34s %d\n", "concurrentKernels", p.concurrentKernels);
  printf("%-34s %d\n", "canMapHostMemory", p.canMapHostMemory);
  printf("%-34s %d\n", "unifiedAddressing", p.unifiedAddressing);
  printf("%-34s %d\n", "managedMemory", p.managedMemory);
  printf("%-34s %d\n", "eccEnabled", p.ECCEnabled);
  printf("%-34s %d\n", "tccDriver", p.tccDriver);
  printf("%-34s 0x%x\n", "pciDeviceID", p.pciDeviceID);
  printf("%-34s %d:%d.%d\n", "pci bus", p.pciDomainID, p.pciBusID, p.pciDeviceID);
  printf("%-34s %d / %d bits\n", "global L1/L2", p.l2CacheSize, 0);
  printf("%-34s %d / %d\n", "driver/runtime CUDA", drv / 1000, rt / 1000);
  printf("%-34s %d\n", "singleToDoublePrecisionPerfRatio", p.singleToDoublePrecisionPerfRatio);
  printf("%-34s %d\n", "asyncEngineCount", p.asyncEngineCount);
  printf("%-34s %d\n", "streamPrioritiesSupported", p.streamPrioritiesSupported);

  jadd("{\n  \"device\": {\"name\": \"%s\", \"cc\": \"%d.%d\", \"sm_count\": %d, \"regs_per_sm\": %d, "
       "\"smem_per_sm\": %zu, \"warp\": %d, \"l2\": %d, \"mem_bus_bits\": %d, "
       "\"mem_clock_khz\": %d, \"nominal_clock_khz\": %d, \"ecc\": %d, "
       "\"pci_id\": \"0x%x\", \"single_double_ratio\": %d},\n",
       p.name, p.major, p.minor, p.multiProcessorCount, p.regsPerMultiprocessor,
       p.sharedMemPerMultiprocessor, p.warpSize, p.l2CacheSize, p.memoryBusWidth,
       p.memoryClockRate, p.clockRate, (int)p.ECCEnabled, p.pciDeviceID,
       p.singleToDoublePrecisionPerfRatio);

  const int blocks = p.multiProcessorCount * 8;      // plenty to fill every SM
  const int threads = 1024;
  const double nthreads = (double)blocks * threads;

  float *d_f; double *d_d; int *d_i; float4 *d_a, *d_b;
  CK(cudaMalloc(&d_f, 4096)); CK(cudaMalloc(&d_d, 4096)); CK(cudaMalloc(&d_i, 4096));
  size_t big = (size_t)1024 * 1024 * 1024;             // 1 GiB for streaming
  CK(cudaMalloc(&d_a, big)); CK(cudaMalloc(&d_b, big));
  CK(cudaMemset(d_a, 1, big)); CK(cudaMemset(d_b, 2, big));

  // ---- calibrate the SM clock with a single-warp cycle-counted spin ------
  // clock64() advances with the SM clock, so a kernel that burns a known
  // number of cycles gives Hz directly, independent of driver reporting.
  double sm_hz_cal = 0.0;
  {
    float *dummy; CK(cudaMalloc(&dummy, 4));
    const long long CYCLES = 200000000LL;          // ~150 ms at 1.33 GHz
    double secs = best_time([&] { k_spin<<<1, 32>>>(dummy, CYCLES); }, 3);
    sm_hz_cal = (double)CYCLES / secs;
    printf("%-34s %.1f MHz\n", "measured SM clock (calibrated)", sm_hz_cal / 1e6);
    jadd("  \"sm_clock_calibrated_hz\": %.6e,\n", sm_hz_cal);
    CK(cudaFree(dummy));
  }

  auto report = [&](const char *name, double ops, double secs, double flops_per_sm_cycle,
                    double cycles) {
    double per_sec = ops / secs;
    double sm_hz = sm_hz_cal;                       // calibrated above
    (void)cycles;
    double eff_sms = (sm_hz > 0) ? per_sec / (flops_per_sm_cycle * sm_hz) : 0.0;
    printf("%-22s %10.3f G%s/s   %5.1f%% of spec(%d SM)   smclk %6.0f MHz   effSM %6.2f\n",
           name, per_sec / 1e9, strstr(name, "FP16") ? "FLOP" : (strstr(name, "INT") ? "IOPS" : "FLOP"),
           100.0 * per_sec / (flops_per_sm_cycle * p.multiProcessorCount * (sm_hz ? sm_hz : 1.0)),
           p.multiProcessorCount, sm_hz / 1e6, eff_sms);
    jadd("  \"%s\": {\"ops_per_sec\": %.6e, \"gops\": %.4f, \"sm_clock_hz\": %.6e, "
         "\"effective_sms\": %.4f, \"frac_of_spec\": %.4f, \"secs\": %.6f},\n",
         name, per_sec, per_sec / 1e9, sm_hz, eff_sms,
         per_sec / (flops_per_sm_cycle * p.multiProcessorCount * (sm_hz ? sm_hz : 1.0)), secs);
  };

  // ---- FP32 -----------------------------------------------------------
  {
    double secs = best_time([&] { k_fma_f32<<<blocks, threads>>>(d_f, ITERS); }, REPS);
    float cyc = 0; CK(cudaMemcpy(&cyc, d_f + 1, 4, cudaMemcpyDeviceToHost));
    double flops = 2.0 * 8.0 * ITERS * nthreads;     // 8 FMA x 2 flops
    report("fp32_fma", flops, secs, 128.0, cyc);
  }
  // ---- FP64 -----------------------------------------------------------
  {
    double secs = best_time([&] { k_fma_f64<<<blocks, threads>>>(d_d, ITERS); }, REPS);
    double cyc = 0; CK(cudaMemcpy(&cyc, d_d + 1, 8, cudaMemcpyDeviceToHost));
    double flops = 2.0 * 8.0 * ITERS * nthreads;
    report("fp64_fma", flops, secs, 64.0, cyc);
  }
  // ---- FP16 packed ----------------------------------------------------
  {
    double secs = best_time([&] { k_fma_f16x2<<<blocks, threads>>>(d_f, ITERS); }, REPS);
    float cyc = 0; CK(cudaMemcpy(&cyc, d_f + 1, 4, cudaMemcpyDeviceToHost));
    double flops = 4.0 * 8.0 * ITERS * nthreads;     // 4 flops per half2 FMA
    report("fp16x2_fma", flops, secs, 256.0, cyc);
  }
  // ---- INT32 ----------------------------------------------------------
  {
    double secs = best_time([&] { k_imad_i32<<<blocks, threads>>>(d_i, ITERS); }, REPS);
    int cyc = 0; CK(cudaMemcpy(&cyc, d_i + 1, 4, cudaMemcpyDeviceToHost));
    double instr = 8.0 * ITERS * nthreads;           // IMAD instructions (not IOPS)
    report("int32_imad", instr, secs, 64.0, cyc);
  }

  // ---- memory ---------------------------------------------------------
  {
    double secs = best_time([&] { k_mem_copy<<<blocks, threads>>>(d_a, d_b, big / 16); }, 3);
    double gbs = 2.0 * big / secs / 1e9;
    printf("%-22s %10.3f GB/s (r+w)\n", "mem_copy", gbs);
    jadd("  \"mem_copy_gbs\": %.4f,\n", gbs);
  }
  {
    double secs = best_time([&] { k_mem_read<<<blocks, threads>>>(d_a, d_f, big / 16); }, 3);
    double gbs = (double)big / secs / 1e9;
    printf("%-22s %10.3f GB/s (read)\n", "mem_read", gbs);
    jadd("  \"mem_read_gbs\": %.4f,\n", gbs);
  }
  {
    size_t l2 = 4u << 20;      // 4 MiB > 4 MiB L2 on GP100? L2 = 4096 KiB
    double secs = best_time([&] { k_l2_read<<<blocks, 256>>>(d_a, d_f, l2 / 16, 16); }, 3);
    double gbs = 16.0 * l2 / secs / 1e9;
    printf("%-22s %10.3f GB/s (L2-resident)\n", "l2_read", gbs);
    jadd("  \"l2_read_gbs\": %.4f,\n", gbs);
  }
  {
    double secs = best_time([&] { k_smem<<<p.multiProcessorCount, 512, 16384>>>(d_f, 20000); }, REPS);
    float cyc = 0; CK(cudaMemcpy(&cyc, d_f + 1, 4, cudaMemcpyDeviceToHost));
    double bytes = 8.0 * 4.0 * 512 * 20000 * p.multiProcessorCount;  // 8 loads x 4B
    printf("%-22s %10.3f GB/s aggregate   smclk %.0f MHz\n", "smem_read",
           bytes / secs / 1e9, cyc / secs / 1e6);
    jadd("  \"smem_gbs\": %.4f,\n", (bytes / secs / 1e9));
  }
  // ---- host<->device --------------------------------------------------
  {
    float *h = (float *)malloc(big / 2);
    double secs = best_time([&] { CK(cudaMemcpy(d_a, h, big / 2, cudaMemcpyHostToDevice)); }, 3);
    printf("%-22s %10.3f GB/s (H2D, %.0f MiB)\n", "pcie_h2d", (big / 2.0) / secs / 1e9, big / 2.0 / 1048576.0);
    jadd("  \"h2d_gbs\": %.4f,\n", (big / 2.0) / secs / 1e9);
    secs = best_time([&] { CK(cudaMemcpy(h, d_a, big / 2, cudaMemcpyDeviceToHost)); }, 3);
    printf("%-22s %10.3f GB/s (D2H)\n", "pcie_d2h", (big / 2.0) / secs / 1e9);
    jadd("  \"d2h_gbs\": %.4f,\n", (big / 2.0) / secs / 1e9);
    free(h);
  }
  // ---- launch latency -------------------------------------------------
  {
    double secs = best_time([&] {
      for (int i = 0; i < 1000; ++i) k_empty<<<1, 32>>>();
    }, 5);
    printf("%-22s %10.3f us/launch\n", "launch_latency", secs * 1e6 / 1000.0);
    jadd("  \"launch_latency_us\": %.4f,\n", secs * 1e6 / 1000.0);
  }
  // ---- concurrent kernels (2 streams, half-SM spin each) --------------
  {
    size_t half = (size_t)512 << 20;
    cudaStream_t s1, s2; CK(cudaStreamCreate(&s1)); CK(cudaStreamCreate(&s2));
    float secs_serial = 0, secs_parallel = 0;
    {
      cudaEvent_t a, b, c; CK(cudaEventCreate(&a)); CK(cudaEventCreate(&b));
      CK(cudaEventCreate(&c));
      CK(cudaEventRecord(a, 0)); CK(cudaDeviceSynchronize());
      k_mem_copy<<<blocks / 2, threads, 0, s1>>>(d_a, d_b, half / 16);
      k_mem_copy<<<blocks / 2, threads, 0, s2>>>(d_b, d_a, half / 16);
      CK(cudaEventRecord(b, s1)); CK(cudaEventRecord(c, s2));
      CK(cudaEventSynchronize(b)); CK(cudaEventSynchronize(c));
      float ms; CK(cudaEventElapsedTime(&ms, a, c)); secs_parallel = ms / 1000.0;
      cudaEventDestroy(a); cudaEventDestroy(b); cudaEventDestroy(c);
    }
    {
      cudaEvent_t a, b; CK(cudaEventCreate(&a)); CK(cudaEventCreate(&b));
      CK(cudaEventRecord(a, 0));
      k_mem_copy<<<blocks / 2, threads, 0, s1>>>(d_a, d_b, half / 16);
      k_mem_copy<<<blocks / 2, threads, 0, s1>>>(d_b, d_a, half / 16);
      CK(cudaEventRecord(b, s1)); CK(cudaEventSynchronize(b));
      float ms; CK(cudaEventElapsedTime(&ms, a, b)); secs_serial = ms / 1000.0;
      cudaEventDestroy(a); cudaEventDestroy(b);
    }
    printf("%-22s serial %.3f s vs 2-stream %.3f s  (overlap ratio %.2f)\n",
           "concurrent_kernels", secs_serial, secs_parallel,
           secs_serial > 0 ? secs_serial / secs_parallel : 0.0);
    jadd("  \"concurrent_serial_secs\": %.6f,\n", secs_serial);
    jadd("  \"concurrent_2stream_secs\": %.6f,\n", secs_parallel);
    cudaStreamDestroy(s1); cudaStreamDestroy(s2);
  }
  // ---- cuBLAS GEMM ----------------------------------------------------
  {
    cublasHandle_t h; cublasCreate(&h);
    const int N = 4096;
    float *A, *B, *C; double *dA, *dB, *dC;
    CK(cudaMalloc(&A, (size_t)N * N * 4)); CK(cudaMalloc(&B, (size_t)N * N * 4));
    CK(cudaMalloc(&C, (size_t)N * N * 4));
    CK(cudaMalloc(&dA, (size_t)N * N * 8)); CK(cudaMalloc(&dB, (size_t)N * N * 8));
    CK(cudaMalloc(&dC, (size_t)N * N * 8));
    CK(cudaMemset(A, 1, (size_t)N * N * 4)); CK(cudaMemset(B, 1, (size_t)N * N * 4));
    CK(cudaMemset(dA, 1, (size_t)N * N * 8)); CK(cudaMemset(dB, 1, (size_t)N * N * 8));
    float alpha = 1.f, beta = 0.f; double dalpha = 1.0, dbeta = 0.0;
    double secs = best_time([&] {
      cublasSgemm(h, CUBLAS_OP_N, CUBLAS_OP_N, N, N, N, &alpha, A, N, B, N, &beta, C, N);
    }, 3);
    double tf = 2.0 * pow((double)N, 3) / secs / 1e12;
    printf("%-22s %10.3f TFLOPS (SGEMM %d^3)\n", "cublas_sgemm", tf, N);
    jadd("  \"cublas_sgemm_tflops\": %.4f,\n", tf);
    secs = best_time([&] {
      cublasDgemm(h, CUBLAS_OP_N, CUBLAS_OP_N, N, N, N, &dalpha, dA, N, dB, N, &dbeta, dC, N);
    }, 3);
    double td = 2.0 * pow((double)N, 3) / secs / 1e12;
    printf("%-22s %10.3f TFLOPS (DGEMM %d^3)\n", "cublas_dgemm", td, N);
    jadd("  \"cublas_dgemm_tflops\": %.4f\n", td);
    cublasDestroy(h);
    cudaFree(A); cudaFree(B); cudaFree(C); cudaFree(dA); cudaFree(dB); cudaFree(dC);
  }

  jadd("}\n");
  FILE *f = fopen(json_out, "w"); if (f) { fputs(g_json.c_str(), f); fclose(f); }
  printf("\nwrote %s\n", json_out);
  return 0;
}
