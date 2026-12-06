# GP100 / Pascal — how SMs and TPCs are enumerated and disabled

Status: code-and-documentation research only. No live register access was possible (the
proprietary NVIDIA driver, 580.178.04, owns the device), so **nothing here is a measurement
of the card in this project**. Every address below is quoted from a source that was actually
retrieved; the exact file, line numbers, and commit are given with each quote.

Sources read (all fetched during this research):

| What | Pin |
|---|---|
| nouveau kernel driver | `gitlab.freedesktop.org/drm/nouveau`, branch `master`, HEAD = `b320789d6883cc00ac78ce83bccbfe7ed58afcf0` ("Linux 6.17-rc4", 2025-08-31) |
| envytools register database | `github.com/envytools/envytools`, `master`, HEAD = `f102b82381f3f11cee113d16374c87091db039d9` (2023-10-26) + published docs at `envytools.readthedocs.io/en/latest` |
| nvdebug (UNC, academic) | `github.com/gohar94/nvdebug`, `master` |
| NVIDIA open-gpu-kernel-modules | `github.com/NVIDIA/open-gpu-kernel-modules`, `main` (`src/common/inc/swref/published/...`) |
| GP100 whitepaper | NVIDIA WP-08019-001_v01.1, `images.nvidia.com/content/pdf/tesla/whitepaper/pascal-architecture-whitepaper.pdf` |

---

## 1. Verdict up front

* The SM/TPC count that any driver sees on GP100 comes from **two live GR registers read at
  GR init**, not from the fuse block and not from the VBIOS: `0x409604` (GPC count) and one
  `0x502608 + gpc*0x8000` per GPC (TPC count in that GPC). Confirmed in nouveau source and,
  independently, in envytools' register database (both are the PGRAPH "CTXCTL UNITS" registers).
* The *design* (maximum) topology is a **separate, documented** pair of registers at
  `0x022430` / `0x022434` (GPCs, TPCs per GPC). Two independent sources agree on these addresses.
* The devices that actually gate units are **fuses** in the `PFUSE` window at `0x021000`.
  For the pre-Ampere family (which includes Pascal) a widely used research tool reads a GPC
  disable mask at `0x021c1c` and a per-GPC TPC disable mask at `0x021c38 + gpc*4`.
  **None of these fuse offsets is in any NVIDIA-published document for Pascal** — Pascal's
  register headers are not published at all, and envytools' published fuse doc stops at GF100.
* nouveau **never reads the TPC-disable fuse**. It trusts the live GR count registers. There
  is therefore no "unlock knob" in nouveau, and reading the fuse is the only way to see
  *why* a TPC is missing.
* Nothing found supports a soft/strap re-enable of Pascal SMs. The disable is fuse-level and
  one-way in every mechanism that is documented for this generation.

### 1.1 MEASURED ON THIS CARD (2026-11-11, read-only BAR0 peek — supersedes the CLAIMED status)

This section was added after the source research above, when the GPU was freed up and the
registers could be read directly (`scripts/mmio_peek.c`, log in
`benchmarks/results/mmio_peek.log`, write-up in `hardware/fuse_read.md`). No writes were made.

| Register | Offset | Read | Effect |
|---|---|---|---|
| PUNITS_GPC_COUNT | `0x022430` | `6` | design 6 GPCs |
| PUNITS_TPC_PER_GPC | `0x022434` | `5` | design 5 TPC/GPC → **30 TPC = 60 SMs** |
| FUSE_GPC_DISABLE | `0x021c1c` | `0x0` | no whole GPC removed |
| FUSE_TPC_DIS_0 / _5 | `0x021c38` / `0x021c4c` | `0x1` / `0x8` | **exactly 2 TPCs disabled** |
| PGRAPH_GPC_COUNT | `0x409604` | `0x10080006` | live 6 GPCs |
| PGRAPH_TPC_GPC0..5 | `0x502608 + g*0x8000` | `4,5,5,5,5,4` | live **28 TPC = 56 SMs** |

So the mechanism class assumed above is now **CONFIRMED on silicon**, and the granularity is
per-TPC, not per-GPC: the part loses one TPC in GPC0 and one in GPC5, at different TPC indices.
60 − 4 = 56 closes exactly against the scheduler measurement in `experiments/executed_tests.md`
(E1). Whether those two TPCs were defective is still UNKNOWN; the pattern (asymmetric, edge
GPCs) is *consistent with* yield harvesting and inconsistent with a tidy segmentation ladder.

---

## 2. The chain, step by step

### 2.1 Device ID → chipset → which subdevice drivers are used

The chipset is **not** looked up in a PCI ID table. nouveau reads PMC boot register 0 and decodes
it — `nvkm/engine/device/base.c`, lines 3176 and 3198–3200:

```c
3176| 	boot0 = nvkm_rd32(device, 0x000000);
...
3198| 	/* determine chipset and derive architecture from it */
3199| 	if ((boot0 & 0x1f000000) > 0) {
3200| 		device->chipset = (boot0 & 0x1ff00000) >> 20;
```

then (line 3226):

```c
3226| 		case 0x130: device->card_type = GP100; break;
```

`device->chipset` selects the chip table, `nvkm/engine/device/base.c` lines 2075–2106 (tag
`b320789`):

```c
2075| static const struct nvkm_device_chip
2076| nv130_chipset = {
2077| 	.name = "GP100",
2078| 	.acr      = { 0x00000001, gm200_acr_new },
...
2085| 	.fuse     = { 0x00000001, gm107_fuse_new },
...
2097| 	.top      = { 0x00000001, gk104_top_new },
...
2102| 	.gr       = { 0x00000001, gp100_gr_new },
```

