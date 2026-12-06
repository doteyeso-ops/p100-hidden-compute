# Capability comparison — P100 against its contemporaries

Vendor-datasheet figures are labelled **(spec)**; figures measured on this card are labelled
**(meas)**. The point of this table is not a benchmark contest — it is to show *which*
limitations are architectural (die census, memory type) and which are product segmentation
(FP64/FP16 rate, ECC, BAR aperture), because only the second class is ever "unlockable".

| GPU | Die | SMs | CC | FP32 | FP64 : FP32 | FP16 (no TC) | Memory | BW | TDP | Segmentation levers |
|---|---|---|---|---|---|---|---|---|---|---|
| **Tesla P100 PCIe 16GB** | GP100 | **56** of 60 | 6.0 | 9.3 TF (spec) / **8.70 TF (meas)** | **1:2** (spec) / 0.547 (meas) | **2×FP32** (spec) / 1.998 (meas) | 16 GB HBM2 | 732 GB/s (spec) / **605 GB/s (meas)** | 250 W | none found; BAR aperture by gpumode |
| Tesla P100 SXM2 | GP100 | 56 | 6.0 | 9.3 TF | 1:2 | 2× | 16 GB HBM2 | 732 GB/s | 300 W | NVLink instead of PCIe |
| Quadro GP100 | GP100 | 56 | 6.0 | 10.3 TF | 1:2 | 2× | 16 GB HBM2 | 717 GB/s | 235 W | display outputs, higher boost |
| Tesla P40 | GP102 | 60 | 6.1 | 12 TF | **1:32** | **1:64** | 24 GB GDDR5 | 346 GB/s | 250 W | FP64/FP16 gutted in silicon/driver |
| Tesla P4 | GP104 | 20 | 6.1 | 5.5 TF | 1:32 | 1:64 | 8 GB GDDR5 | 192 GB/s | 50–75 W | same, plus low clocks |
| GTX 1080 Ti | GP102 | 28 | 6.1 | 11.3 TF | 1:32 | 1:64 | 11 GB GDDR5X | 484 GB/s | 250 W | FP64/FP16 gutted |
| Tesla V100 | GV100 | 80 | 7.0 | 15.7 TF | 1:2 | 2× + tensor cores | 16/32 GB HBM2 | 900 GB/s | 250–300 W | tensor-core enablement, MIG on later parts |
| Tesla T4 | TU104 | 40 | 7.5 | 8.1 TF | 1:32 | 2× + tensor cores | 16 GB GDDR6 | 320 GB/s | 70 W | FP64 gutted, TC present |

## What the table demonstrates

1. **P100 is not segmented at all in compute rate.** It is the only 2016–2018 part where
   FP64 is 1:2 and FP16 is 2× FP32 with no qualifier. Measured ratios (E2, E4) match the
   datasheet to within 2 %, which is what "no limiter" looks like.
2. **The segmentation that *does* exist in Pascal lives in GP102/104/106** (1:32 FP64, 1:64
   FP16), and it is implemented as a hardware/driver rate selection, not by removing SMs.
   That is the mechanism that mattered for consumer cards — and P100 was exempt from it.
3. **SM count is a die-census decision, uniform across every GP100 product** (56/60). There is
   no GP100 SKU with 60 SMs, no "unlocked" GP100 part, and no product in this family whose SM
   count differs. That uniformity is itself evidence for yield-harvest disablement rather than
   marketing segmentation: a segmentation ladder would need a *cheaper* part with fewer SMs,
   which GP100 never had (GP104/106 filled those slots instead).
4. **The one configuration knob NVIDIA actually exposes on P100 is the BAR aperture** via
   `nvflash --gpumode {compute|graphics}` — and this card is currently in graphics mode
   (256 MiB BAR1), which is a real, measurable constraint for host-mapped access.

## Consequence for multi-GPU plans (secondary objective)

Two P100s are **two 16 GB devices**, not one 32 GB device. What is possible:

- **Pipeline / tensor parallelism** across two cards — works, but every token crosses PCIe.
  This host negotiates Gen3 **×8** (6.0–6.5 GB/s measured), and P100 PCIe has **no NVLink**
  (that is the SXM2 variant), so there is no peer-to-peer fast path; transfers land in host
  memory. Expect model-parallel overhead dominated by communication, not compute.
- **Independent replicas** of a ≤14 GB model (one per card) — the practical win, and the only
  configuration that uses both cards' full bandwidth.
- **CPU offload** (llama.cpp style) — works today and is what the current 40.8 tok/s Q4 result
  already relies on at 4096 context.

Chain-of-evidence: `research/architecture.md` (die census), `benchmarks/results/*` (measured
rates), `hardware/topology.md` (link width, BAR aperture).
