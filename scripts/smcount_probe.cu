// project-gp100 :: direct measurement of the scheduler-visible SM count
//
// cudaDeviceProp.cudaDevAttrMultiProcessorCount is *reported* by the driver.
// This probe measures the number of SMs the hardware scheduler will actually
// place blocks on, using wave-quantisation:
//
//   * one block per SM is enforced by requesting 40 KiB of dynamic shared
//     memory per block (GP100 exposes 64 KiB/SM, so 2 blocks cannot co-reside)
//   * every block burns an identical, cycle-counted amount of work
//   * wall time as a function of grid size is a staircase:
//         T(K) = ceil(K / S) * t1
//     so the largest K with T ~= t1 is the true SM count S
//
// If four extra (fused-off) SMs were live, the staircase would step at 60.
// If they are present but not schedulable, it steps at 56.
//
// Build: nvcc -O3 -arch=sm_60 smcount_probe.cu -o smcount_probe
#include <cstdio>
#include <cuda_runtime.h>

#include <cstdlib>
#define CK(x) do { cudaError_t e = (x); if (e != cudaSuccess) { \
  printf("CUDA ERROR %s -> %s\n", #x, cudaGetErrorString(e)); std::exit(2);} } while (0)

__global__ void k_spin_smem(float *out, long long cycles) {
  extern __shared__ float s[];
  // touch the allocation so the driver cannot elide it
  s[threadIdx.x] = (float)threadIdx.x;
  __syncthreads();
  long long t0 = clock64();
  while (clock64() - t0 < cycles) {}
  __syncthreads();
  if (out && threadIdx.x == 0) out[blockIdx.x] = s[threadIdx.x] + 1.f;
}

int main() {
  cudaDeviceProp p{}; CK(cudaGetDeviceProperties(&p, 0));
  printf("reported SM count: %d   smem/SM: %zu   threads/SM: %d\n",
         p.multiProcessorCount, p.sharedMemPerMultiprocessor, p.maxThreadsPerMultiProcessor);

  const size_t SMEM = 40960;      // 40 KiB -> exactly one block per SM
  int blocks_per_sm = 0;
  CK(cudaOccupancyMaxActiveBlocksPerMultiprocessor(&blocks_per_sm, k_spin_smem, 1024, SMEM));
  printf("occupancy check: %d block(s) of 1024 threads per SM at %zu KiB smem each\n",
         blocks_per_sm, SMEM / 1024);
  if (blocks_per_sm != 1) {
    printf("WARNING: probe design invalid (expected 1 block/SM)\n");
  }

  const long long CYCLES = 30000000LL;      // ~23 ms of SM-cycle work per block
  float *d_out; CK(cudaMalloc(&d_out, 256 * sizeof(float)));

  cudaEvent_t a, b; CK(cudaEventCreate(&a)); CK(cudaEventCreate(&b));
  auto measure = [&](int K) {
    k_spin_smem<<<K, 1024, SMEM>>>(d_out, CYCLES);
    CK(cudaDeviceSynchronize());
    float best = 1e9f;
    for (int r = 0; r < 3; ++r) {
      CK(cudaEventRecord(a));
      k_spin_smem<<<K, 1024, SMEM>>>(d_out, CYCLES);
      CK(cudaEventRecord(b));
      CK(cudaEventSynchronize(b));
      float ms; CK(cudaEventElapsedTime(&ms, a, b));
      if (ms < best) best = ms;
    }
    return best;
  };

  float t1 = measure(1);
  printf("\n K    wall(ms)   waves(est)   per-wave(ms)\n");
  int last_single = 0;
  for (int K = 48; K <= 68; ++K) {
    float t = measure(K);
    double waves = (double)t / t1;
    if (waves < 1.12) last_single = K;
    printf("%3d  %8.2f   %8.2f    %8.2f\n", K, t, waves, t / (waves < 1.5 ? 1.0 : 2.0));
  }
  printf("\nlargest grid that still fits in ONE wave: %d blocks\n", last_single);
  printf("=> scheduler-visible SM count = %d (driver reports %d)\n",
         last_single, p.multiProcessorCount);
  cudaEventDestroy(a); cudaEventDestroy(b); cudaFree(d_out);
  return 0;
}
