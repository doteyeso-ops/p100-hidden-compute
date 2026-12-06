# Software-restriction findings

Question: does the driver/firmware/API stack withhold compute the silicon has?

**Answer: no restriction was found, and the tests were designed so that a restriction would have
been visible as a number.**

| Signature a restriction would leave | Test | Measured | Verdict |
|---|---|---|---|
| FP64 below the 1:2 architectural ratio | FP64 FMA | 0.547 × FP32 | none |
| FP16 throttled (as on GP102/104/106) | packed FP16 FMA + `cublasHgemm` | 1.998 × FP32; 16.77 TFLOPS | none |
| Throughput below `SMs × pipe × clock` | FP64 ceiling | 99.9 % | none |
| Clock capped below boost | calibrated in-kernel clock, NVML | 1328.8 MHz = max; `throttle_reasons = None` | none |
| Power cap reduced by SKU | NVML | 250 W default = max | none |
| Capability gated by device ID | cross-check against datasheet | matches | none |
| Per-process compute policy | `Compute Mode = Default`, no MIG, no vGPU | default | none |

## What the driver *does* control, verified

- **BAR aperture via firmware mode** (graphics 256 MiB vs compute 16 GiB). Real, measurable,
  and currently in the restrictive mode. It limits host-mapped/zero-copy windows only.
- **ECC state** (currently off — a config choice, not a limiter).
- **Nothing else found** in the exposed surface: no clocks table restriction, no SM mask, no
  operation mode.

## The stack's honesty is self-consistent

`cudaDeviceProp` = 56 SMs and `nvmlDeviceGetNumGpuCores` = 3 584 both reduce to the same die
census, and the hardware scheduler independently confirms it. Driver-side fabrication would
require three separate code paths plus the block scheduler to agree — and would still not explain
why FP64 lands *exactly* on the 56-SM ceiling rather than a bit under it.

## Known gaps in this analysis (stated, not hidden)

1. NVIDIA's Pascal kernel module is a binary blob (open kernel modules start at Turing), so the
   driver's own topology read cannot be cited from source. The mechanism is established from
   nouveau, which performs the same register reads: live counts from `0x409604` and
   `0x502608 + gpc*0x8000`, design maximum from `0x022430`/`0x022434` — all quoted with file and
   line numbers in `research/disabled_sms.md`, and spot-verified against the fetched tree.
2. No live register peek was possible while `nvidia` owned the device; that is proposed
   experiment #1 with a maintenance window rather than attempted unsafely.
3. `concurrentKernels = 1` is reported by CUDA but is not meaningful on Pascal; my overlap test
   was bandwidth-bound and therefore proves nothing about concurrency. Labelled as a weakness
   and proposed as experiment #2.
