# Executed experiments — GP100, 2026-11-11

All tests ran on the live card (`0000:03:00.0`, driver 580.178.04, CUDA 12.0, 1328 MHz SM
clock, 30–34 °C, no throttle bits, ECC off). Each test is bounded (≤ 8 s), allocation-bounded
(≤ 2 GiB), non-destructive, and was run at least twice on different invocations.

---

## E1 — How many SMs does the *scheduler* place blocks on?

**HYPOTHESIS:** If the four missing GP100 SMs were live, the block scheduler would place work
on 60 SMs even though the driver reports 56.

**EVIDENCE SUPPORTING:** Whole-die GP100 is 60 SMs; every shipping product reports 56. If the
disable were a pure reporting/API artefact, hardware could still schedule 60.

**TEST PROCEDURE:** `scripts/smcount_probe.cu`. One block per SM is *forced* by requesting
40 KiB dynamic shared memory per block (GP100 exposes 64 KiB/SM, so two such blocks cannot
co-reside — verified with `cudaOccupancyMaxActiveBlocksPerMultiprocessor` = 1). Each block
spins for exactly 30 000 000 `clock64()` cycles. Wall time is measured for grid sizes K = 48…68.
A staircase `T(K) = ceil(K/S)·t₁` reveals S, the number of SMs the hardware will use.

**CONTROL VARIABLES:** Identical kernel, identical per-block work, identical occupancy,
same clock (1328 MHz, no throttle), events-timed with 3 repetitions and best-of.

**MEASUREMENTS** (`benchmarks/results/smcount_probe.log`):

| K blocks | wall (ms) |
|---|---|
| 49 … 56 | 22.58 (flat) |
| 57 … 68 | 45.16 (exactly 2×) |

**EXPECTED RESULT:** step at K = 61 if 60 SMs are schedulable; step at K = 57 if 56.

**ACTUAL RESULT:** step at K = 57. **S = 56.**

**ALTERNATIVE EXPLANATIONS:** Shared-memory limit could cap blocks per SM (checked: exactly 1
by design, so K ≤ S runs in one wave — the flat region is the proof). Clock drift would shift
all times equally, not create a 1.0×/2.0× step.

**CONFIDENCE LEVEL:** CONFIRMED (direct, repeatable, hardware-scheduler-visible).

**NEXT ACTION:** none — this closes the "extra SMs might be active" question for this card.
The same probe on a *hypothetical* unlocked card is the falsification test.

---

## E2 — Does FP64 throughput reveal hidden SMs?

**HYPOTHESIS:** Aggregate FP64 throughput cannot exceed `SMs × 64 FLOP/cycle × clock`. If
measured FP64 throughput lands *above* the 56-SM ceiling, extra SMs are contributing.

**EVIDENCE SUPPORTING:** FP64 is the most tightly ratiod pipe on GP100 (32 lanes/SM), so it is
the cleanest counter of active SMs.

**TEST PROCEDURE:** `scripts/bench.cu::k_fma_f64` — 8 independent FMA chains/thread, 448 blocks
× 1024 threads, 60 000 iterations, 7 repetitions, best-of, `clock64`-calibrated SM clock.

**MEASUREMENTS:**

| Run | FP64 GFLOP/s | % of 56-SM ceiling (4 764 GFLOP/s @1328 MHz) | effective SMs |
|---|---|---|---|
| 1 (uncorrected clock) | 4 757.6 | — | — |
| 2 | 4 642.1 | 97.5 % | 54.6 |
| 3 | 4 758.4 | **99.9 %** | **55.95** |

**EXPECTED:** ≈7.14 % above the 56-SM ceiling (→ 5 100 GFLOP/s) if 4 extra SMs were live.

**ACTUAL:** 99.9 % of the 56-SM ceiling. No excess.

**ALTERNATIVE EXPLANATIONS:** A driver rate-limiter could also hold it at the 56-SM value —
but then FP64 would be *below* spec in a way that scaled with 56/60; instead it hits the
architectural maximum exactly, which is the signature of "56 SMs, fully fed".

**CONFIDENCE LEVEL:** CONFIRMED.

**NEXT ACTION:** cross-check with E1 (done, agrees).

---

## E3 — FP32 ceiling

Same harness, `k_fma_f32`: 8 700 GFLOP/s = 91.3 % of `56 × 128 × 1.3289 GHz` = 9 529 GFLOP/s;
effective SMs 51.2. Published P100 PCIe spec: 9.3 TFLOPS. Residual ~9 % is the classic
FMA-issue/tail effect (needs >8 independent chains or dual-issue-friendly ILP to close).

**CONFIDENCE LEVEL:** CONFIRMED (no anomaly; consistent with spec).

---

## E4 — Is FP16 rate-limited (the real 2017 segmentation question)?

