// project-gp100 :: closing the two weaknesses flagged in the report
//
// (1) PIPE-RATE TEST — the 170HX unlock works by routing work *around* a rate-limited FMA
//     pipe (arXiv 2505.03782). If GP100 had any pipe-specific limiter, ADD-only or MUL-only
//     chains would run at a different per-SM rate than FMA. On a clean part all four land
//     near the same 128 FLOP/SM/cycle FP32 ceiling.
// (2) REAL CONCURRENCY TEST — the earlier 2-stream run used bandwidth-bound kernels and
//     therefore proved nothing. Here each stream gets 28 blocks x 1024 threads with 40 KiB
//     smem (forcing one block per SM, verified), so 28 SMs per stream and 56 total.
//     serial(28+28) vs concurrent(28||28) isolates scheduler concurrency, not bandwidth.
//
// Build: nvcc -O3 -arch=sm_60 pipe_concurrency.cu -o pipe_concurrency
#include <cstdio>
#include <cstdlib>
#include <cuda_runtime.h>

#define CK(x) do { cudaError_t e = (x); if (e != cudaSuccess) { \
  printf("CUDA ERROR %s -> %s\n", #x, cudaGetErrorString(e)); std::exit(2);} } while (0)

__global__ void k_fadd(float *out, int iters) {
  float a0=threadIdx.x*1e-7f+1.f,a1=a0+.1f,a2=a0+.2f,a3=a0+.3f,a4=a0+.4f,a5=a0+.5f,a6=a0+.6f,a7=a0+.7f;
  const float c = 1e-7f;
  for (int i=0;i<iters;++i){a0+=c;a1+=c;a2+=c;a3+=c;a4+=c;a5+=c;a6+=c;a7+=c;}
  float s=a0+a1+a2+a3+a4+a5+a6+a7; if (s==-1.f) out[0]=s;
}
__global__ void k_fmul(float *out, int iters) {
  float a0=threadIdx.x*1e-7f+1.0001f,b=1.0000001f,a1=a0,a2=a0,a3=a0,a4=a0,a5=a0,a6=a0,a7=a0;
  for (int i=0;i<iters;++i){a0*=b;a1*=b;a2*=b;a3*=b;a4*=b;a5*=b;a6*=b;a7*=b;}
  float s=a0+a1+a2+a3+a4+a5+a6+a7; if (s==-1.f) out[0]=s;
}
__global__ void k_ffma(float *out, int iters) {
  float a0=threadIdx.x*1e-7f+1.f,a1=a0+.1f,a2=a0+.2f,a3=a0+.3f,a4=a0+.4f,a5=a0+.5f,a6=a0+.6f,a7=a0+.7f;
  const float b=1.0000001f,c=1e-9f;
  for (int i=0;i<iters;++i){a0=fmaf(a0,b,c);a1=fmaf(a1,b,c);a2=fmaf(a2,b,c);a3=fmaf(a3,b,c);
                            a4=fmaf(a4,b,c);a5=fmaf(a5,b,c);a6=fmaf(a6,b,c);a7=fmaf(a7,b,c);}
  float s=a0+a1+a2+a3+a4+a5+a6+a7; if (s==-1.f) out[0]=s;
}
// FP64 spin with smem footprint -> exactly one block per SM
// true cycle-counted spin: clock64() advances with the SM clock, so 200 M cycles of wall
// time gives the SM frequency directly (do NOT reuse a fixed-iteration FMA kernel for this).
__global__ void k_cycles(float *out, long long cycles) {
  long long t0 = clock64();
  while (clock64() - t0 < cycles) {}
  if (out && threadIdx.x == 0) out[0] = 1.f;
}

__global__ void k_spin64(double *out, int iters) {
  extern __shared__ float sm[];
  sm[threadIdx.x]=(float)threadIdx.x;
  double a0=threadIdx.x*1e-7+1.,a1=a0+.1,a2=a0+.2,a3=a0+.3;
  const double b=1.0000001,c=1e-12;
  __syncthreads();
  for (int i=0;i<iters;++i){a0=fma(a0,b,c);a1=fma(a1,b,c);a2=fma(a2,b,c);a3=fma(a3,b,c);}
  double s=a0+a1+a2+a3; if (s==-1.) out[0]=s;
  __syncthreads();
  if (threadIdx.x==0) out[blockIdx.x+1]=sm[threadIdx.x];
}

static float best_ms(void (*launch)(void *), void *arg, int reps) {
  (void)launch; (void)arg; (void)reps; return 0.f;
}

int main() {
  cudaDeviceProp p{}; CK(cudaGetDeviceProperties(&p,0));
  const int SMs = p.multiProcessorCount, blocks = SMs*8, th = 1024;
  float *d; CK(cudaMalloc(&d, 4096));
  cudaEvent_t a,b; CK(cudaEventCreate(&a)); CK(cudaEventCreate(&b));
  auto bench = [&](auto fn) {
    fn(); CK(cudaDeviceSynchronize());
    float best=1e9f;
    for (int r=0;r<5;++r){CK(cudaEventRecord(a)); fn(); CK(cudaEventRecord(b));
      CK(cudaEventSynchronize(b)); float ms; CK(cudaEventElapsedTime(&ms,a,b)); if(ms<best)best=ms;}
    return best/1000.0;
  };
  // calibrated clock
  const int I = 60000; const double n = (double)blocks*th;
  double t = bench([&]{ k_cycles<<<1,32>>>(d, 200000000LL); });
  double sm_hz = 200000000.0/t;
  printf("calibrated SM clock: %.1f MHz   SMs: %d\n\n", sm_hz/1e6, SMs);

  printf("pipe-rate test (FLOP/SM/cycle, FP32 model ceiling = 128)\n");
  struct { const char *name; double secs; double flops_per_instr; } rows[] = {
    {"FADD only", bench([&]{ k_fadd<<<blocks,th>>>(d,I); }), 1.0},
    {"FMUL only", bench([&]{ k_fmul<<<blocks,th>>>(d,I); }), 1.0},
    {"FFMA     ", bench([&]{ k_ffma<<<blocks,th>>>(d,I); }), 2.0},
  };
  for (auto &r : rows) {
    double per_sec = 8.0*I*n*r.flops_per_instr/r.secs;
    double per_sm_cyc = per_sec/(SMs*sm_hz);
    printf("  %s  %8.1f GFLOP/s   %6.1f per SM/cycle   %5.1f%% of 128   effSM %.2f\n",
           r.name, per_sec/1e9, per_sm_cyc, 100*per_sm_cyc/128, per_sec/(128*sm_hz));
  }

  // concurrency: 28 blocks each, 40 KiB smem -> 1 block/SM
  const size_t SMEM = 40960;
  int occ=0; CK(cudaOccupancyMaxActiveBlocksPerMultiprocessor(&occ, k_spin64, 1024, SMEM));
  printf("\nconcurrency test: occupancy %d block/SM at %zu KiB, 28 blocks per stream\n", occ, SMEM/1024);
  const int IT64 = 40000, half = SMs/2;
  double *d64; CK(cudaMalloc(&d64, 256*sizeof(double)));
  cudaStream_t s1,s2; CK(cudaStreamCreate(&s1)); CK(cudaStreamCreate(&s2));

  // launch through the runtime API so the 4th/5th config args are unambiguous for nvcc
  int iters_arg = IT64;
  auto launch64 = [&](int nblocks, cudaStream_t st) {
    void *args[] = {(void *)&d64, (void *)&iters_arg};
    CK(cudaLaunchKernel((const void *)k_spin64, dim3(nblocks), dim3(1024),
                        args, SMEM, st));
  };
  auto timed = [&](auto body) {
    CK(cudaDeviceSynchronize()); CK(cudaEventRecord(a,0));
    body();
    CK(cudaEventRecord(b,0)); CK(cudaEventSynchronize(b));
    float ms; CK(cudaEventElapsedTime(&ms,a,b)); return ms;
  };
  double t_single = timed([&]{ launch64(SMs, 0); });
  double t_serial = timed([&]{ launch64(half, 0); launch64(half, 0); });
  double t_conc = timed([&]{ launch64(half, s1); launch64(half, s2); });
  printf("  one 56-block kernel      %7.2f ms\n", t_single);
  printf("  two 28-block, serial     %7.2f ms\n", t_serial);
  printf("  two 28-block, 2 streams  %7.2f ms   -> speedup %.2fx vs serial\n",
         t_conc, t_serial/t_conc);
  printf("  VERDICT: %s\n", (t_serial/t_conc > 1.7)
         ? "kernels DO overlap (concurrent execution present)"
         : "no overlap observed (serialised)");
  return 0;
}
