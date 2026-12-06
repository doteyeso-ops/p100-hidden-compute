# Hardware topology — what this card actually is

## Identity (read-only, verified 2026-11-11)

| Field | Value | Source |
|---|---|---|
| Marketing name | Tesla P100-PCIE-16GB | `nvidia-smi -L` |
| PCI ID | `10de:15f8`, revision `a1` | `lspci -nn` |
| Subsystem | `10de:118f` (NVIDIA reference board) | sysfs / NVML |
| Board part number | `900-2H400-0100-030` | `nvmlDeviceGetBoardPartNumber` |
| Serial | `0320318124462` | NVML |
| VBIOS | `86.00.4D.00.01`, board string `GP100 PH400 SKU 201 HBM2 VGA BIOS` | NVML + ROM strings |
| InfoROM | `H400.0201.00.08` | prior nvflash log |
| GPU UUID | `GPU-64adce08-eee5-7242-330b-a92a40d935c5` | `/proc/driver/nvidia` |
| Bus | `0000:03:00.0` (behind the T3600 root port at `00:03.0`) | `lspci -t` |
| Config | **PCIe add-in card** (not SXM2) | `Bus Type: PCIe` in `/proc/driver/nvidia` |

## Exposed compute

| Field | Value |
|---|---|
| Compute capability | 6.0 (`sm_60`) |
| SMs | **56** (driver attribute; NVML `numGpuCores` = **3584**) |
| Threads / SM | 2048 (max 1024 per block) |
| Registers / SM | 65 536 (32-bit) |
| Shared memory / SM | 65 536 B (48 KiB max per block by default) |
| Warp | 32 |
| L2 | 4 MiB (4 194 304 B) |
| Async engines | 2 |
| Concurrent kernels | 1 (attribute; see note) |
| FP64:FP32 ratio | 1:2 (`singleToDoublePrecisionPerfRatio` = 2) |

## Memory

| Field | Value |
|---|---|
| Capacity | 16 384 MiB HBM2 |
| Bus width | 4096 bit |
| Memory clock | 715 MHz (HBM2 effective 1.43 Gb/s/pin) |
| Theoretical bandwidth | 4096 bit × 1.43 Gb/s ÷ 8 = **732 GB/s** |
| Measured read bandwidth | 605 GB/s (82.7 %) |
| Measured copy (r+w) | 513 GB/s |
| L2-resident read | 1 397 GB/s |
| Shared-memory aggregate | 8 312 GB/s |
| ECC | **Disabled** (current = pending = disabled) |

## PCIe / platform

| Field | Value |
|---|---|
| Link | 8.0 GT/s (Gen3) × **8 lanes**, max capability ×16 |
| Measured H2D / D2H | 6.03 / 6.51 GB/s (consistent with x8 Gen3) |
| BAR0 | 16 MiB @ `fa000000` (registers) |
| BAR1 | **256 MiB** @ `c0000000` ← *graphics-mode aperture* |
| BAR3 | 32 MiB @ `d0000000` |
| BAR5 | 128 B I/O |
| IOMMU group | none (no `iommu_group` link) |
| Kernel cmdline | `pci=realloc=on` (added during the earlier POST work) |

### Why BAR1 matters here
The full GP100 die is normally presented with a **16 GiB** BAR1 in *compute* mode. This card
was deliberately switched to **graphics mode** (`nvflash --gpumode graphics`, verified by
before/after ROM dumps and a 256 MiB BAR1) so that the aging T3600 firmware could allocate
its aperture at POST. That trade is real and measurable and it is the only "product
configuration" change this investigation found that is actually available on this hardware:

- graphics mode → POSTs in the T3600, BAR1 256 MiB (limits host-mapped / zero-copy windows);
- compute mode → BAR1 16 GiB, but this host does not complete POST with the card installed.

Anything that needs a wide VRAM aperture (host-mapped large buffers, some multi-GPU P2P
schemes, some direct-storage / GPUDirect paths) is constrained *right now* by that 256 MiB
window, not by silicon.

## Die-level organisation (GP100, from NVIDIA's whitepaper)

- 6 GPCs × 10 SMs = **60 SMs** on the full die; 64 FP32 + 32 FP64 lanes per SM.
- 30 TPCs (2 SMs each); 8 HBM2 stacks of 4 GiB on a 4096-bit bus (4 stacks on the 12 GB SKU).
- Shipping P100/Quadro GP100 parts enable **56 SMs**; 4 SMs are not enumerated.
  See `research/disabled_sms.md` for the disablement mechanism, and
  `benchmarks/results/smcount_probe.log` for the measurement that the extra 4 are not
  schedulable on this card.

## Telemetry envelope (measured)

| Condition | Temp | Power | SM clock |
|---|---|---|---|
| Idle | 30–32 °C | 35 W | 1189 MHz |
| Full-precision microbenchmark (FP64/FMA) | 34 °C | 157 W peak | 1328 MHz |
| Throttle reasons reported | — | — | `None` |

Power headroom is large (157 W of a 250 W limit) because single-precision FMA on 56 SMs
cannot saturate a 250 W board — GP100's TDP is sized for FP64 + HBM2 traffic together.