**HYPOTHESIS:** Consumer Pascal (GP102/104/106) ships FP16 at 1/64 of FP32 in the driver/
hardware; Tesla P100 should be full 2× FP32. If P100 were artificially limited, packed FP16
would land near FP32 (or below) rather than 2×.

**TEST:** `k_fma_f16x2` (packed `__hfma2`, 4 FLOP/instruction) and `cublasHgemm 4096³`.

**MEASUREMENTS:** microbench **17 396 GFLOP/s** (91.3 % of the 256 FLOP/SM/cycle ceiling,
2.00 × FP32); `cublasHgemm` **16.77 TFLOPS**. P100 PCIe datasheet: 18.7 TFLOPS FP16.

**ACTUAL:** 2.00× the FP32 rate → full-rate FP16, no artificial limiter.

**CONFIDENCE:** CONFIRMED.

---

## E5 — Do tensor cores or DP4A exist on this silicon?

**HYPOTHESIS:** If GP100 carried hidden matrix hardware or int8 dot-product units, compiling
for `sm_60` would expose intrinsics, or SASS would contain them.

**TEST:** compile `wmma::fragment<...>` (`nvcuda::wmma`) and `__dp4a(...)` for `-arch=sm_60`,
then for `-arch=sm_61`.

**RESULT:** both fail for `sm_60` (`identifier "__dp4a" is undefined`; `wmma` namespace not
available); `__dp4a` compiles for `sm_61`, `wmma` for `sm_70+`.

**CONFIDENCE:** CONFIRMED — GP100 has neither DP4A (Pascal consumer `sm_61` feature) nor tensor
cores (Volta+). Quantised inference on this card saves *bandwidth only*, never arithmetic.

---

## E6 — HBM2 bandwidth versus spec

**TEST:** streaming `float4` read (1 GiB) and copy; L2-resident read (4 MiB × 16 passes).

**MEASUREMENTS:** read 605 GB/s, copy 513 GB/s (r+w), L2 1 397 GB/s, shared 8 312 GB/s
aggregate. Spec 732 GB/s → **82.7 %** for a pure-read stream.

**INTERPRETATION:** typical Pascal streaming efficiency (no ECC overhead here since ECC is
off). 82.7 % is not a limiter artefact: it moves with access pattern (copy = 70 %, L2 = 191 %
of DRAM spec, as expected from a cache).

**CONFIDENCE:** CONFIRMED (no anomaly).

---

## E7 — PCIe link

**MEASUREMENTS:** Gen3 ×8 (max capability ×16), H2D 6.03 GB/s, D2H 6.51 GB/s. Matches x8 Gen3
theoretical (~6.3 GB/s after 128b/130b + TLP overhead).

**INTERPRETATION:** host/platform limit (T3600 slot wiring), not a GPU restriction. It *is*
the binding constraint for multi-GPU model-parallel work, which is why it is in
`experiments/proposed_experiments.md`.

**CONFIDENCE:** CONFIRMED.

---

## E8 — What does the vendor-supported "gpumode" change actually alter?

**HYPOTHESIS:** If P100's exposed configuration lived in firmware, a vendor mode switch should
show up as a localised, structured ROM change.

**TEST:** structural parse of two 276 992-byte dumps (as-shipped vs after
`nvflash --gpumode graphics`) — `scripts/analyze_vbios.py`, `hardware/vbios_analysis.json`.

**RESULT:** the dumps are `NVGI`-wrapped (ROM base 0xAA1, "Version 86.00.4D.00.01").
**18 813 bytes differ, confined to seven 4 KiB pages inside `0x3A000–0x3FFF0`** (12 5xx-page
image); everything else is byte-identical. The changed block is a structured board-configuration
record, not code (it contains offset-encoded token strings, and the first tokens change
`BBX…` → `ECC…`).

**INTERPRETATION:** board configuration *is* firmware-resident and patchable by NVIDIA's own
tool — but that block selects the **BAR aperture / display-enabled strap**, not the SM count.
No SM/TPC field exists anywhere in the ROM (single BIT/DevInit table at ROM offset 0x111,
`NPDS` table at 0xE824). Resource enablement is therefore not a VBIOS decision.

**CONFIDENCE:** SUPPORTED (structural evidence; no board-config spec published).

---

## E9 — Does the vendor API agree about exposed cores?

**TEST:** `scripts/nvml_probe.py` → `nvmlDeviceGetNumGpuCores`.

**RESULT:** **3584** cores = 56 × 64. `cudaDeviceProp.multiProcessorCount` = 56. Power limit
250 W (min 125 W, default 250 W), perf state P0, throttle reasons `None`, ECC disabled,
`numGpuCores` consistent with the CUDA attribute.

**INTERPRETATION:** the *product configuration* is asserted consistently across three
independent interfaces (CUDA, NVML, hardware scheduler). A driver-only "hide 4 SMs" theory
would require all three to lie coherently *and* E1's staircase to lie.

