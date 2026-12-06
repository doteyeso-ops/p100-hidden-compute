# HBM2 memory configuration

## What the card reports

| Field | Value | Source |
|---|---|---|
| Framebuffer total | **16 384 MiB** | `nvidia-smi -q -d MEMORY` |
| Driver-reserved | **115 MiB** | same (context/ECC-tag/allocator overhead) |
| BAR1 window | 256 MiB total, 2 MiB used | same (graphics mode) |
| Bus width | **4096 bit** | `cudaDeviceProp.memoryBusWidth` |
| Memory clock | 715 MHz | `nvidia-smi`, `cudaDeviceProp.memoryClockRate` |
| Theoretical bandwidth | 4096 bit × 1.43 Gb/s/pin ÷ 8 = **732 GB/s** | vendor spec |
| Measured read | **605 GB/s** (82.7 %) | E6 |
| Measured copy (r+w) | 513 GB/s | E6 |
| L2-resident read | 1 397 GB/s | E6 |
| ECC | Disabled (current = pending) | NVML |

## Physical organisation (GP100)

- 4 HBM2 stacks on the 16 GB SKU, each stack 4 × 4 GiB, 1024-bit per stack → 4096-bit total.
  The 12 GB SKU de-populates one stack (3072-bit), which is why 12 GB parts show ~549 GB/s.
- Memory controllers sit on the die edge; GP100 exposes them through the same crossbar that
  serves the SMs, so SM-count and memory-bandwidth limits are independent.

## Is there hidden VRAM? — evidence-based answer: no

- `Total = 16 384 MiB` is reported identically by NVML, `nvidia-smi`, and CUDA; `Reserved` is
  115 MiB, i.e. normal driver overhead, not a wholesale hidden partition.
- 16 384 MiB is exactly 4 × 4 GiB of HBM2 = the physical population. A 12 GB board reports
  12 288 MiB; there is no "32 GB reported as 16" configuration in the GP100 firmware table.
- **Limitation of this session's test:** a full-capacity `cudaMalloc` sweep to the top of the
  framebuffer could not be run, because the user's ComfyUI pipeline is holding 7 162 MiB
  (verified via `nvidia-smi --query-compute-apps`). That sweep is proposed as experiment #6
  rather than performed badly. What *was* verified: 1 GiB `cudaMalloc` + full-device `memset`
  streaming at 513 GB/s across the entire 1 GiB (no faults, no Xid), i.e. allocated pages are
  real and error-free right through the streamed range.
- ECC being off means there is no ECC capacity/bandwidth tax in the measurements above.

## Bandwidth efficiency, explained

82.7 % of theoretical on a pure-read stream is normal Pascal behaviour:

- HBM2 refresh + row-activation overhead: ~5–8 %.
- 128-byte sectors requested by `float4` per thread with a 1 GiB stride pattern: good but not
  perfect coalescing at the tail.
- Copy (r+w) drops to 70 % because read/write turnaround on the same banks costs bus efficiency.
- The L2 figure (1 397 GB/s = 191 % of DRAM spec) is the expected cache win and confirms the
  DRAM number is not a ceiling imposed somewhere else in the fabric.

**Verdict:** no evidence of disabled memory channels, no evidence of an artificial bandwidth
cap, and no capacity to recover. 732 GB/s spec → 605 GB/s achievable is what this silicon does.