So for a GP100 (project device PCI `10de:15f8`, chipset decoded as `0x130`):

* fuse subdevice = `gm107_fuse_new`
* top subdevice = `gk104_top_new`
* GR engine = `gp100_gr_new`

### 2.2 The fuse read window (and its enable bit)

`nvkm/subdev/fuse/gm107.c`, lines 28–33 — GP100 uses this exact function:

```c
28| static u32
29| gm107_fuse_read(struct nvkm_fuse *fuse, u32 addr)
30| {
31| 	struct nvkm_device *device = fuse->subdev.device;
32| 	return nvkm_rd32(device, 0x021100 + addr);
33| }
```

So a "fuse offset" `X` is MMIO `0x021100 + X`. The older (Fermi) implementation shows the
readout gate explicitly — `nvkm/subdev/fuse/gf100.c`, lines 35–41:

```c
35| 	fuse_enable = nvkm_mask(device, 0x022400, 0x800, 0x800);
36| 	unk = nvkm_mask(device, 0x021000, 0x1, 0x1);
37| 	val = nvkm_rd32(device, 0x021100 + addr);
38| 	nvkm_wr32(device, 0x021000, unk);
39| 	nvkm_wr32(device, 0x022400, fuse_enable);
```

`0x022400` bit 11 is named by envytools — `rnndb/bus/punits.xml`, lines 11–14:

```xml
11|<array name="PUNITS" offset="0x022400" stride="0x400" length="1" variants="GF100-">
12|	<reg32 offset="0x000" name="FUSE_CONTROL">
13|		<bitfield pos="11" name="FUSE_READOUT_ENABLE"/>
14|	</reg32>
```

That is an independent confirmation of nouveau's `0x022400, 0x800`: **bit 11 =
`FUSE_READOUT_ENABLE`**. Note this is a *control* bit in a normal MMIO register, not a fuse.

### 2.3 The design (maximum) topology: `0x022430` / `0x022434`

envytools, `rnndb/bus/punits.xml`, lines 36–44 (note: **no upper variant bound**, so these
apply from GF100 onward, i.e. to GP100):

```xml
36|	<reg32 offset="0x028" name="UNK028"/> <!-- 800/ffffffff/0 -->
37|	<reg32 offset="0x030" name="DESIGN_GPC_COUNT"/>
38|	<reg32 offset="0x034" name="DESIGN_TPC_PER_GPC_COUNT"/>
39|	<reg32 offset="0x038" name="DESIGN_PART_COUNT"/>
40|	<reg32 offset="0x03c" name="DESIGN_MC_COUNT" variants="GF108:GF110 GF119-"/>
...
44|	<reg32 offset="0x04c" name="DESIGN_UNK7_COUNT" variants="GM107-"/>
```

`0x022400 + 0x030` = **`0x022430` = DESIGN_GPC_COUNT**, `0x022400 + 0x034` = **`0x022434`
= DESIGN_TPC_PER_GPC_COUNT**.

The nvdebug research tool (UNC) names the same two addresses `PTOP` scaling registers —
`nvdebug.h`, lines 906–907:

```c
906|#define NV_PTOP_SCAL_NUM_GPCS 0x00022430
907|#define NV_PTOP_SCAL_NUM_TPC_PER_GPC 0x00022434
```

Two independent databases, same addresses, different naming conventions
(`PUNITS.DESIGN_*` vs `PTOP_SCAL_*`). Treat as solid.

### 2.4 The live (active) topology: `0x409604` and `0x502608 + gpc*0x8000`

`nvkm/engine/gr/gf100.c`, `gf100_gr_oneinit()`, lines 2009–2014:

```c
2009| 	gr->rop_nr = gr->func->rops(gr);
2010| 	gr->gpc_nr = nvkm_rd32(device, 0x409604) & 0x0000001f;
2011| 	for (i = 0; i < gr->gpc_nr; i++) {
2012| 		gr->tpc_nr[i]  = nvkm_rd32(device, GPC_UNIT(i, 0x2608));
2013| 		gr->tpc_max = max(gr->tpc_max, gr->tpc_nr[i]);
2014| 		gr->tpc_total += gr->tpc_nr[i];
```

with `GPC_UNIT` from `nvkm/engine/gr/gf100.h`, line 43:

```c
42|#define GPC_BCAST(r)      (0x418000 + (r))
43|#define GPC_UNIT(t, r)    (0x500000 + (t) * 0x8000 + (r))
```

so `GPC_UNIT(i, 0x2608)` = **`0x502608 + i*0x8000`**.

What these offsets mean is documented by envytools in `rnndb/graph/gf100_pgraph/ctxctl.xml`.
Hub-level CTXCTL (`gf100_hub_ctxctl`), lines 253–258:

```xml
253|<group name="gf100_hub_ctxctl">
254|	<use-group name="gf100_ctxctl"/>
255|	<reg32 offset="0x604" name="UNITS">
256|		<bitfield low="0" high="4" name="GPC_COUNT"/>
257|		<bitfield low="16" high="20" name="ROP_COUNT"/>
258|	</reg32>
```

GPC-level CTXCTL (`gf100_gpc_ctxctl`), lines 315–320:

```xml
315|<group name="gf100_gpc_ctxctl">
316|	<use-group name="gf100_ctxctl"/>
317|	<reg32 offset="0x608" name="UNITS">
318|		<bitfield low="0" high="4" name="TPC_COUNT"/>
319|		<bitfield low="16" high="20" name="UNK_ZCULL_COUNT"/>
320|	</reg32>
```

