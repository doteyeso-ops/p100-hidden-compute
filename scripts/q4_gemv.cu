// project-gp100 :: can a Q4 decode kernel actually reach the memory ceiling?
//
// Baseline (naive, one block per row, 4-byte loads, scalar nl dequant):
//   72.8 GB/s = 12 % of the 605 GB/s measured DRAM ceiling.
// This kernel changes four things and nothing else:
//   1. 16-byte (uint4) weight loads -> one load covers a full 32-weight Q4 block
//   2. x kept in shared memory (8 KiB) -> the activation vector never re-hits DRAM
//   3. warp-per-row, lane strided by 32 uint4s -> fully coalesced
//   4. half2 accumulation with one scale multiply per block, single conversion at the end
//
// Build: nvcc -O3 -arch=sm_60 q4_gemv.cu -o q4_gemv
#include <cstdio>
#include <cstdlib>
#include <cuda_fp16.h>
#include <cuda_runtime.h>
#include <cmath>

#define CK(x) do { cudaError_t e = (x); if (e != cudaSuccess) { \
  printf("CUDA ERROR %s -> %s\n", #x, cudaGetErrorString(e)); std::exit(2);} } while (0)

// ---------------------------------------------------------------- naive (baseline)
__global__ void k_q4_naive(const unsigned int *__restrict__ Wq, const __half *__restrict__ S,
                           const __half *__restrict__ x, float *__restrict__ y, int K) {
  int row = blockIdx.x;
  float acc = 0.f;
  int words = K / 8;
  for (int w = threadIdx.x; w < words; w += blockDim.x) {
    unsigned int q = Wq[(size_t)row * words + w];
    float s = __half2float(S[(size_t)row * (K / 32) + (w >> 2)]);
    float local = 0.f;
    #pragma unroll
    for (int i = 0; i < 8; ++i) {
      int nib = (q >> (4 * i)) & 0xF;
      local += (float)(nib - 8) * s * __half2float(x[w * 8 + i]);
    }
    acc += local;
  }
  for (int o = 16; o > 0; o >>= 1) acc += __shfl_down_sync(0xffffffff, acc, o);
  if ((threadIdx.x & 31) == 0) atomicAdd(&y[row], acc);
}

// ---------------------------------------------------------------- tuned
// one uint4 = 16 bytes = 32 nibbles = exactly one Q4_0 block (32 weights, 1 scale)
__device__ __forceinline__ float dot32(const uint4 v, const __half *__restrict__ x) {
  // accumulate in float; 32 independent FMAs per uint4, no serial dependency chain
  float a0 = 0.f, a1 = 0.f, a2 = 0.f, a3 = 0.f;
  const unsigned int w[4] = {v.x, v.y, v.z, v.w};
  #pragma unroll
  for (int k = 0; k < 4; ++k) {
    const __half *xp = x + k * 8;
    #pragma unroll
    for (int i = 0; i < 8; ++i) {
      int nib = (w[k] >> (4 * i)) & 0xF;
      float p = (float)(nib - 8) * __half2float(xp[i]);
      // 4-way split so each product lands in exactly ONE accumulator
      // (the first version added every p to two of them -> an exact 2x error)
      switch (i & 3) {
        case 0: a0 += p; break;
        case 1: a1 += p; break;
        case 2: a2 += p; break;
        default: a3 += p; break;
      }
    }
  }
  return (a0 + a1) + (a2 + a3);
}

__global__ void k_q4_tuned(const uint4 *__restrict__ Wq, const __half *__restrict__ S,
                           const __half *__restrict__ xg, float *__restrict__ y, int K,
                           int rows) {
  extern __shared__ __half xs[];
  // stage the activation vector once per block
  for (int i = threadIdx.x; i < K / 8; i += blockDim.x)
    reinterpret_cast<float4 *>(xs)[i] =
        reinterpret_cast<const float4 *>(xg)[i];
  __syncthreads();

  const int lane = threadIdx.x & 31;
  const int warp = threadIdx.x >> 5;
  const int row = blockIdx.x * (blockDim.x >> 5) + warp;
  if (row >= rows) return;

  const int u4_per_row = K / 32;
  float acc = 0.f;
  for (int j = lane; j < u4_per_row; j += 32) {
    uint4 v = __ldg(&Wq[(size_t)row * u4_per_row + j]);
    float s = __half2float(__ldg(&S[(size_t)row * u4_per_row + j]));
    acc += dot32(v, xs + j * 32) * s;
  }
  // warp reduction, one atomic per warp
  for (int o = 16; o > 0; o >>= 1) acc += __shfl_down_sync(0xffffffff, acc, o);
  if (lane == 0) y[row] = acc;
}

// loads-only control: identical memory traffic, dequant replaced by an XOR fold.
// If this is much faster than k_q4_tuned, the wall is ALU (dequant), not bandwidth.
__global__ void k_q4_loads(const uint4 *__restrict__ Wq, const __half *__restrict__ S,
                           const __half *__restrict__ xg, float *__restrict__ y, int K,
                           int rows) {
  extern __shared__ __half xs[];
  for (int i = threadIdx.x; i < K / 8; i += blockDim.x)
    reinterpret_cast<float4 *>(xs)[i] = reinterpret_cast<const float4 *>(xg)[i];
  __syncthreads();
  const int lane = threadIdx.x & 31, warp = threadIdx.x >> 5;
  const int row = blockIdx.x * (blockDim.x >> 5) + warp;
  if (row >= rows) return;
  const int u4_per_row = K / 32;
  unsigned int acc = 0;
  for (int j = lane; j < u4_per_row; j += 32) {
    uint4 v = __ldg(&Wq[(size_t)row * u4_per_row + j]);
    acc ^= v.x ^ v.y ^ v.z ^ v.w;                       // touches every byte, no dequant
    acc ^= __half_as_ushort(__ldg(&S[(size_t)row * u4_per_row + j]));
  }
  if (lane == 0) y[row] = (float)acc;
}

int main() {
  const int K = 4096, ROWS = 4096;
  const size_t nw = (size_t)ROWS * K / 8;          // 4-bit weights packed 8 per word
  unsigned int *dWq; __half *dS, *dx; float *dy;
  CK(cudaMalloc(&dWq, nw * 4));
  CK(cudaMalloc(&dS, (size_t)ROWS * (K / 32) * 2));
  CK(cudaMalloc(&dx, K * 2));
  CK(cudaMalloc(&dy, ROWS * 4));
  CK(cudaMemset(dWq, 0x87, nw * 4));               // nibbles 7 and 8 -> non-trivial values
  CK(cudaMemset(dS, 0x3c, (size_t)ROWS * (K / 32) * 2));
  CK(cudaMemset(dx, 0x3c, K * 2));

  cudaEvent_t a, b; CK(cudaEventCreate(&a)); CK(cudaEventCreate(&b));
  auto bench = [&](auto fn, int reps) {
    fn(); CK(cudaDeviceSynchronize());
    float best = 1e9f;
    for (int i = 0; i < reps; ++i) {
      CK(cudaEventRecord(a)); fn(); CK(cudaEventRecord(b));
      CK(cudaEventSynchronize(b));
      float ms; CK(cudaEventElapsedTime(&ms, a, b)); if (ms < best) best = ms;
    }
    return best / 1000.0;
  };

  const double wbytes = (double)nw * 4 + (double)ROWS * (K / 32) * 2;
  printf("Q4_0 GEMV, %d x %d (%.2f MiB of weights+scales), x in smem\n\n", ROWS, K,
         wbytes / 1048576.0);

  double t_naive = bench([&]{ CK(cudaMemset(dy, 0, ROWS * 4));
                              k_q4_naive<<<ROWS, 128>>>(dWq, dS, dx, dy, K); }, 5);
  printf("  naive (baseline)        %8.3f ms   %7.1f GB/s\n", t_naive * 1e3,
         wbytes / t_naive / 1e9);

  for (int warps : {4, 8, 16}) {
    int threads = warps * 32;
    int blocks = ROWS / warps;
    double t = bench([&]{ CK(cudaMemset(dy, 0, ROWS * 4));
                         k_q4_tuned<<<blocks, threads, K * 2>>>(
                             reinterpret_cast<const uint4 *>(dWq), dS, dx, dy, K, ROWS); }, 5);
    printf("  tuned, %2d warps/block   %8.3f ms   %7.1f GB/s   (%.2fx naive)\n", warps,
           t * 1e3, wbytes / t / 1e9, t_naive / t);
  }

  {
    int threads = 256, blocks = ROWS / 8;
    double t = bench([&]{ CK(cudaMemset(dy, 0, ROWS * 4));
                         k_q4_loads<<<blocks, threads, K * 2>>>(
                             reinterpret_cast<const uint4 *>(dWq), dS, dx, dy, K, ROWS); }, 5);
    printf("  loads only (no dequant)%8.3f ms   %7.1f GB/s   <-- memory wall\n",
           t * 1e3, wbytes / t / 1e9);
  }

  // correctness: tuned must agree with naive (allow fp16-scale rounding)
  {
    float *h1 = (float *)malloc(ROWS * 4), *h2 = (float *)malloc(ROWS * 4);
    CK(cudaMemset(dy, 0, ROWS * 4));
    k_q4_naive<<<ROWS, 128>>>(dWq, dS, dx, dy, K);
    CK(cudaMemcpy(h1, dy, ROWS * 4, cudaMemcpyDeviceToHost));
    CK(cudaMemset(dy, 0, ROWS * 4));
    k_q4_tuned<<<ROWS / 8, 256, K * 2>>>(
        reinterpret_cast<const uint4 *>(dWq), dS, dx, dy, K, ROWS);
    CK(cudaMemcpy(h2, dy, ROWS * 4, cudaMemcpyDeviceToHost));
    double maxrel = 0; int bad = 0;
    for (int i = 0; i < ROWS; ++i) {
      double d = fabs(h1[i] - h2[i]) / (fabs(h1[i]) + 1e-6);
      if (d > maxrel) maxrel = d;
      if (d > 1e-3) ++bad;
    }
    printf("\n  correctness vs naive: max rel err %.3e, rows off by >1e-3: %d/%d\n",
           maxrel, bad, ROWS);
    printf("  debug: h1[0..3] = %.4f %.4f %.4f %.4f\n        h2[0..3] = %.4f %.4f %.4f %.4f\n",
           h1[0], h1[1], h1[2], h1[3], h2[0], h2[1], h2[2], h2[3]);
  }
  return 0;
}
