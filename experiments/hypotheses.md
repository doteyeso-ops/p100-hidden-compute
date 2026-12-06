# Hypotheses under test

Each hypothesis is falsifiable and mapped to the experiment that could kill it. Status is
current as of 2026-11-11.

| ID | Hypothesis | Falsified if | Test | Status |
|---|---|---|---|---|
| H1 | The four GP100 SMs absent from the P100 configuration are physically present but not enumerated (a "hidden" 7.14 %) | The hardware scheduler never places blocks on them | E1 staircase probe | **DISPROVEN for scheduling.** Blocks are placed on exactly 56 SMs, verified twice |
| H2 | The missing SMs are functional but merely fused off in a *reversible* way | Compute throughput never exceeds the 56-SM architectural ceiling | E2 FP64 ceiling | **DISPROVEN.** FP64 = 99.9 % of ceiling; four more SMs would have produced 107 % |
| H3 | A driver- or firmware-imposed rate limiter caps FP64 or FP16 below the silicon's capability (as on consumer Pascal) | Measured ratios match the datasheet's 1:2 and 2:1 | E2, E4 | **DISPROVEN.** 0.547 FP64/FP32, 1.998 FP16/FP32 |
| H4 | GP100 contains undocumented matrix / int8-dot hardware not exposed by CUDA 6.0 | No such instruction exists for `sm_60` in either the ISA surface or the SASS | E5, SASS inspection | **DISPROVEN** (no DP4A, no WMMA, no exotic opcodes in emitted SASS) |
| H5 | HBM2 capacity or bandwidth is artificially restricted | Reported capacity ≠ physical population; bandwidth far below 80 % | E6, memory config | **DISPROVEN.** 16 384 MiB = 4 × 4 GiB; 605/732 GB/s = 82.7 % |
| H6 | The card's exposed configuration lives in firmware and could be patched (the "gpumode" class of change) | The ROM contains no resource-count field and the vendor's own change only moves the BAR aperture | E8 | **SUPPORTED, but not compute-relevant.** Configuration *is* firmware-resident (~20 KB block), yet that block holds the aperture/display strap, not SM counts |
| H7 | PCIe is the real constraint on multi-GPU work here | Link negotiates x16 | E7 | **SUPPORTED (constraint confirmed).** Gen3 ×8, 6.0–6.5 GB/s |
| H8 | Local inference is limited by the card's compute rather than by kernel memory efficiency | Decode rate close to memory-bound ceiling | E10 + prior Ollama evidence | **SUPPORTED (efficiency-limited).** ~28 % of the bandwidth ceiling |
| H9 | An undocumented GPIO/strap or engineering-sample configuration exists that enables 60 SMs | Any GP100 product or ES part with >56 SMs | research | **UNTESTED / no evidence found** (see `research/disabled_sms.md`) |
| H10 | Enabling ECC changes measured bandwidth materially | delta < noise | proposed #3 | **UNTESTED (needs config change)** |
| H11 | Compute-bound kernels overlap across streams on this card | no speedup on 2 streams | E12 | **CONFIRMED (they overlap, 1.99×)** — `concurrentKernels = 1` is misleading |
| H12 | One instruction pipe (e.g. FMA) is rate-limited, the 170HX mechanism | FMA issues slower than ADD/MUL | E11 | **DISPROVEN.** FADD = FMUL = 4.48 G instr/s; FFMA = 4.35 G instr/s (97 %) and 1.94× the FLOPs |