and the block bases/stride, `rnndb/graph/gf100_pgraph/pgraph.xml`, lines 16 and 394–396:

```xml
16|<array name="PGRAPH" offset="0x400000" stride="0x200000" length="1" variants="GF100-">
...
394|	<array name="TPC" offset="0x4000" stride="0x800" length="8">
395|		<use-group name="gf100_tpc"/>
396|	</array>
```

with `rnndb/graph/gf100_pgraph/gpc.xml`, lines 379–381:

```xml
379|	<array name="CTXCTL" offset="0x2000" stride="0x1000" length="1">
380|		<use-group name="gf100_gpc_ctxctl"/>
381|	</array>
```

Arithmetic check:

* hub CTXCTL = `0x400000 + 0x9000 + 0x604` = **`0x409604`** → `GPC_COUNT` bits 4:0. Matches
  nouveau's `0x409604 & 0x1f`.
* GPC *i* CTXCTL = `0x400000 + 0x100000 + i*0x8000 + 0x2000 + 0x608` = **`0x502608 + i*0x8000`**
  → `TPC_COUNT` bits 4:0. Matches nouveau's `GPC_UNIT(i, 0x2608)`.

This is the single most important result: **the "how many SMs do I have" answer is read out of
the graph engine's CTXCTL `UNITS` registers, 5 bits each, and the low 5 bits are the count.**

### 2.5 Where the disable actually lives: the fuses

Two different generations of documentation, and they do **not** cover Pascal identically.

**(a) Fermi-era fuse, documented — G80:GF100 only.** envytools, `rnndb/bus/pfuse.xml`,
lines 11–30:

```xml
11|<group name="fuses">
12|	<reg32 offset="0x144" name="TPC_DISABLE_MASK"/>
13|	<reg32 offset="0x148" name="PART_DISABLE_MASK"/>
...
19|</group>
20|
21|<array name="PFUSE" offset="0x021000" stride="0x1000" length="1" variants="G80-">
22|	<array name="FUSES" offset="0x0" length="1" stride="0x1000" variants="G80:GF100">
23|		<use-group name="fuses"/>
24|	</array>
25|
26|	<!-- they moved the fuses down a bit on fermi+ to make place for some controls -->
27|	<array name="FUSES" offset="0x100" length="1" stride="0xe00" variants="GF100-">
28|		<use-group name="fuses"/>
29|	</array>
30|</array>
```

This single excerpt gives both the fuse bases and the offsets: PFUSE at `0x021000`, and on
Fermi-and-later the fuse array starts at `+0x100`, so fuse offset `X` is MMIO `0x021100 + X` —
which is exactly what `gm107_fuse_read` computes (§2.2).

The published HTML version of that page is stricter than the current XML and pins the variant
range — `https://envytools.readthedocs.io/en/latest/hw/bus/pfuse.html`:

```
Address Variants  Name                Description
0x144   G80:GF100 TPC_DISABLE_MASK    TPC disable mask
0x148   G80:GF100 PART_DISABLE_MASK   PART disable mask
```

With `gm107_fuse_read`'s `0x021100 + addr`, fuse `0x144` = MMIO **`0x021244`**. But the
documented variant range stops at GF100, so **it is not established that GP100 populates
this fuse**. Do not quote `0x021244` as "the GP100 TPC mask" without a measurement.

**(b) Pre-Ampere fuse, used but not vendor-published — applies to Maxwell→Turing, hence
Pascal.** nvdebug, `nvdebug.h`, lines 930–933:

```c
930|#define NV_FUSE_GPC_GM107 0x00021c1c
931|#define NV_FUSE_TPC_FOR_GPC_GM107(i) (0x00021c38+(i)*4)
932|#define NV_FUSE_GPC_GA100 0x00820c1c
933|#define NV_FUSE_TPC_FOR_GPC_GA100(i) (0x00820c38+(i)*4)
```

The selection logic is explicit that the `GM107` pair is what is used for everything from
Maxwell up to (not including) Ampere — `nvdebug_entry.c`, lines 247–272:

```c
247|	// Get maximum number of enabled GPCs for this chip
248|	uint32_t max_gpcs = nvdebug_readl(g, NV_PTOP_SCAL_NUM_GPCS);
249|	// Get a bitmask of which GPCs are disabled
250|	uint32_t gpcs_mask;
251|	if (g->chip_id < NV_CHIP_ID_AMPERE)
252|		gpcs_mask = nvdebug_readl(g, NV_FUSE_GPC_GM107);
253|	else
254|		gpcs_mask = nvdebug_readl(g, NV_FUSE_GPC_GA100);
...
265|		if (g->chip_id < NV_CHIP_ID_AMPERE)
266|			gpc_tpc_mask_entry = proc_create_data(
267|				file_name, 0444, dir, compat_ops(&nvdebug_read_reg32_file_ops),
268|				(void*)(uintptr_t)NV_FUSE_TPC_FOR_GPC_GM107(i));
```

So the concrete Pascal-era candidate addresses are:

* **`0x021c1c`** — GPC disable mask (bit *i* set = GPC *i* disabled)
* **`0x021c38 + i*4`** — TPC disable mask for GPC *i* (bit *j* set = TPC *j* in that GPC disabled)

This tool was exercised on a Tesla P100 (see §5), which is the strongest available support
that these offsets are valid on GP100 — but it is still a third-party claim, not a vendor doc.