**CONFIDENCE:** CONFIRMED.

---

## E10 — Inference-shaped throughput (what an AI workload can actually get)

**TEST:** `scripts/inference_shapes.cu` — batch-1 GEMV on a 4096² fp16 matrix, the same GEMV
with Q4_0-style 4-bit weights, `cublasHgemm` 4096³, and a block-size sweep.

| kernel | time | effective weight-stream | rate |
|---|---|---|---|
| gemv fp16 (32 MiB weights) | 0.120 ms | 279.6 GB/s | 8.3 kGEMV/s |
| gemv q4_0 (4.3 MiB weights) | 0.130 ms | 72.8 GB/s | 7.7 kGEMV/s |
| hgemm 4096³ | 8.20 ms | — | **16.77 TFLOPS** |
| q4 block sweep 64/128/256/512 | 0.129–0.134 ms | 70.7–72.9 GB/s | insensitive |

**INTERPRETATION:** my naive Q4 kernel is *compute*-bound at 73 GB/s (12 % of DRAM peak) —
dequantisation arithmetic, not bandwidth, is the wall, exactly as expected without DP4A.
Historical Ollama measurement on this host (prior session, same card): **40.8 tok/s** decode
for Qwen2.5-7B Q4_K_M at 4096 ctx, 100 % GPU. A 7B Q4 model needs ≈4.1 GB of weights per
token → 147 tok/s bandwidth ceiling at 605 GB/s, so the shipped stack sits at ~28 % of the
memory ceiling. **That gap is kernel efficiency, not hidden silicon.**

**CONFIDENCE:** CONFIRMED for the numbers; the 40.8 tok/s figure is prior-session evidence
(re-stated, not re-measured this session — Ollama's model blobs on this host are broken
pointers to `C:\Users\admin\...` and ComfyUI holds 7.1 GiB of VRAM).

**NEXT ACTION:** see proposed experiment #4.

---

## E11 — Is any single instruction pipe rate-limited? (the 170HX mechanism)

**HYPOTHESIS:** the CMP-170HX unlock (arXiv 2505.03782) works by routing work around a
*rate-limited FMA pipe*. If GP100 had such a limiter, FFMA would issue **slower** than
FADD/FMUL and produce less than 2× their FLOP rate.

**TEST:** `scripts/pipe_concurrency.cu` — identical 8-chain unrolled loops, three kernels
(FADD only, FMUL only, FFMA), 448 blocks × 1024 threads, 60 000 iterations, best of 5,
clock calibrated in-kernel at 1328.8 MHz.

**MEASUREMENTS** (`benchmarks/results/pipe_concurrency.log`):

| pipe | GFLOP/s | FLOP/SM/cycle | instruction rate |
|---|---|---|---|
| FADD | 4 477.4 | 60.2 | 4.477 G instr/s |
| FMUL | 4 477.7 | 60.2 | 4.478 G instr/s |
| FFMA | 8 700.2 | 116.9 | 4.350 G instr/s |

**EXPECTED if a limiter existed:** FFMA ≤ FADD in *instruction* rate, i.e. ≈1× their FLOP rate.
**ACTUAL:** FFMA issues at 97 % of the FADD/FMUL instruction rate and yields **exactly 1.94×**
their FLOPs. ADD and MUL are identical to each other (0.007 % apart).
**ALTERNATIVE EXPLANATIONS:** the 47 %-of-128 figure for ADD/MUL is instruction-issue limited at
8 chains (FADD latency is not hidden by 8 independent accumulators as well as FFMA is), which is
why the per-SM percentage is low for both — the load-bearing comparison is ADD vs MUL vs FMA
*relative* rate, which is clean.
**CONFIDENCE:** CONFIRMED — no pipe-specific rate limiter on this SKU.
**NEXT ACTION:** none.

---

## E12 — Do compute-bound kernels actually overlap? (fixes a weakness in this report)

**HYPOTHESIS:** `cudaDeviceProp.concurrentKernels = 1` might mean the card serialises kernels,
or the earlier "no overlap" observation (bandwidth-bound pair) might have been an artefact.

**TEST:** two FP64 kernels, 28 blocks × 1024 threads each, 40 KiB dynamic smem per block
(occupancy verified = 1 block/SM, so each stream wants 28 of the 56 SMs). Compare
(a) one 56-block kernel, (b) two 28-block kernels serial, (c) two 28-block kernels on two streams.

**MEASUREMENTS:**

| arrangement | time |
|---|---|
| one 56-block kernel | 3.87 ms |
| two 28-block, serial | 7.72 ms |
| two 28-block, two streams | **3.87 ms** → **1.99× speedup** |

