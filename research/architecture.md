# GP100 (Pascal, `sm_60`) — die configuration and architecture

Scope: what GP100 is physically, and how the shipping products map onto that die.
The register-level mechanism for SM/TPC enumeration and disabling, with quoted source,
is in [`disabled_sms.md`](disabled_sms.md); this file states the architecture facts and
flags which of them are vendor-confirmed.

Primary source for everything in §1–§4: **NVIDIA "Tesla P100" whitepaper, WP-08019-001_v01.1**
(`https://images.nvidia.com/content/pdf/tesla/whitepaper/pascal-architecture-whitepaper.pdf`),
retrieved and text-extracted; line numbers below refer to that extraction.
Secondary: NVIDIA Tesla P100 PCIe datasheet, NVIDIA/PNY Quadro GP100 datasheet.

---

## 1. Identity

| Property | Value | Source |
|---|---|---|
| NVIDIA codename | GP100 | whitepaper |
| nouveau chipset | `nv130`, `.name = "GP100"` | `nvkm/engine/device/base.c:2075-2077` @ `b320789` |
| PCI device (this project) | `10de:15f8` (Tesla P100 PCIe 16 GB) | project context |
| Process | 16-nm FinFET (TSMC) | whitepaper L281, L253 |
| Transistors | 15.3 billion | whitepaper L279-280, L98 |
| Die size | 610 mm² | whitepaper Table 1, P100 column |
| CUDA compute capability | 6.0 (`sm_60`) | project context; consistent with product docs |
| Bus | PCIe 3.0 x16, plus NVLink (4 links on SXM2) | whitepaper L170-172 |

Note on the whitepaper's Table 1: `pdftotext -layout` interleaves the K40 / M40 / P100 columns,
so individual table cells cannot be quoted without care. The P100 column values that are
internally consistent are 56 SMs, 3584 FP32 cores, 1792 FP64 cores, 16 GB HBM2, 4096-bit,
300 W, 14336 KB register file (= 56 × 256 KB), 15.3 B transistors, 610 mm². All prose-derived
numbers in §2–§4 come from running text, not from that table.

---

## 2. Full-die topology (CONFIRMED — direct quote)

Whitepaper, lines 230–241:

> "GP100 is composed of an array of Graphics Processing Clusters (GPCs), Texture Processing
> Clusters (TPCs), Streaming Multiprocessors (SMs), and memory controllers. A full GP100
> consists of six GPCs, 60 Pascal SMs, 30 TPCs (each including two SMs), and eight 512-bit
> memory controllers (4096 bits total)."

> "Each GPC inside GP100 has ten SMs. Each SM has 64 CUDA Cores and four texture units. With 60
> SMs, GP100 has a total of 3840 single precision CUDA Cores and 240 texture units. Each memory
> controller is attached to 512 KB of L2 cache, and each HBM2 DRAM stack is controlled by a pair
> of memory controllers. The full GPU includes a total of 4096 KB of L2 cache."

> "Figure 7 shows a full GP100 GPU with 60 SM units (different products can use different
> configurations of GP100). The Tesla P100 accelerator uses 56 SM units."

So the hierarchy, top to bottom:

```
GP100 full die
├── 6 GPC
│   └── 5 TPC per GPC                 (10 SMs per GPC)
│       └── 2 SM per TPC              (64 FP32 cores each)
│           └── 2 processing blocks   (32 FP32 cores, 1 warp scheduler, 2 dispatch units each)
├── 8 × 512-bit memory controller     (4096-bit total, 512 KB L2 each → 4 MB L2)
└── HBM2: 1 stack per pair of controllers
```

Structural invariants worth memorising, because they drive every count in the driver:

* **SM per TPC = 2** (fixed on Pascal).
* **TPC per GPC = 5** on a full die (so 10 SM/GPC).
* **GPC = 6** on a full die.
* SM count = `2 × TPC count`; **never** 1 SM per TPC (see §6 for why this trips people up).

---

## 3. SM microarchitecture

Whitepaper, lines 310–322:

> "GP100's SM incorporates 64 single-precision (FP32) CUDA Cores. In contrast, the Maxwell and
> Kepler SMs had 128 and 192 FP32 CUDA Cores, respectively. The GP100 SM is partitioned into two
> processing blocks, each having 32 single-precision CUDA Cores, an instruction buffer, a warp
> scheduler, and two dispatch units. While a GP100 SM has half the total number of CUDA Cores of
> a Maxwell SM, it maintains the same register file size and supports similar occupancy of warps
> and thread blocks."

Lines 336–341:

> "Each warp scheduler (one per processing block) is capable of dispatching two warp instructions
> per clock."

> "One new capability that has been added to GP100's FP32 CUDA Cores is the ability to process
> both 16-bit and 32-bit precision instructions and data... FP16 operation throughput is up to
> twice FP32 operation throughput."