### 2.6 What nouveau does with the numbers (and does not do)

nouveau reads the counts and then *programs* masks derived from them. It never writes a mask
that is larger than what the hardware reported, so none of these is an unlock path.

`nvkm/engine/gr/ctxgk104.c`, lines 915–919 (GPC/TPC totals into `0x405b00`):

```c
915|gk104_grctx_generate_gpc_tpc_nr(struct gf100_gr *gr)
916|{
917|	struct nvkm_device *device = gr->base.engine.subdev.device;
918|	nvkm_wr32(device, 0x405b00, (gr->tpc_total << 8) | gr->gpc_nr);
919|}
```

Programmed by GP100 (`nvkm/engine/gr/ctxgp100.c`, line 147: `.gpc_tpc_nr = gk104_grctx_generate_gpc_tpc_nr,`).

`nvkm/engine/gr/ctxgm200.c`, lines 68–74 — the "TPC mask" write, built **from** `gr->tpc_nr[]`
(the read-back values), to `0x4041c4`:

```c
68|gm200_grctx_generate_tpc_mask(struct gf100_gr *gr)
69|{
70|	u32 tmp, i;
71|	for (tmp = 0, i = 0; i < gr->gpc_nr; i++)
72|		tmp |= ((1 << gr->tpc_nr[i]) - 1) << (i * gr->func->tpc_nr);
73|	nvkm_wr32(gr->base.engine.subdev.device, 0x4041c4, tmp);
74|}
```

Used by GP100 (`ctxgp100.c`, line 148: `.tpc_mask = gm200_grctx_generate_tpc_mask,`).
Note the shift uses `gr->func->tpc_nr` (the static layout constant, see §2.7) as a **field
width**, not as a count — the number of set bits per field comes from `gr->tpc_nr[i]`.

`nvkm/engine/gr/gf100.c`, lines 2169–2184 — per-GPC TPC counts packed 4 bits each:

```c
2169| void
2170| gf100_gr_init_num_tpc_per_gpc(struct gf100_gr *gr, bool pd, bool ds)
...
2176| 	for (gpc = 0, i = 0; i < 4; i++) {
2177| 		for (data = 0, j = 0; j < 8 && gpc < gr->gpc_nr; j++, gpc++)
2178| 			data |= gr->tpc_nr[gpc] << (j * 4);
2179| 		if (pd)
2180| 			nvkm_wr32(device, 0x406028 + (i * 4), data);
2181| 		if (ds)
2182| 			nvkm_wr32(device, 0x405870 + (i * 4), data);
```

SM-ID / GPC mapping (`nvkm/engine/gr/gf100.c`, lines 1896–1911) — note it iterates **TPCs**,
one `sm[]` entry per TPC, not two:

```c
1896|gf100_gr_oneinit_sm_id(struct gf100_gr *gr)
1897|{
1898| 	int tpc, gpc;
1899|
1900| 	for (tpc = 0; tpc < gr->tpc_max; tpc++) {
1901| 		for (gpc = 0; gpc < gr->gpc_nr; gpc++) {
1902| 			if (tpc < gr->tpc_nr[gpc]) {
1903| 				gr->sm[gr->sm_nr].gpc = gpc;
1904| 				gr->sm[gr->sm_nr].tpc = tpc;
1905| 				gr->sm_nr++;
```

Consequence: **`gr->sm_nr` in nouveau equals the TPC count, not 2×TPC.** Do not read nouveau's
"sm" bookkeeping as the CUDA-visible SM count; on Pascal the CUDA SM count is `2 × tpc_total`.
(nouveau's own exported unit summary is `nvkm/engine/gr/gf100.c:1166-1168`: `gpc_nr`,
`tpc_total`, `rop_nr` — again TPCs, not SMs.)

Finally, `nvkm_fuse_read` has exactly six call sites in the whole tree (five files), none of them GR:

```
nvkm/subdev/pmu/gk104.c:61     nvkm_fuse_read(device->fuse, 0x31c) & 0x1
nvkm/subdev/therm/g84.c:34     nvkm_fuse_read(device->fuse, 0x1a8) == 1
nvkm/subdev/therm/g84.c:46     nvkm_fuse_read(device->fuse, 0x1a8) == 1
nvkm/subdev/volt/gf100.c:37    nvkm_fuse_read(fuse, 0x1cc)
nvkm/subdev/volt/gf117.c:37    nvkm_fuse_read(fuse, 0x3a8)
nvkm/subdev/volt/gk104.c:79    nvkm_fuse_read(fuse, 0x3a8)
```

**No TPC/GPC disable fuse is ever read by nouveau.** The driver's model of the GPU is
"whatever GR says is present, is present".

### 2.7 Trap: `gp100_gr`'s hardcoded `6 / 5` are layout constants, not die config

`nvkm/engine/gr/gp100.c`, lines 127–129:

```c
127|	.gpc_nr = 6,
128|	.tpc_nr = 5,
129|	.ppc_nr = 2,
```

Fields declared in `nvkm/engine/gr/gf100.h`, lines 194–196:

```c
194|	int gpc_nr;
195|	int tpc_nr;
196|	int ppc_nr;
```

It is tempting to read this as "nouveau says GP100 is 6 GPC × 5 TPC = 60 SMs". That is the
right number for the full die, but the *code* does not mean that. Counter-example:
`nvkm/engine/gr/gp104.c:51-52` sets the identical `6 / 5` for GP104, a 20-SM die. And in
`ctxgm200.c:72` the value is used as a bit-field *width*; in `ctxgp100.c:117` as an array
*stride*:

