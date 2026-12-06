// project-gp100 :: inference-shaped throughput probes
//
// Purpose: measure what the *actual AI workload* can extract from this P100 —
// dense FP16 GEMM (cuBLAS, no tensor cores on GP100), bandwidth-bound GEMV
// (batch-1 decode shape), and a Q4_0-style 4-bit dequant GEMV (what llama.cpp
// does for local inference).  These are the numbers that decide whether
// "recovering hidden SMs" would matter versus fixing kernel efficiency.
//
// Build: nvcc -O3 -arch=sm_60 inference_shapes.cu -o inference_shapes -lcublas
#include <cstdio>
#include <cstdlib>
#include <cuda_fp16.h>
#include <cuda_runtime.h>
#include <cublas_v2.h>
#include <vector>
#include <cmath>

#define CK(x) do { cudaError_t e = (x); if (e != cudaSuccess) { \
  printf("CUDA ERROR %s -> %s\n", #x, cudaGetErrorString(e)); exit(2);} } while (0)

// ---- dense GEMV: y[4096] = W[4096][4096] (fp16) . x[4096] -----------------
__global__ void k_gemv_f16(const __half *__restrict__ W, const __half *__restrict__ x,
                           float *__restrict__ y, int N) {
  int row = blockIdx.x;
  float acc = 0.f;
  for (int c = threadIdx.x; c < N; c += blockDim.x)
    acc += __half2float(W[(size_t)row * N + c]) * __half2float(x[c]);
  // warp reduce
  for (int o = 16; o > 0; o >>= 1) acc += __shfl_down_sync(0xffffffff, acc, o);
  if ((threadIdx.x & 31) == 0) atomicAdd(&y[row], acc);
}

// ---- Q4_0-style GEMV: 4-bit weights, one fp16 scale per 32 weights -------
// packing: 8 nibbles per uint32, low nibble first; value = (nibble - 8) * scale
__global__ void k_gemv_q4(const unsigned int *__restrict__ Wq,
                          const __half *__restrict__ scales,
                          const __half *__restrict__ x,
                          float *__restrict__ y, int N, int K) {
  int row = blockIdx.x;
  float acc = 0.f;
  int words = K / 8;
  for (int w = threadIdx.x; w < words; w += blockDim.x) {
    unsigned int q = Wq[(size_t)row * words + w];
    float s = __half2float(scales[(size_t)row * (K / 32) + (w / 4)]);
    float local = 0.f;
    #pragma unroll
    for (int i = 0; i < 8; ++i) {
      int nib = (q >> (4 * i)) & 0xF;
      float wv = (float)(nib - 8) * s;
      local += wv * __half2float(x[w * 8 + i]);
    }
    acc += local;
  }
  for (int o = 16; o > 0; o >>= 1) acc += __shfl_down_sync(0xffffffff, acc, o);
  if ((threadIdx.x & 31) == 0) atomicAdd(&y[row], acc);
}

static double now_s() { return (double)clock() / CLOCKS_PER_SEC; }

int main() {
  const int N = 4096;                        // square weight matrix
  const size_t nf = (size_t)N * N;
  __half *dW, *dx, *dS; float *dy;
  unsigned int *dWq;
  CK(cudaMalloc(&dW, nf * 2));
  CK(cudaMalloc(&dx, N * 2));
  CK(cudaMalloc(&dy, N * 4));
  CK(cudaMalloc(&dWq, nf / 2));
  CK(cudaMalloc(&dS, (size_t)N * (N / 32) * 2));
  CK(cudaMemset(dW, 0x3c, nf * 2));
  CK(cudaMemset(dWq, 0x88, nf / 2));
  CK(cudaMemset(dS, 0x3c, (size_t)N * (N / 32) * 2));
  CK(cudaMemset(dx, 0x3c, N * 2));

  cudaEvent_t a, b; CK(cudaEventCreate(&a)); CK(cudaEventCreate(&b));
  auto timeit = [&](auto fn, int reps) {
    fn(); CK(cudaDeviceSynchronize());
    double best = 1e30;
    for (int i = 0; i < reps; ++i) {
      CK(cudaEventRecord(a)); fn(); CK(cudaEventRecord(b));
      CK(cudaEventSynchronize(b));
      float ms; CK(cudaEventElapsedTime(&ms, a, b));
      best = std::fmin(best, ms / 1000.0);
    }
    return best;
  };

  // ---- 1. GEMV fp16 (batch-1 decode shape, weights = 32 MiB) -----------
  {
    double secs = timeit([&] {
      CK(cudaMemset(dy, 0, N * 4));
      k_gemv_f16<<<N, 128>>>(dW, dx, dy, N);
    }, 5);
    double bytes = nf * 2.0;                       // weights streamed
    printf("gemv_fp16   %8.3f ms   %7.1f GB/s weight-stream   %6.1f kGEMV/s\n",
           secs * 1e3, bytes / secs / 1e9, 1.0 / secs / 1e3);
  }
  // ---- 2. GEMV q4_0 (same shape, 4x smaller weights) -------------------
  {
    double secs = timeit([&] {
      CK(cudaMemset(dy, 0, N * 4));
      k_gemv_q4<<<N, 128>>>(dWq, dS, dx, dy, N, N);
    }, 5);
    double bytes = nf * 0.5 + (nf / 32) * 2.0;
    printf("gemv_q4     %8.3f ms   %7.1f GB/s weight-stream   %6.1f kGEMV/s\n",
           secs * 1e3, bytes / secs / 1e9, 1.0 / secs / 1e3);
  }
  // ---- 3. dense FP16 GEMM (tensor-core-free path) ----------------------
  {
    cublasHandle_t h; cublasCreate(&h);
    __half *A, *B, *C2; CK(cudaMalloc(&A, nf * 2)); CK(cudaMalloc(&B, nf * 2));
    CK(cudaMalloc(&C2, nf * 2)); CK(cudaMemset(A, 0x3c, nf * 2));
    CK(cudaMemset(B, 0x3c, nf * 2));
    __half al = __float2half(1.f), be = __float2half(0.f);
    double secs = timeit([&] {
      cublasHgemm(h, CUBLAS_OP_N, CUBLAS_OP_N, N, N, N, &al, A, N, B, N, &be, C2, N);
    }, 3);
    printf("hgemm       %8.3f ms   %7.3f TFLOPS (fp16 in/out, fp16 compute)\n",
           secs * 1e3, 2.0 * pow((double)N, 3) / secs / 1e12);
    cublasDestroy(h);
    cudaFree(A); cudaFree(B); cudaFree(C2);
  }
  // ---- 4. the same GEMV at 4 different block sizes (efficiency sweep) --
  for (int bs : {64, 128, 256, 512}) {
    double secs = timeit([&] {
      CK(cudaMemset(dy, 0, N * 4));
      k_gemv_q4<<<N, bs>>>(dWq, dS, dx, dy, N, N);
    }, 3);
    double bytes = nf * 0.5 + (nf / 32) * 2.0;
    printf("gemv_q4 bs=%-4d %8.3f ms   %7.1f GB/s\n", bs, secs * 1e3, bytes / secs / 1e9);
  }
  return 0;
}