Per SM, therefore: 64 FP32 lanes (2 × 32), 32 FP64 lanes (2:1 FP32:FP64), 256 KB register file,
4 texture units, 2 warp schedulers, 4 dispatch units, FP16 at 2× FP32 rate via paired FP32 lanes.
Four texture units per SM × 60 SM = 240 TMU, which matches the quoted total.

---

## 4. Shipping configurations — every GP100 product is 56 SM

| Product | SMs | FP32 cores | FP64 cores | Memory | Source |
|---|---|---|---|---|---|
| Full GP100 die (no product) | 60 | 3840 | 1920 | — | whitepaper L233-237 |
| Tesla P100 SXM2 | 56 | 3584 | 1792 | 16 GB HBM2 | whitepaper L241; P100 datasheet |
| Tesla P100 PCIe 16 GB | 56 | 3584 | 1792 | 16 GB HBM2 | P100 datasheet |
| Tesla P100 PCIe 12 GB | 56 | 3584 | 1792 | 12 GB HBM2 | P100 datasheet (12/16 GB variants, 3584 cores) |
| Quadro GP100 | 56 | 3584 | 1792 | 16 GB HBM2 | NVIDIA/PNY Quadro GP100 datasheet: "3584 FP32 / 1792 FP64 CUDA cores" |

Two independent confirmations of 3584:

* Tesla P100 PCIe datasheet, retrieved: "`3584`" CUDA cores on the front page spec block, with
  "16GB CoWoS HBM2" and "12GB CoWoS HBM2" listed as memory options.
* NVIDIA/PNY Quadro GP100 datasheet, retrieved: "A single GP100 with 3584 FP32/1792 FP64 CUDA
  cores"; spec table "CUDA CORES ... 3584".

**Was there ever a 60-SM GP100 product?** No such product was found in any retrieved primary
source. The whitepaper explicitly says "different products can use different configurations of
GP100" and then names exactly one configuration (56). Every GP100 SKU in the Tesla/Quadro
lineup is 3584 cores. Status: **CONFIRMED-ABSENT** by targeted search (whitepaper + two
datasheets + product-page search); not proven impossible, since NVIDIA never published a
GP100 SKU list.

### The arithmetic of the missing 4 SMs

56 SM = 28 TPC. Splitting 28 TPC over 6 GPC with a 5-TPC-per-GPC maximum gives exactly one
sane layout: **4 GPC at 5 TPC + 2 GPC at 4 TPC = 20 + 8 = 28 TPC = 56 SM** (93.3 % of the die).

This is also what makes the P100 an interesting floorsweep case: RTAS'23 (*Hardware Compute
Partitioning on NVIDIA GPUs*, `cs.unc.edu/~jbakita/rtas23.pdf`) measured shipping Pascal dies and
found that the *pattern* of disabled TPCs varies from die to die. On two GP106 dies (Fig. 5):

> "Both dies have nine enabled TPCs, but not the same TPCs. The first TPC of GPC 1 is disabled
> at right, but not at left. Instead the first TPC of GPC 0 is disabled... This causes TPC 4 to
> be in GPC 0 at right, but in GPC 1 at left."

and, on why that happens:

> "This difference between dies stems from floorsweeping... As GPU dies have grown in size...
> the likelihood of die manufacturing errors has increased. Floorsweeping enables use of these
> imperfect dies by fusing off ("sweeping" away) the defective parts, allowing the remaining
> parts to function normally."

The P100-specific result in the same paper is Fig. 4, "Striped Mask on Tesla P100". Per-die
variation of *which* TPCs are missing was measured on GP106, not on two P100s; for P100 the
per-die mechanism is the same but the variation itself is inferred, not measured. Either way,
nothing guarantees that the two short GPCs are the same two on every card.

### Yield vs product definition — what is actually established

* CONFIRMED: the die has 60 SMs and the product has 56 (whitepaper).
* CONFIRMED: NVIDIA's floorsweeping practice exists and is applied per-die on this generation
  (RTAS'23 measurement, and NVIDIA's own use of the term in later documentation).
* **NOT CONFIRMED:** that NVIDIA harvested P100 specifically for yield, as opposed to defining
  the SKU at 56 for power/clock reasons. The whitepaper never says "yield". The 300 W SXM2 part
  at 56 SM is equally consistent with a deliberate power/thermal definition. Treat "the 4 SMs
  were removed because of defects" as **CLAIMED/INFERRED**, not established.
* There is no published statement of the defective-vs-disabled distinction for Pascal. GA100 has
  separate `OPT_GPC_DISABLE` and `OPT_GPC_DEFECTIVE` words (see `disabled_sms.md` §5.3); no
  equivalent is documented for GP100, so a Pascal fuse read cannot tell you whether a swept TPC
  is healthy silicon.

---

## 5. How the GPU presents this to software

Two views coexist, and they disagree by a factor of two if you are careless:

| View | Counts | Where |
|---|---|---|
| Hardware / nouveau `gr` | GPCs and **TPCs** (`gr->tpc_total`, `gr->sm_nr` = TPC count) | `nvkm/engine/gr/gf100.c:2010-2014`, `:1896-1911` |
| CUDA | SMs = 2 × TPC (`multiProcessorCount` = 56) | CUDA runtime |

RTAS'23 found the same thing from the other direction — that the ≤32-bit "SM mask" that CUDA
exposes is really a TPC mask on this generation:

> "The P100 and newer GPUs are configured more similarly to the GA100 in Fig. 2, with two SMs per
> TPC, whereas the GTX 1060 and older GPUs have a one-to-one SM to TPC ratio. This key
> difference, and substantial supporting results, points to the 'SM mask' actually serving as a
> TPC mask to the GPU."

> "Fig. 4. An 'SM mask' acting as a TPC mask on the Telsa P100 GPU."

Implication for any SM-recovery work: the granularity of anything you could enable or disable at
runtime is a **TPC (2 SMs)**, never a single SM. "Recovering 4 SMs" means "recovering 2 TPCs".

---

## 6. Traps

1. **`gp100_gr`'s `.gpc_nr = 6` / `.tpc_nr = 5` is not a die description.** It is a context-
   register layout constant; GP104 carries the identical values while being a 20-SM die. See
   `disabled_sms.md` §2.7.
2. **nouveau's `gr->sm_nr` is a TPC count**, one entry per TPC — do not read it as the SM count.
3. **The 60-SM figure is a die maximum, not a hardware configuration you can reach.** Nothing in
   the register model exposes a "60" to compare against; the design-count registers
   (`0x022430`/`0x022434`) report 6 and 5, and the live registers (`0x409604`, `0x502608+i*0x8000`)
   report what survived.
4. **Do not quote PUNITS/PFUSE addresses for GP100 without the variant caveat.** envytools pins
   the `HW_*`/`SW_*` disable masks to GF100:GM107 and the PFUSE `TPC_DISABLE_MASK` to G80:GF100.
   The Pascal-era fuse addresses actually used by research tooling (`0x021c1c`, `0x021c38+i*4`)
   are third-party, not vendor-published. Details in `disabled_sms.md` §2.5.

---

## 7. Open questions

1. Did any GP100 SKU (including partner/OEM or ES parts) ship above 56 SMs? Not found; unproven
   either way. The one lead — a 2023 HardForum for-sale thread advertising a "Rare Engineering
   Sample" Quadro GP100 — returned HTTP 403 and could not be read, so no ES SM count is available.
2. Which GPCs/TPCs are disabled on *this* card? Requires a read-only register measurement; see
   `disabled_sms.md` §4.
3. Is there a Pascal analogue of GA100's soft `RECONFIG` override (the path that took a 170HX
   from 70 to 74 SMs)? No documentation, no register with that role in envytools, no report.
4. Was the 56-SM definition yield-driven or power-driven? No primary source.

---

## 8. Sources

| URL | Proves |
|---|---|
| `https://images.nvidia.com/content/pdf/tesla/whitepaper/pascal-architecture-whitepaper.pdf` (WP-08019-001_v01.1) | 6 GPC / 60 SM / 30 TPC / 8×512-bit full die; 10 SM per GPC; 64 cores and 4 TMU per SM; 4096 KB L2; P100 = 56 SM; SM = 2 processing blocks of 32; 15.3 B transistors; 610 mm²; 16 nm |
| `https://www.nvidia.com/content/dam/en-zz/Solutions/Data-Center/tesla-p100/pdf/nvidia-tesla-p100-PCIe-datasheet.pdf` | Tesla P100 PCIe: 3584 CUDA cores, 12 GB and 16 GB HBM2 variants |
| `https://www.pny.com/file%20library/company/support/product%20brochures/nvidia%20quadro/english/pny-nvidia-quadro-gp100-datasheet-mixed-mode-computation.pdf` | Quadro GP100: 3584 FP32 / 1792 FP64 CUDA cores, 16 GB HBM2 |
| `https://www.cs.unc.edu/~jbakita/rtas23.pdf` | floorsweep definition; P100 TPC-level mask experiment; per-die variation of disabled TPCs; SM-mask-is-really-a-TPC-mask finding |
| `https://gitlab.freedesktop.org/drm/nouveau/-/raw/master/drivers/gpu/drm/nouveau/nvkm/engine/device/base.c` | `nv130` = "GP100" (lines 2075-2106) @ `b320789` |
| `https://gitlab.freedesktop.org/drm/nouveau/-/raw/master/drivers/gpu/drm/nouveau/nvkm/engine/gr/gf100.c` | live GPC/TPC readout, TPC-per-GPC programming, TPC-based sm_id (see `disabled_sms.md`) |
| `https://gitlab.freedesktop.org/drm/nouveau/-/raw/master/drivers/gpu/drm/nouveau/nvkm/engine/gr/gp100.c` | `gp100_gr` layout constants 6/5 (lines 127-129) |