**ACTUAL:** full overlap; two streams of half-GPU work take the same wall time as one full-GPU
kernel. `concurrentKernels = 1` is not a usable statement on Pascal.
**CONFIDENCE:** CONFIRMED. **NEXT ACTION:** none — this supersedes the bandwidth-bound test.

---

## E13 — Read the topology and fuse masks from silicon (the one thing source research cannot do)

**HYPOTHESIS:** the 4 missing SMs are disabled by per-TPC fuse masks, and the design maximum is
60 SMs — i.e. 60 − 4 = 56 should reconcile across three independent register blocks.

**TEST:** `sudo systemctl stop comfyui` (VRAM 7162 → 0 MiB), then `scripts/mmio_peek.c` mapping
BAR0 read-only under sudo. Every register read twice 2 ms apart; no writes; driver left bound.
GPU verified healthy afterwards (CUDA kernels ran, no Xid, ComfyUI restarted cleanly).

**MEASUREMENTS** (`benchmarks/results/mmio_peek.log`, full write-up `hardware/fuse_read.md`):

| Register | Offset | Value | Meaning |
|---|---|---|---|
| PMC_BOOT_0 | `0x000000` | `0x130000a1` | chipset `0x130` = GP100, rev `a1` |
| PUNITS_GPC_COUNT | `0x022430` | `6` | design 6 GPC |
| PUNITS_TPC_PER_GPC | `0x022434` | `5` | design 5 TPC/GPC → 30 TPC = **60 SMs** |
| FUSE_GPC_DISABLE | `0x021c1c` | `0x0` | no whole GPC disabled |
| FUSE_TPC_DIS_0 | `0x021c38` | `0x1` | GPC0 loses one TPC |
| FUSE_TPC_DIS_5 | `0x021c4c` | `0x8` | GPC5 loses one TPC |
| PGRAPH_GPC_COUNT | `0x409604` | `0x10080006` | live 6 GPC |
| PGRAPH_TPC_GPC0…5 | `0x502608+g*0x8000` | `4,5,5,5,5,4` | live 28 TPC = **56 SMs** |

**EXPECTED:** design 60, mask 2 TPC, live 56.
**ACTUAL:** exactly that. 60 − 4 = 56 closes against the scheduler measurement (E1) independently.
**ALTERNATIVE EXPLANATIONS:** `PUNITS_FUSE_CTRL` bit 11 (FUSE_READOUT_ENABLE per older envytools
docs) reads clear, so these could be POST-latched strap copies rather than raw fuse rows. Either
way they are real register contents consistent with an independent block, so the conclusion
survives; the word "fuse" means manufacturing-set configuration, not verified fuse row.
**CONFIDENCE:** CONFIRMED (masks and counts). Whether the two TPCs are *defective*: UNKNOWN.
**NEXT ACTION:** none read-only; the only remaining test is writing the mask, which is refused.

---

## E14 — Write a memory-bound Q4 decode kernel and find the real ceiling

**HYPOTHESIS:** the shipped 40.8 tok/s is far from what this card can do, because the earlier
comparison was against the DRAM ceiling (605 GB/s).

**TEST:** `scripts/q4_gemv.cu` — Q4_0 GEMV, 4096×4096 (9.00 MiB of weights+scales). Four
changes vs the naive kernel: 16-byte `uint4` weight loads (one load = one 32-weight Q4 block),
activation vector staged in 8 KiB shared memory, warp-per-row with lane-strided coalescing,
4-way split float accumulators. Plus a **loads-only control** with dequant replaced by an XOR
fold, to separate the memory wall from the arithmetic wall.

**MEASUREMENTS** (`benchmarks/results/q4_gemv.log`):

| kernel | time | rate |
|---|---|---|
| naive (baseline) | 0.143 ms | 66.0 GB/s |
| tuned, 4 / 8 / 16 warps per block | 0.046 / 0.045 / 0.045 ms | 205.8 / 207.7 / **211.9** GB/s |
| tuned with dequant removed | 0.028 ms | **337.4 GB/s** |
| correctness | — | **max rel err 0.000e+00, 0 rows off** |

**ACTUAL:** 3.21× over the naive baseline, bit-exact — but the loads-only control shows the
kernel is **ALU-bound**: 38 % of the time is dequant, so beating ~212 GB/s requires less
arithmetic per byte, and `sm_60` has no DP4A.
**BUG CAUGHT:** the first version added every product to *two* accumulators (an exact 2× error,
caught by the correctness check, not by eyeballing the speed). Recorded because a 3.2× speedup
that computes the wrong answer is worse than no optimisation.
**CONSEQUENCE:** the shipped stack (≈192 GB/s effective) is at **91 %** of this kernel, so the
real decode headroom is **≈10–15 %, not 2×**. The earlier "3.5×" claim is retracted in
`reports/performance_findings.md` and `FINAL_REPORT.md` Q7.
**CONFIDENCE:** CONFIRMED. **NEXT ACTION:** none worth taking.