```c
117|		gpcs[gpc + (gr->func->gpc_nr * (tpc / 4))] |= sm << ((tpc % 4) * 8);
```

Therefore: these are **context-register layout constants**. Cite them as evidence of nouveau's
addressing scheme, never as evidence of GP100's die configuration.

### 2.8 What the `top` subdevice does (and does not do)

`nvkm/subdev/top/gk104.c`, lines 37–45 — the "top table" is 64 dwords at `0x022700`, decoding
*engine instances*:

```c
37| 	for (i = 0; i < 64; i++) {
...
45| 		data = nvkm_rd32(device, 0x022700 + (i * 0x04));
```

Entry types (`DATA` / `ENUM` / `ENGINE_TYPE`) yield `addr`, `fault`, `runlist`, `intr`,
`reset`, and the engine type index, translated at lines 77–97 into `NVKM_ENGINE_GR`,
`NVKM_ENGINE_CE`, `NVKM_ENGINE_NVDEC`, `NVKM_SUBDEV_GSP`, ... **There is no SM/TPC/GPC
information in the top table at all.** It answers "which engines exist and at what address",
not "how many SMs". `0x022700` is also absent from envytools' register database (grep for
`0x22700` across `rnndb/` returns nothing), so this table is documented by nouveau code alone.

---

## 3. Is the disable fuse-permanent or soft-configurable?

Three tiers exist in the evidence; keep them apart.

**Tier 1 — fuse (one-time programmable, permanent). CONFIRMED as the mechanism class.**
envytools states the design intent of the whole `PFUSE` block, `docs/hw/bus/pfuse.rst` /
`hw/bus/pfuse.html`:

> "PFUSE contains factory-set configuration values that cannot be overridden by software
> later on. The name comes from the fact that once the Configuration has been set, it is
> possible to avoid further writes by blowing the power supply or the data lines of the
> write circuitry."

and the read path in nouveau requires an explicit readout-enable bit (§2.2) — fuses are read
through a gated window, consistent with a programmed (not strap-strapped) array.

**Tier 2 — per-GPC "redundancy switch" register, exists and is *written* by the driver, but is
downstream of the fuses. CONFIRMED present on GP100's register map (envytools), UNKNOWN whether
it can override a fuse.**
`rnndb/graph/gf100_pgraph/ctxctl.xml`, lines 259–268:

```xml
259|	<reg32 offset="0x614" name="RED_SWITCH">
260|		<bitfield pos="0" name="PAUSE_MAIN"/>
261|		<bitfield pos="1" name="PAUSE_GPC"/>
262|		<bitfield pos="4" name="POWER_MAIN"/>
263|		<bitfield pos="5" name="POWER_GPC"/>
264|		<bitfield pos="6" name="POWER_ROP"/>
265|		<bitfield pos="8" name="ENABLE_MAIN"/>
266|		<bitfield pos="9" name="ENABLE_GPC"/>
267|		<bitfield pos="10" name="ENABLE_ROP"/>
268|	</reg32>
```

That is `0x409614`. nouveau writes it during FECS reset (`nvkm/engine/gr/gf100.c`,
lines 2466–2475):

```c
2471| 	nvkm_wr32(device, 0x409614, 0x00000070);
2472| 	nvkm_usec(device, 10, NVKM_DELAY);
2473| 	nvkm_mask(device, 0x409614, 0x00000700, 0x00000700);
```

`0x70` = POWER_MAIN|POWER_GPC|POWER_ROP (bits 4,5,6); `0x700` = ENABLE_MAIN|ENABLE_GPC|
ENABLE_ROP (bits 8,9,10). So the driver does power up and enable "GPC" as a class here. This
register is **not** a per-GPC bitmap: there is one hub-level instance, and the enable bits are
block-wide. It is not evidence that individual disabled GPCs/TPCs can be switched on.

**Tier 3 — a genuine soft override path. CONFIRMED on GA100 only, UNKNOWN on Pascal.**
Community research on GA100-based CMP 170HX cards documents a `RECONFIG` soft register path
that recovered 4 of 70 fused-off SMs (70 → 74) with no fuse change, while writing the GPC
disable register did nothing ("CTRL_OPT is remove only, not additive"). Sources and exact
wording in §5.3. Nothing analogous is documented for Pascal, and no Pascal-era register in
envytools' database carries such a role.

**Bottom line:** for GP100 the count is fuse-derived and one-way as far as any retrieved source
shows. A soft path *of the GA100 kind* is not impossible, but it is undocumented, unmeasured,
and would have to exist on top of the fuse readout, not instead of it.

---

## 4. A read-only experiment that would still prove something

The proprietary driver is loaded, so the deliverable is code-level. But three read-only
measurements are still meaningful, in increasing order of risk.

**(1) Zero risk — CUDA-visible count.** `deviceQuery` / `cudaGetDeviceProperties`
`multiProcessorCount` on the P100 must report **56**, and `major.minor` = 6.0. This proves the
OS-visible SM count and matches the whitepaper. It proves *nothing* about fuses.

**(2) Low risk — read the fuse/topology registers through BAR0.** A `gpcprobe`-style module
(§5.3) maps BAR0 with the NVIDIA driver still bound and only issues reads. Target list:

