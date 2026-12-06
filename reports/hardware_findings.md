# Hardware findings

Full data: `hardware/inventory.json`, `hardware/nvml_probe.json`, `hardware/topology.md`.

## Identity is resolved, not assumed

`10de:15f8` rev `a1`, subsystem `10de:118f`, board `900-2H400-0100-030`, VBIOS
`86.00.4D.00.01`, board string `GP100 PH400 SKU 201 HBM2 VGA BIOS`, serial `0320318124462`,
PCIe add-in card (not SXM2) at `0000:03:00.0`. 16 384 MiB HBM2 on a 4096-bit bus, 115 MiB
driver-reserved. ECC disabled. Power limit 250 W (= default = max; min 125 W).

## The 4-SM question, answered three ways

| Probe | Result | What it excludes |
|---|---|---|
| Wave-quantisation staircase (E1) | flat to K=56, exactly 2× from K=57 | blocks being placed on hidden SMs |
| FP64 ceiling (E2) | 99.9 % of the 56-SM maximum | extra SMs contributing math |
| API agreement (E9) | CUDA 56 / NVML 3 584 cores / scheduler 56 | a single-layer API mistatement |

The staircase probe is the important addition because it is independent of the driver's claims:
it times real work while forcing one block per SM, so the step position *is* the hardware's SM
count. 22.58 ms → 45.16 ms at K=57 is the cleanest possible signature of "56, not 60".

## Memory

16 384 MiB reported by all three interfaces, 115 MiB reserved, 605 GB/s achieved read of a
732 GB/s spec (82.7 %). Copy drops to 513 GB/s (70 %) as expected from bank turnaround; L2
serves 1 397 GB/s. No evidence of a disabled memory partition, and the capacity matches the
physical 4 × 4 GiB HBM2 population exactly. The full-framebuffer integrity sweep was *not* run
(ComfyUI holds 7.1 GiB) and is proposed (#6) rather than fudged.

## Platform

PCIe **Gen3 ×8** negotiated of ×16 capable (6.0/6.5 GB/s measured, consistent). BAR1 is
**256 MiB** — graphics mode — which is the deliberate trade that lets this T3600 complete POST.
BAR0 16 MiB, BAR3 32 MiB, no IOMMU group. `pci=realloc=on` is on the cmdline from the earlier
POST work and should not be removed casually.

## Thermals and clocks

Idle 30 °C / 35 W / 1189 MHz; loaded 34 °C / 157 W peak / **1328.8 MHz** (calibrated in-kernel,
not taken from the driver). No throttle bits at any point. The 157 W ceiling under pure-FMA load
is expected: a 250 W board limit is sized for FP64 + HBM2 traffic, not one pipe in isolation.
