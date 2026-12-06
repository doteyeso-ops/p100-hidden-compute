# Instruction set and execution behaviour (measured, sm_60)

## What the compiler will and will not emit for `sm_60`

Tested directly with `nvcc 12.0.140` on this card (`-arch=sm_60` vs `-arch=sm_61`):

| Construct | `sm_60` (GP100) | `sm_61` (GP10x consumer) | Notes |
|---|---|---|---|
| `__dp4a()` int8 dot-product | **compile error** (`identifier "__dp4a" is undefined`) | compiles | DP4A is a Pascal *consumer* (`sm_61`) feature; GP100 does not have it |
| `nvcuda::wmma::fragment<>` | **compile error** (`wmma` namespace unavailable) | not available (`sm_70+`) | no tensor cores anywhere in Pascal |
| `__hfma2` packed half2 | available, full rate | available | measured 2.00 × FP32 (E4) |
| `double` FMA | full rate 1:2 | 1:32 (driver/hardware rate select) | measured 0.547 × FP32 (E2) |

**Consequence for local AI work:** any quantisation scheme that expects int8 arithmetic
acceleration (DP4A, IMMA) runs as *converted* fp16/fp32 math on this card. 4-bit or 8-bit
weights therefore buy **memory bandwidth only**, never ALU throughput. That is a hard
architectural fact, not a driver restriction — and it is the single most important thing to
know when sizing "can this card do more inference work".

## Measured instruction throughput

| Pipe | Measured | Per SM per cycle | Note |
|---|---|---|---|
| FP32 FMA | 8 700 GFLOP/s | 115.9 of 128 | 91 % of the architectural ceiling |
| FP64 FMA | 4 758 GFLOP/s | 63.9 of 64 | **99.9 %** — the ceiling probe |
| FP16 packed FMA | 17 396 GFLOP/s | 231.9 of 256 | 91 %; SASS = 40× `HFMA2` per unrolled body |
| IMAD (int32) | 6 147 G IMAD/s | 82.6 | exceeds a 64/cycle model → int32 issue is wider than 2×32 lanes on GP100 (or the SASS mixes IMAD/IADD3); *not* evidence of hidden units — see note |
| shared-memory loads | 8 312 GB/s aggregate | — | 8 loads/warp-iteration, bank-conflict-free |

Note on the int32 number: the model "64 int ops/SM/cycle" is an assumption, not a spec, so
6.1 G IMAD/s cannot be read as "72 SMs". It is reported raw and left out of the SM-count
argument, which rests only on FP64 (a hard 32-lane pipe) and on the scheduler staircase (E1).

## SASS-level observations (from `cuobjdump -sass`, this binary, sm_60)

| kernel | instruction | count in unrolled body |
|---|---|---|
| `k_fma_f64` | `DFMA` | 41 |
| `k_fma_f32` | `FFMA` | 41 |
| `k_fma_f16x2` | `HFMA2` | **40** (+10 `HADD2` prologue) |
| `k_imad_i32` | `IMAD`/`XMAD`/`IADD3` | 15 |

Two things this proved, both of which changed the experiment:

1. **A measurement artefact was caught by reading the SASS.** The first FP16 build used
   `b = 1.0001f`, which rounds to exactly `1.0` in binary16; the compiler strength-reduced
   every `__hfma2` into `HADD2` and the kernel measured the *packed-add* pipe (50 × `HADD2`,
   zero `HFMA2`) while reporting "FMA". After changing the constants to fp16-exact
   `1.5`/`0.25`, the same code emits 40 × `HFMA2` and lands on **the same 17.4 TFLOP/s** — so
   both instructions saturate the same 256 FLOP/SM/cycle FP16 pipe, and the 2× FP32 claim
   holds. Lesson recorded because it is the exact class of error that manufactures
   "unexplained throughput".
2. No undocumented or wide-issue opcodes appeared in kernels we wrote, and no rate-steering
   ("throttle") instructions were emitted or needed. **Absence of evidence, not evidence of
   absence** — a systematic opcode sweep would need `nvdisasm` on hand-crafted encodings and is
   listed as a remaining experiment.
3. The FP32 9 % shortfall versus 128 FLOP/SM/cycle is the standard dependency/issue effect
   (8 chains, 2048 resident threads). Ordinary ILP tuning recovers a few points; it is not
   unlocking.

## Where the real headroom is (ranked, from measurement)

1. **Memory-efficiency of quantised kernels.** Naive Q4_0 GEMV measured 72.8 GB/s of a
   605 GB/s DRAM ceiling (12 %). The shipped Ollama stack reaches ~28 % of the bandwidth
   ceiling implied by a 7B Q4 model (40.8 tok/s versus ~147 tok/s theoretical). This is the
   largest single multiplier available on this hardware and it needs no hardware change.
2. **FP32 ILP** — 3–5 % recoverable by kernel shape (E3).
3. **FP16 prefill** — `cublasHgemm` already hits 16.8 TFLOPS (90 % of spec); little left.
4. **PCIe** — Gen3 ×8 is a platform limit; nothing to gain on the card side.