| Address | Meaning | Source |
|---|---|---|
| `0x022430` | DESIGN_GPC_COUNT | envytools `punits.xml:37`; nvdebug `NV_PTOP_SCAL_NUM_GPCS` |
| `0x022434` | DESIGN_TPC_PER_GPC_COUNT | envytools `punits.xml:38`; nvdebug `NV_PTOP_SCAL_NUM_TPC_PER_GPC` |
| `0x021c1c` | GPC disable mask (pre-Ampere path) | nvdebug `nvdebug.h:930` |
| `0x021c38 + i*4` | TPC disable mask, GPC *i* | nvdebug `nvdebug.h:931` |
| `0x021244` | PFUSE `TPC_DISABLE_MASK` (0x144) — docs say G80:GF100 | envytools `pfuse.xml:10` |
| `0x022400` | PUNITS.FUSE_CONTROL (bit 11 gates fuse readout) | envytools `punits.xml:12` |

Caveat that must be stated in any writeup: fuse reads may require setting
`PUNITS.FUSE_CONTROL.FUSE_READOUT_ENABLE` first, which is a *register write* (not a fuse burn,
but still a write to a live GPU owned by another driver). And a read of an address the driver
has power-gated typically returns `0xffffffff`, which is indistinguishable from "all bits set".

What it would prove: whether the die reports 6/5 as designed, which GPCs/TPCs the fuse says are
off, and whether that fuse mask is consistent with 56 SMs (4 GPCs × 5 TPC + 2 GPCs × 4 TPC =
28 TPC = 56 SM). That is a real, falsifiable prediction — the fuse mask should show the two
short GPCs.

What it could NOT prove: whether the disabled TPCs are functional silicon. GA100 has separate
"disable" and "defective" fuse words (see §5.3); no equivalent distinction is documented for
Pascal, so a Pascal fuse read says "disabled", not "healthy".

**(3) Medium risk — let nouveau answer instead of guessing.** Boot with `nouveau` (blacklist
`nvidia`, or `nomodeset` + `modprobe nouveau`) and enable nvkm debug output. The top-table
parser already traces every entry (`nvkm_trace(subdev, "%02x: %08x\n", i, data)` at
`subdev/top/gk104.c:46`), and `gf100_gr_oneinit` populates `gpc_nr` / `tpc_nr[]` from
`0x409604` / `0x502608+i*0x8000` (§2.4), which nouveau reports through `nvkm_info`/debug.
This is the *least* invasive way to see the same numbers the vendor driver uses, because
nouveau performs the enabling writes itself rather than fighting the proprietary driver for
a powered-down PGRAPH.

**(4) Already-available alternative.** nvdebug (§5.3) supports compute capability 5.0+ and
exposes `/proc/gpuN/num_gpcs`, `num_tpc_per_gpc`, `gpc_mask`, `gpcX_tpc_mask` — i.e. exactly
this data, from a published, citable tool. If a build is possible for this kernel, it is a
better experiment than a bespoke module.

---

## 5. Recovery reports (what exists, and what does not)

### 5.1 Pascal: no credible report found

Searches for Pascal-era SM recovery turned up nothing reproducible. What does exist:

* Tesla P100 BIOS modding threads (Level1Techs, Overclock.net) are about clocks, power limits
  and fan curves; the recurring conclusion in those threads is that the VBIOS on P100 is
  signature-locked and even a hardware programmer re-flash does not enable more units.
* No forum thread, GitHub repo, or paper was found claiming a P100/Quadro GP100 that reports
  more than 56 SMs. **CLAIMED-ABSENT** (absence of evidence after targeted search, not proof).

### 5.2 Pre-Pascal: the one real precedent (Fermi, not Pascal)

GeForce GTX 465 (GF100, 352 cores / 11 SM) could be turned into a GTX 470 (448 cores / 14 SM)
on specific board revisions with ASUS' "GTX465 Unlocker" and a BIOS flash, in 2010. This is a
**BIOS/board-strap-level** unlock on a die that had the units present — the mechanism is not
documented and the result was board-dependent (reports say only some PCB revisions worked).
Include it only as "unlocking has happened on NVIDIA, once, before the fuse era".
**CLAIMED** (forum/review evidence, no vendor statement, no register-level analysis).

### 5.3 Post-Pascal: the credible, register-level modern work (GA100)

This is the best-documented case of the mechanism *anywhere*, and it is where the vocabulary
in this document comes from. `cmp.wiki` (CMP 170HX research), page *Fuses and floorsweep maps*:

> "Every CMP 170HX carries a full GA100 die with parts of it switched off at the factory. The
> switches are fuses: one-time-programmable bits on the die that disable GPCs ..., FBPs and
> FBPAs ... and features such as PCIe Gen3, NVLink and ECC."

> "Both SKUs ship at their SM fuse floor: 5 active GPCs, 35 TPCs and 70 SMs ... raised to 74 by
> the override (Full SM unlock)."

> "CTRL_OPT is remove-only ... writing the matching control register changes nothing and the SM
> count stays 70."

> "The extra TPCs beyond 74 are controlled by OPT_TPC_DISABLE, which is burned to 1 on the 8 GB
> card, and there is no free RIR to override it."

> "OTP fuses burn once and never reset, while 'fuseless' fuses can be reset. ... An OTP fuse can
> be masked with an RIR record (Redundant Information Row) that overrides its original value."

Read-only tooling from the same community (and the academic tool it parallels):

* `github.com/matstatman/gpcprobe` — kernel module that "maps the first 16 MiB of each NVIDIA
  card's BAR0 while the NVIDIA driver stays bound ... it never writes". Prints GPC / FBP / FBPA
  disable **and defective** masks.
