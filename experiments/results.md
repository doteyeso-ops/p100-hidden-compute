# Results summary (all numbers measured on this card unless marked *spec*)

Harness: `scripts/bench.cu` (v4), `scripts/inference_shapes.cu`, `scripts/smcount_probe.cu`,
`scripts/nvml_probe.py`, `scripts/discover_gpu.py`, `scripts/analyze_vbios.py`.
Runs: `benchmarks/results/bench{1,2,3,4}.{json,log}`, `inference1.log`, `smcount_probe.log`,
`telemetry-run1.csv`.
Conditions: 1328.8 MHz SM clock (calibrated in-kernel), 30–34 °C, 157 W peak of 250 W,
`throttle_reasons = None`, ECC off.

## Compute

| Metric | Measured | Architectural ceiling for 56 SMs @1328.8 MHz | % | Effective SMs |
|---|---|---|---|---|
| FP64 FMA | **4 758.2 GFLOP/s** | 4 764.1 | **99.9** | **55.95** |
| FP32 FMA | 8 700.0 GFLOP/s | 9 528.4 | 91.3 | 51.15 |
| FP16 packed FMA (`HFMA2`) | 17 396.4 GFLOP/s | 19 056.8 | 91.3 | 51.14 |
| IMAD (int32) | 6 147.7 G IMAD/s | model-dependent | — | — |
| cuBLAS SGEMM 4096³ | 8.33 TFLOPS | 9.53 | 87 | — |
| cuBLAS DGEMM 4096³ | 4.52 TFLOPS | 4.76 | 95 | — |
| cuBLAS HGEMM 4096³ | 16.77 TFLOPS | 19.06 | 88 | — |

Ratios: **FP64/FP32 = 0.547** (spec 0.5) · **FP16/FP32 = 1.998** (spec 2.0).

## Scheduler / topology (silicon, E13)

```
design  6 GPC x 5 TPC                  = 30 TPC = 60 SMs   0x022430 / 0x022434
fuse    GPC0 mask 0x1, GPC5 mask 0x8    =  2 TPC =  4 SMs   0x021c38 / 0x021c4c   (GPC mask = 0)
live    4 + 5 + 5 + 5 + 5 + 4          = 28 TPC = 56 SMs   0x409604 + 0x502608+g*0x8000
```

| Metric | Value |
|---|---|
| Driver-reported SMs | 56 |
| NVML-reported cores | 3 584 |
| **Scheduler-visible SMs (measured)** | **56** (one-wave→two-wave step at K = 57 blocks) |
| One-wave time / two-wave time | 22.58 ms / 45.16 ms (exactly 2×) |

## Memory

| Metric | Measured | Spec | % |
|---|---|---|---|
| HBM2 read | 605.2 GB/s | 732 | 82.7 |
| HBM2 copy (r+w) | 513.1 GB/s | 732 | 70.1 |
| L2-resident read | 1 397.2 GB/s | — | — |
| Shared aggregate | 8 311.6 GB/s | — | — |

## Interconnect

| Metric | Value |
|---|---|
| Link | Gen3 ×8 negotiated, ×16 capable |
| H2D / D2H | 6.03 / 6.51 GB/s |
| Kernel launch latency | 2.28 µs |
| 2-stream overlap, compute-bound (28+28 blocks, 1 block/SM) | **1.99×** (7.72 ms serial → 3.87 ms) — full overlap |

## Pipe-rate test (is any single pipe throttled?)

| pipe | GFLOP/s | FLOP/SM/cycle | instruction rate |
|---|---|---|---|
| FADD | 4 477.4 | 60.2 | 4.477 G instr/s |
| FMUL | 4 477.7 | 60.2 | 4.478 G instr/s |
| FFMA | 8 700.2 | 116.9 | 4.350 G instr/s |

ADD and MUL are identical; FFMA issues at 97 % of their instruction rate and yields **1.94×**
their FLOPs. No pipe is rate-limited relative to another — the signature the 170HX unlock
exploits is absent here.

## Inference-shaped

| Kernel | Time | Streaming rate |
|---|---|---|
| GEMV fp16, 4096² weights (32 MiB) | 0.120 ms | 279.6 GB/s |
| GEMV q4_0, same shape (4.3 MiB) | 0.130 ms | 72.8 GB/s (compute-bound on dequant) |
| Q4 block-size sweep 64…512 | 0.129–0.134 ms | flat → not launch or occupancy limited |

*Prior session, same card, shipped stack:* Qwen2.5-7B Q4_K_M 4096 ctx = **40.8 tok/s** decode,
100 % GPU (from `Desktop/T3600-P100-diagnostics/card-side-research/actual-card-backup/`).

## Reproducibility

Every compute number above was measured in **three or four separate process invocations**
(bench1–bench4). FP64 ranged 4 642–4 758 GFLOP/s across runs; the spread is the known
first-run clock ramp, and `bench3`/`bench4` (both after warm-up) agree within 0.03 %.
