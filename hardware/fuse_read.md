# Fuse read — the four missing SMs, located on silicon

**Executed:** 2026-11-11, ComfyUI service stopped (`systemctl stop comfyui`, VRAM 7162 → 0 MiB),
driver left bound, BAR0 mapped read-only with `scripts/mmio_peek.c` under sudo.
**Raw log:** `benchmarks/results/mmio_peek.log`. Every value read twice, 2 ms apart; all stable.
**No writes of any kind were made.** GPU verified healthy afterwards (CUDA kernels ran, no Xid,
31 °C / 30 W idle, ComfyUI restarted and re-allocated VRAM normally).

## Raw values

| Register | Offset | Value | Meaning |
|---|---|---|---|
| PMC_BOOT_0 | `0x000000` | `0x130000a1` | chipset `0x130` = **GP100**, silicon rev `a1` |
| PUNITS_GPC_COUNT | `0x022430` | `6` | **design = 6 GPCs** |
| PUNITS_TPC_PER_GPC | `0x022434` | `5` | **design = 5 TPC/GPC** |
| PUNITS_FUSE_CTRL | `0x022400` | `0x00010000` | readout-enable bit 11 **clear** (see caveat) |
| FUSE_GPC_DISABLE | `0x021c1c` | `0x00000000` | **no whole GPC is disabled** |
| FUSE_TPC_DIS_0 (GPC0) | `0x021c38` | `0x00000001` | **one TPC disabled** |
| FUSE_TPC_DIS_1 (GPC1) | `0x021c3c` | `0` | — |
| FUSE_TPC_DIS_2 (GPC2) | `0x021c40` | `0` | — |
| FUSE_TPC_DIS_3 (GPC3) | `0x021c44` | `0` | — |
| FUSE_TPC_DIS_4 (GPC4) | `0x021c48` | `0` | — |
| FUSE_TPC_DIS_5 (GPC5) | `0x021c4c` | `0x00000008` | **one TPC disabled** |
| PGRAPH_GPC_COUNT | `0x409604` | `0x10080006` | live: **6 GPCs** (bits 4:0) |
| PGRAPH_TPC_GPC0…5 | `0x502608 + g*0x8000` | `4, 5, 5, 5, 5, 4` | live TPC counts per GPC |

## The three-way agreement (this is the point)

```
design : 6 GPC x 5 TPC                  = 30 TPC = 60 SMs   (0x022430 / 0x022434)
fuses  : GPC0 loses 1 TPC, GPC5 loses 1  =  2 TPC =  4 SMs   (0x021c38 = 0x1, 0x021c4c = 0x8)
live   : 4+5+5+5+5+4                    = 28 TPC = 56 SMs   (0x409604 + per-GPC 0x…2608)
```

Three independent register blocks now say the same thing, and the arithmetic closes exactly:
**60 − 4 = 56**. The four SMs are two TPCs, and they are gone at the fuse level, not filtered by
the driver, not hidden by the VBIOS.

## What is now CONFIRMED rather than CLAIMED

1. The disable is **per-TPC fusing**, not whole-GPC removal — GPC disable mask reads **0**.
2. The two affected TPCs sit in the **two outermost GPCs** (GPC0 and GPC5), and at **different
   TPC indices** (mask `0x1` in GPC0 vs `0x8` in GPC5).
3. The live GR count that the driver trusts registers as **28 TPC / 56 SMs**, matching
   `cudaDeviceProp` and NVML's 3 584 cores.

## Inference (labelled as inference, not measurement)

A *deliberate* product-segmentation pattern would normally disable a whole GPC, or the same TPC
index across all GPCs, so the part stays geometrically symmetric. Disabling one TPC in each of
the two edge GPCs, at *different* indices, is the shape of **yield harvesting of two specific
defective TPCs**. This is consistent with the fact that no GP100 product shipped with 60 SMs
ever existed — a die that could pass with all 30 TPCs would have been sold as something.

**CONFIDENCE: SUPPORTED (strong pattern, no vendor confirmation).** It cannot be upgraded to
CONFIRMED without NVIDIA's yield data, and it cannot be tested by re-enabling the TPCs without a
write that may simply hang the GPU (defective units do not work when un-fused).

## Caveat worth stating

`PUNITS_FUSE_CTRL` bit 11 (documented as FUSE_READOUT_ENABLE in envytools, for older chips) reads
**clear**, yet the mask registers returned non-trivial, self-consistent values. Two readings are
possible: (a) on GP100 that bit gates a different fuse window than the `0x021c00` block, or
(b) these are strap copies latched at POST rather than raw fuse rows. Either way the values are
real register contents that agree with a completely independent block (PGRAPH), so the conclusion
does not depend on which is true. It does mean the word "fuse" here should be read as
"manufacturing-set, non-volatile configuration", not as "verified fuse row".

## What this does *not* change

- The SMs are not schedulable (E1 staircase: 56), so this is not a hidden 7.14 %.
- Enabling them would require writing these masks (or their override) — no documented GP100
  override, no recovery path on a headless card, and if the units are defective it would produce
  wrong results or a hang rather than free performance. **Not attempted.**