* `github.com/gohar94/nvdebug` (Bakita & Anderson, UNC) — `/proc/gpuN/num_gpcs`, `gpc_mask`,
  `num_tpc_per_gpc`, `gpcX_tpc_mask`; documented as "Maxwell+" for the TPC mask files and used
  on a Tesla P100 in RTAS'23 (Table II lists "Tesla P100 6.1 Pascal").

RTAS'23 (*Hardware Compute Partitioning on NVIDIA GPUs*, `cs.unc.edu/~jbakita/rtas23.pdf`) is
the paper to cite for the *concept* with academic weight:

> "Floorsweeping enables use of these imperfect dies by fusing off ('sweeping' away) the
> defective parts, allowing the remaining parts to function normally."

> "For the GP106 die shown in Fig. 5, if no TPCs are defective it is sold as a GTX 1060 6 GB, if
> at most one TPC is defective it is sold as a GTX 1060 3 GB, if at most two TPCs are defective
> it is sold as a Quadro P2000, and so on."

Its Fig. 4 is literally "Striped Mask on Tesla P100" — direct evidence that the runtime mask unit
on P100 is a TPC, and that the ≤32-bit "SM mask" is really a TPC mask on this generation. (The
per-die variation of *which* TPCs were swept is measured in that paper on GP106 dies, not on two
P100s — see `architecture.md` §4.)

### 5.4 Engineering samples

The only hit was a 2023 HardForum for-sale thread titled *"Nvidia Quadro GP100 [Rare
Engineering Sample] [Fully Working]"*. The page returns **HTTP 403** to a non-browser fetch and
the browser automation host was unreachable, so **no SM count for any GP100 ES was retrieved**.
**UNKNOWN** — do not assert either "ES had 60 SMs" or "ES had 56".

---

## 6. CONFIRMED / CLAIMED / UNKNOWN

**CONFIRMED (source code or vendor/register documentation retrieved and quoted)**

1. `0x022430` = design GPC count, `0x022434` = design TPCs per GPC (envytools + nvdebug agree).
2. `0x409604` bits 4:0 = live GPC count (PGRAPH hub CTXCTL `UNITS.GPC_COUNT`); nouveau reads it.
3. `0x502608 + gpc*0x8000` bits 4:0 = live TPC count for that GPC (GPC CTXCTL `UNITS.TPC_COUNT`).
4. `0x022400` bit 11 = `PUNITS.FUSE_CONTROL.FUSE_READOUT_ENABLE`; nouveau sets it to read fuses.
5. Fuse reads are `0x021100 + fuse_offset` on GP100 (`gm107_fuse_read`).
6. `0x409614` = `RED_SWITCH` with block-wide POWER/ENABLE bits for MAIN/GPC/ROP; nouveau writes
   `0x70` then `0x700`.
7. nv130 = "GP100", uses `gm107_fuse_new` and `gk104_top_new`.
8. The top table at `0x022700` (64 dwords) enumerates *engines*, never SM/TPC counts.
9. nouveau never reads any GPC/TPC disable fuse (6 call sites in 5 files, all PMU/therm/volt).
10. nouveau's `gr->sm_nr` == TPC count (one entry per TPC); CUDA SM count = 2 × TPC on Pascal.
11. GP100 full die = 6 GPC / 30 TPC / 60 SM / 8×512-bit; P100 = 56 SM (whitepaper prose).
12. Quadro GP100 = 3584 CUDA cores (NVIDIA/PNY datasheet); P100 PCIe = 3584 cores (datasheet).

**CLAIMED (credible third party, not vendor-confirmed for Pascal)**

13. `0x021c1c` = GPC disable mask, `0x021c38 + i*4` = per-GPC TPC disable mask on Pascal
    (nvdebug's pre-Ampere path; tool exercised on P100; NVIDIA's published headers do not
    include these definitions).
14. The 4 missing SMs on P100 are yield/floorsweep harvest rather than a deliberate product
    definition — strongly implied by whitepaper wording and by RTAS'23's die-varying patterns,
    but NVIDIA never says "yield" for GP100.
15. GTX 465 → GTX 470 SM unlock (2010, Fermi) — forum/review evidence only.
16. GA100 CMP: 70 → 74 SM via a soft `RECONFIG` path; beyond that requires an RIR fuse override;
    `OPT_TPC_DISABLE` / `OPT_GPC_DISABLE` fuse names come from a non-public header.
17. "Laser-cut links" as the disable method: folk explanation, no primary source, no evidence
    of laser-cut *metal* rather than laser/electrically *programmed fuses*.

**UNKNOWN (no retrieved source settles it)**

18. Whether GP100 implements the Fermi-era `PFUSE 0x144 TPC_DISABLE_MASK` (docs pin it G80:GF100).
19. Whether GP100 implements the `PUNITS 0x100–0x1dc HW_*/SW_* DISABLE_MASK` registers
    (envytools pins those to GF100:GM107, so Pascal is outside the documented range).
20. Whether any GP100 product shipped with 60 SMs — none found; every datasheet says 56.
21. GP100 engineering-sample SM counts.
22. Whether a GA100-style soft override (RECONFIG) exists on Pascal.
23. Which specific GPCs/TPCs are disabled on *this* card (requires the read-only measurement).

---

## 7. Sources

