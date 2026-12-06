# Performance findings

Everything below is measured on this card at 1328.8 MHz, ECC off, 30–34 °C, no throttling.

## Specification vs achievement

| Workload | Measured | Spec | % |
|---|---|---|---|
| FP32 FMA | 8.70 TFLOPS | 9.3 | 94 |
| FP64 FMA | 4.76 TFLOPS | 4.7 | 101 |
| FP16 packed | 17.40 TFLOPS | 18.7 | 93 |
| SGEMM (cuBLAS) | 8.33 TFLOPS | 9.3 | 90 |
| DGEMM (cuBLAS) | 4.52 TFLOPS | 4.7 | 96 |
| HGEMM (cuBLAS) | 16.77 TFLOPS | 18.7 | 90 |
| HBM2 read | 605 GB/s | 732 | 83 |
| HBM2 copy | 513 GB/s | 732 | 70 |

Microbenchmarks exceed the catalogue numbers slightly because they sustain boost better than the
vendor's test conditions; there is no unexplained *excess* anywhere, which is the point.

## The one real headroom — measured, and then corrected

An earlier version of this report claimed ~3.5× of decode headroom by comparing the shipped
40.8 tok/s against the 605 GB/s DRAM ceiling. **That comparison was wrong**, and a hand-written
kernel proved it. The chain, all measured on this card:

| Kernel | Weight-stream rate | Note |
|---|---|---|
| naive Q4 GEMV (one block/row, 4-byte loads) | 66 GB/s | my first attempt |
| **tuned Q4 GEMV** (uint4 loads, x in smem, warp/row) | **212 GB/s** | 3.21× naive, bit-exact vs naive |
| same kernel, **dequant removed** (loads only) | **337 GB/s** | the real memory wall for this access pattern |
| pure streaming read (no GEMV) | 605 GB/s | unreachable at 4.5 bits/weight |

So the wall is **dequantisation arithmetic, not bandwidth**: 45 µs with dequant vs 28 µs
without, i.e. 38 % of the time is ALU. Removing the loads entirely would gain nothing once that
ALU is saturated. On `sm_60` there is no DP4A to collapse 8 nibbles into one instruction, so
~210–250 GB/s is the practical Q4 ceiling on this GPU.

**Against the shipped stack:** Qwen2.5-7B Q4_K_M reads ≈4.7 GB of weights per token, so
40.8 tok/s = **≈192 GB/s effective**. That is **91 % of my best hand-written kernel.**

**Corrected conclusion: decode has ~10–15 % left, not 2×.** llama.cpp is already at the
practical limit for this arithmetic on Pascal. The 3.5× figure came from treating a DRAM figure
as an achievable kernel figure; it is retracted here and in `FINAL_REPORT.md` Q7.

Why Pascal has this problem specifically: **no DP4A and no tensor cores** (`__dp4a` fails to
compile for `sm_60`; WMMA needs `sm_70`). Quantisation on this card buys bandwidth, never
arithmetic throughput, so a Q4 kernel must be written to be memory-bound on purpose.

## Prefill vs decode

Prefill is compute/FP16-bound and already near spec (HGEMM 90 %), so prompt processing is not
where the loss is. Decode is bandwidth-bound and sits at 28 %. That asymmetry is the practical
signature: optimise decode, leave prefill alone.

## Secondary: interconnect

Gen3 ×8 (6.0/6.5 GB/s) is a platform limit. For a second P100 there is no NVLink on the PCIe
variant, so model-parallel traffic goes through host memory. Two cards = two 16 GB devices, not
one 32 GB device; the practical win is independent replicas, not tensor parallelism.