| URL | What it proves |
|---|---|
| `https://gitlab.freedesktop.org/drm/nouveau/-/raw/master/drivers/gpu/drm/nouveau/nvkm/engine/device/base.c` | chipset from PMC boot0 `0x000000` (3176, 3198-3200); `0x130 -> GP100` (3226); `nv130` = "GP100" with `fuse = gm107_fuse_new`, `top = gk104_top_new` (2075-2106) |
| `.../nvkm/engine/gr/gf100.c` | reads `0x409604` and `GPC_UNIT(i,0x2608)` (2009-2014); `0x409614` RED_SWITCH writes (2466-2475); sm_id per TPC (1896-1911); units export (1166-1168) |
| `.../nvkm/engine/gr/gf100.h` | `GPC_UNIT(t,r) = 0x500000 + t*0x8000 + r` (line 43); `gpc_nr`/`tpc_nr` fields (194-196) |
| `.../nvkm/engine/gr/gp100.c` | `gp100_gr` table, `.gpc_nr = 6`, `.tpc_nr = 5` (127-129); `.tpc_mask` (148) |
| `.../nvkm/engine/gr/ctxgm200.c` | `gm200_grctx_generate_tpc_mask` writes `0x4041c4` (68-74) |
| `.../nvkm/engine/gr/ctxgk104.c` | `0x405b00 = (tpc_total<<8)|gpc_nr` (915-919) |
| `.../nvkm/subdev/fuse/gm107.c` | GP100 fuse read = `0x021100 + addr` (28-33) |
| `.../nvkm/subdev/fuse/gf100.c` | fuse readout enable: `0x022400` bit 11 + `0x021000` bit 0 (35-41) |
| `.../nvkm/subdev/top/gk104.c` | top table at `0x022700`, 64 entries, engines only (37-45) |
| `https://envytools.readthedocs.io/en/latest/hw/bus/pfuse.html` | `0x144 TPC_DISABLE_MASK` / `0x148 PART_DISABLE_MASK`, variants **G80:GF100**; "cannot be overridden by software later on" |
| `https://envytools.readthedocs.io/en/latest/hw/bus/punits.html` | PUNITS at `0x22400`, body is a stub ("Todo: write me") — so rnndb XML is the real doc |
| `https://envytools.readthedocs.io/en/latest/hw/bus/pbus.html` | `001540:001550 HWUNITS ... NV40:GF100`; PBUS DEBUG_1 bit 11 = FUSE_READOUT_ENABLE [G80:GF100] |
| `https://github.com/envytools/envytools/blob/master/rnndb/bus/punits.xml` | `DESIGN_GPC_COUNT` 0x030, `DESIGN_TPC_PER_GPC_COUNT` 0x034 (no upper variant); `HW_/SW_GPC/TPC_DISABLE_MASK` GF100:GM107 (100-1dc) |
| `https://github.com/envytools/envytools/blob/master/rnndb/bus/pfuse.xml` | PFUSE at `0x021000`, FUSES at `+0x100` for GF100-, `TPC_DISABLE_MASK` 0x144 |
| `https://github.com/envytools/envytools/blob/master/rnndb/graph/gf100_pgraph/ctxctl.xml` | hub `0x604 UNITS.GPC_COUNT` (255-258); GPC `0x608 UNITS.TPC_COUNT` (317-320); `0x614 RED_SWITCH` (259-268) |
| `https://github.com/envytools/envytools/blob/master/rnndb/graph/gf100_pgraph/gpc.xml` | GPC block at PGRAPH+0x100000, stride 0x8000; GPC CTXCTL at +0x2000 |
| `https://github.com/envytools/envytools/blob/master/rnndb/bus/pbus.xml` | `0x540 HWUNITS_0` TPC_MASK/PART_MASK/MP_MASK, variants G80:GF100 (169-187) |
| `https://github.com/gohar94/nvdebug` (`nvdebug.h`, `nvdebug_entry.c`) | `NV_PTOP_SCAL_NUM_GPCS 0x22430`, `NV_FUSE_GPC_GM107 0x21c1c`, `NV_FUSE_TPC_FOR_GPC_GM107(i) 0x21c38+i*4`; pre-Ampere selection |
| `https://www.cs.unc.edu/~jbakita/rtas23.pdf` | floorsweep definition; P100 TPC-mask experiment (Fig. 4-5); GTX 1060 SP-tier binning |
| `https://cmp.wiki/wiki/Fuses_and_floorsweep_maps` | GA100 fuse model, `OPT_GPC/TPC_DISABLE`, RIR, "CTRL_OPT is remove-only" |
| `https://cmp.wiki/wiki/Full_SM_unlock` | 70 → 74 SM soft path; 8 GB cards capped at 74 |
| `https://github.com/matstatman/gpcprobe` | read-only BAR0 fuse probe while the NVIDIA driver is bound |
| `https://images.nvidia.com/content/pdf/tesla/whitepaper/pascal-architecture-whitepaper.pdf` | "six GPCs, 60 Pascal SMs, 30 TPCs (each including two SMs)"; "The Tesla P100 accelerator uses 56 SM units"; 15.3 B transistors, 16 nm |
| `https://www.nvidia.com/content/dam/en-zz/Solutions/Data-Center/tesla-p100/pdf/nvidia-tesla-p100-PCIe-datasheet.pdf` | Tesla P100 PCIe = 3584 CUDA cores, 12 GB / 16 GB HBM2 |
| `https://www.pny.com/.../pny-nvidia-quadro-gp100-datasheet-mixed-mode-computation.pdf` | Quadro GP100 = 3584 FP32 / 1792 FP64 CUDA cores |
| `https://raw.githubusercontent.com/NVIDIA/open-gpu-kernel-modules/main/src/common/inc/swref/published/ampere/ga100/dev_fuse.h` | NVIDIA's *published* fuse header contains no GPC/TPC disable — those names are outside the published subset; Pascal has none published at all |
