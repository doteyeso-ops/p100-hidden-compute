# FINAL REPORT — PROJECT GP100

**Subject:** Tesla P100 PCIe 16GB (GP100, Pascal, CC 6.0), `10de:15f8` rev `a1`,
VBIOS 86.00.4D.00.01, board 900-2H400-0100-030, serial 0320318124462.
**Host:** Dell Precision T3600 (Xeon E5-1650, 32 GiB), Ubuntu 24.04.4, kernel 7.0.0-38,
driver 580.178.04, CUDA 12.0 toolchain.
**Executed:** 2026-11-11, on the live card. All performance numbers below are measured;
anything from a document is labelled *spec*, *CLAIMED* or *UNKNOWN*.

**Bottom line.** The GP100 die contains 60 SMs; this product exposes 56; the four extra SMs are
not schedulable and contribute nothing — measured three independent ways. There is no artificial
compute-rate restriction on this SKU, no hidden memory, no hidden matrix hardware, and no
firmware field that can change the SM count. The only exposed configuration knob moves the BAR
aperture. The real, large opportunity on this card is inference kernel memory efficiency
(~28 % of the bandwidth ceiling), quantified below.

---

## Method

Everything ran read-only against the production stack, bounded (≤ 8 s per test, ≤ 2 GiB
allocations), with telemetry sampling (0.5 s) and no Xid errors. Tools written for this project:
a CUDA microbenchmark suite with an in-kernel SM-clock calibration, a forced-one-block-per-SM
wave-quantisation probe, an inference-shaped GEMV/GEMM probe, an NVML capability dump, a
read-only inventory collector, and a VBIOS structural/differential analyser. Ten experiments are
logged in `experiments/executed_tests.md`; eleven hypotheses and their disposition in
`experiments/hypotheses.md`.

Two measurement mistakes were caught and corrected mid-flight, and are documented because they
are exactly how false "hidden compute" claims get made:

1. The first SM-count derivation divided per-block `clock64()` deltas by whole-kernel time with
   8 blocks per SM — it produced "265 effective SMs". Fixed by calibrating the clock with a
   single-warp cycle-counted spin (1328.8 MHz) and by abandoning that derivation in favour of
   the staircase probe.
2. The FP16 test's constants (`1.0001`, `1e-4`) round to `1.0`/`0` in binary16, so the compiler
   strength-reduced `__hfma2` into `HADD2` — the "FMA" benchmark was measuring the packed-add
   pipe. Found by reading the SASS. Re-run with fp16-exact `1.5`/`0.25`: 40 × `HFMA2` per body,
   same 17.4 TFLOP/s.

---

## Question 1 — Does the P100 contain disabled computational units beyond those exposed?

**Yes, four SMs (256 FP32 lanes, 128 FP64 lanes) exist on the die and are not exposed.** Every
shipping GP100 product reports 56 of the die's 60 SMs; this card is no exception. There is no
published GP100 SKU with 60 SMs, and no engineering-sample SM count could be verified.

## Question 2 — What disables them?

**Fuses, at manufacturing time — not the VBIOS, not the driver. And now read from the silicon,
not just from source code.** After ComfyUI was stopped, BAR0 was mapped read-only
(`scripts/mmio_peek.c`, `hardware/fuse_read.md`) and the three register blocks agree exactly:

```
design : 6 GPC x 5 TPC                  = 30 TPC = 60 SMs   (0x022430 / 0x022434)
fuses  : GPC0 mask 0x1, GPC5 mask 0x8    =  2 TPC =  4 SMs   (0x021c38 / 0x021c4c)
live   : 4+5+5+5+5+4                    = 28 TPC = 56 SMs   (0x409604 + per-GPC 0x…2608)
```

**60 − 4 = 56**, with no whole GPC disabled (GPC mask reads 0). The two missing TPCs are in the
two outermost GPCs at *different* TPC indices — the shape of yield harvesting, not of a
symmetrical product ladder (inference; the "defective" part is UNKNOWN). Supporting source
citations in `research/disabled_sms.md` (nouveau `b320789`, envytools `f102b82`):

- The live count a driver sees comes from PGRAPH at GR init:
  `gr->gpc_nr = nvkm_rd32(device, 0x409604) & 0x1f` and one
  `0x502608 + gpc*0x8000` read per GPC (`nvkm/engine/gr/gf100.c:2010-2012`;
  `GPC_UNIT(t,r) = 0x500000 + t*0x8000 + r`, `gf100.h:43`). Spot-verified in the fetched tree.
- The *design* maximum is a separate documented pair: `0x022430` (GPCs), `0x022434`
  (TPCs/GPC) — independently listed by envytools (`rnndb/bus/punits.xml:37-38`) and nvdebug
  (`nvdebug.h:906-907`).
- Unit-enable fuses live in the PFUSE window at `0x021000` (+`0x100` array), gated by
  `0x022400` bit 11. For pre-Ampere dies the research tooling reads a GPC disable mask at
  `0x021c1c` and per-GPC TPC masks at `0x021c38 + gpc*4` (**CLAIMED, not NVIDIA-documented for
  Pascal**).
- nouveau **never reads a TPC-disable fuse** — all six `nvkm_fuse_read` call sites are
  PMU/thermal/voltage. It trusts the live count. So there is no "unlock knob" in open source to
  copy, and the ROM contains no such field (`research/firmware.md`: one BIT table at ROM 0x111,
  `NPDS` at 0xE824, no SM/TPC field anywhere).
- A soft, per-unit override **does exist on GA100** (the community CMP-170HX work drives
  fuse-override shadow registers from PL0 after a firmware exploit). **No Pascal analogue is
  documented anywhere we retrieved.**

**Why 4 and not some other number:** the die is 6 GPCs × 10 SMs; 56 is what remains when 2 TPCs
(4 SMs) are harvested. Whether that harvesting is yield-driven is *CLAIMED by convention,
not stated by NVIDIA* — the whitepaper says "60 SMs" and never mentions yield.

## Question 3 — Are the disabled SMs functional and recoverable?

**No evidence of either, and direct evidence against them being functional.** Two independent
measurements:

- **Scheduler staircase.** One block per SM forced (40 KiB smem, occupancy verified = 1 block/SM),
  30 M cycles of work per block: wall time is 22.58 ms for K = 49…56 and **exactly 45.16 ms from
  K = 57**. The hardware places blocks on 56 SMs. A 60-SM card steps at 61.
- **FP64 ceiling.** 4 758.2 GFLOP/s versus `56 × 64 × 1328.8 MHz = 4 764.1` → **99.9 %**
  (effective 55.95 SMs). Four extra SMs would have forced ~107 % — an impossible number that
  would have been the discovery. It did not appear in four separate runs.

**What the fuse read added:** the four SMs are two specific TPCs, in GPC0 and GPC5, masked
individually (`0x1` and `0x8`). That is the last thing that could be learned read-only — the
identity of the disabled units and their granularity. Whether they are *defective* is UNKNOWN and
cannot be settled without un-fusing them, which is exactly the write we refuse to make.

Recoverability: unrecoverable by any documented, safe means. Recovering units requires writing
fuse-override/disable-mask registers. No GP100 mechanism is documented, `nvapeek`-style reads
need the driver unloaded, and a wrong write has no recovery path on a headless card. **Not
attempted; documented as a non-recommendation.**

## Question 4 — Does NVIDIA impose artificial compute-throughput restrictions on the P100?

**No.** Measured ratios match the datasheet: **FP64/FP32 = 0.547** (spec 0.5) and
**FP16/FP32 = 1.998** (spec 2.0), at 1328.8 MHz (max boost), 157 W of a 250 W limit, with
`throttle_reasons = None`, `Compute Mode = Default`, no MIG, no vGPU. This is the opposite of the
consumer-Pascal situation, where FP64 is 1:32 and FP16 1:64 — segmentation that exists in
GP102/104/106 and is simply absent here.

## Question 5 — Undocumented instructions, execution modes, or features that improve performance?

**None found — and the one mechanism that could have produced a real win was tested directly.**
The CMP-170HX unlock works by routing work around a *rate-limited FMA pipe*, so the cheap
version of that experiment is to compare pipes on this card. Measured (`pipe_concurrency.cu`):
FADD 4.477 G instr/s, FMUL 4.478, FFMA 4.350 (97 % of them) producing **1.94× their FLOPs**.
No pipe is throttled relative to another. `__dp4a` does not compile for `sm_60` (it is `sm_61`),
WMMA requires `sm_70`, and `cuobjdump -sass` of every kernel written for this project shows only
documented `DFMA`/`FFMA`/`HFMA2`/`IMAD`-class instructions with no rate-steering opcodes. Absence of
evidence, not proof of absence: a systematic opcode sweep with hand-crafted `nvdisasm` encodings
remains unexecuted (proposed #5 is the cheap version of this).

## Question 6 — Could firmware or driver modification expose more hardware?

| Route | Would it work? | Why |
|---|---|---|
| Crossflash another P100 VBIOS | **No** | no SM/TPC field exists in the image; only the ~20 KB board-config block (aperture/display strap) is configuration, proven by the 18 813-byte diff confined to `0x3A000–0x3FFF0` |
| Patch the VBIOS config block | Moves BAR1 only | same evidence; the block's tokens change `BBX…`→`ECC…` on a gpumode switch, and the effect measured is 16 GiB → 256 MiB aperture |
| Patch the driver to report more SMs | Cosmetic | the scheduler would still run 56 (E1); CUDA would launch grids that simply queue in two waves |
| Write fuse-disable masks | **Unknown, unsafe, unsupported** | no documented GP100 override; the GA100 primitive that makes this work elsewhere (firmware-exploit → PL0 → always-on shadow registers) has no documented Pascal equivalent, and Pascal has no GSP-RM |
| Device-ID spoofing (`vgpu_unlock` class) | N/A for compute | that technique is proven on Pascal but only fakes PCI identity to a host driver; it cannot raise a fused cap |

## Question 7 — Can the P100 deliver additional real-world AI performance?

**Only ≈10–15 %. This report previously claimed ~3.5× and that claim is retracted — it compared
the shipped stack against the DRAM ceiling, which no real Q4 kernel can reach.** I wrote the
kernel to check it (`scripts/q4_gemv.cu`, log `benchmarks/results/q4_gemv.log`):

| kernel | weight stream | note |
|---|---|---|
| naive Q4 GEMV | 66 GB/s | first attempt |
| **tuned Q4 GEMV** | **212 GB/s** | uint4 loads + x in smem + warp-per-row = **3.21× naive**, bit-exact |
| tuned with dequant removed | **337 GB/s** | the actual memory wall for this pattern |
| pure streaming read | 605 GB/s | DRAM ceiling, unreachable at 4.5 bits/weight |

The wall is **dequant ALU, not bandwidth** (45 µs with dequant vs 28 µs without = 38 % ALU).
`sm_60` has no DP4A, so nibbles cost a shift + an int→float + an FMA each; ~210–250 GB/s is the
practical Q4 ceiling here. The shipped stack does 40.8 tok/s × ≈4.7 GB/token = **≈192 GB/s =
91 % of my best kernel**. So llama.cpp is already at the practical limit for this arithmetic on
Pascal, and the honest prize is a low-teens percentage — not 2×, and certainly not the 7.1 % that
four phantom SMs represented.

## Question 8 — Five most promising remaining experiments

| # | Experiment | Evidence strength | Potential gain | Difficulty | Cost | Risk | Reproducibility |
|---|---|---|---|---|---|---|---|
| 1 | Read GP100 fuse/topology registers under nouveau in a maintenance window (`0x022430/34`, `0x409604`, `0x502608+i*0x8000`, `0x021c1c`, `0x021c38+i*4`) | Strong (source-cited) | None directly; converts CLAIMED fusion into measured mask granularity | Medium (driver swap) | ~1 h + downtime | Medium | High |
| 2 | Proper compute-bound 2-stream overlap test | Weak (current test was bandwidth-bound) | Scheduler knowledge; small inference gain | Low | 15 min | None | High |
| 3 | Optimised Q4 GEMV (warp-per-row, 128-bit loads, `half2` dots) | Strong (measured 12 % of ceiling) | **1.5–2× decode** | Medium | 2–4 h | None | High |
| 4 | ECC-on bandwidth/latency delta | Medium | None; operating-point choice | Low | 2 reboots | Low-Med | High |
| 5 | Full-framebuffer allocation + integrity sweep (GPU idle) | Medium | Proves memory integrity / absence of fused-off partition | Low | 20 min | Low | High |

---

## Final performance assessment

**A. Additional hardware resources** — none recoverable.

| Finding | Mechanism | Evidence | Tested | Gain | Confidence | Risk |
|---|---|---|---|---|---|---|
| 4 die SMs not exposed | manufacturing fuse / harvest | whitepaper 60 vs 56; nouveau `0x409604` live read | yes (E1, E2) | 0 (not schedulable) | CONFIRMED | n/a |
| Which units: 2 TPC, GPC0 + GPC5 | per-TPC fuse masks `0x1` / `0x8`; GPC mask 0 | BAR0 peek E13 | yes (read-only) | n/a | CONFIRMED (masks) / UNKNOWN (defective?) | read-only, none |
| Scheduler runs 56 SMs | hardware scheduler | staircase step at K=57 | yes | 0 | CONFIRMED | n/a |
| No hidden VRAM | physical 4×4 GiB HBM2 | 16 384 MiB + 115 MiB reserved, all 3 APIs | partly (ComfyUI holds VRAM) | 0 | SUPPORTED | n/a |
| No tensor/DP4A hardware | ISA surface | `wmma`/`__dp4a` fail for `sm_60` | yes | 0 | CONFIRMED | n/a |

**B. Artificial software/firmware restrictions** — none found on this SKU.

| Finding | Mechanism | Evidence | Tested | Gain | Confidence | Risk |
|---|---|---|---|---|---|---|
| FP64/FP16 at full rate | none (in-silicon ratio) | 0.547 / 1.998 measured | yes | 0 | CONFIRMED | n/a |
| No clock/power cap | stock VBIOS tables | 1328.8 MHz, 250 W, no throttle bits | yes | 0 | CONFIRMED | n/a |
| BAR1 256 MiB (graphics mode) | VBIOS config block, vendor-supported | `lspci` Region 1 = 256 MiB; ROM diff | yes | restricts host-mapped aperture | CONFIRMED | changing it breaks POST on this host |

**C. Undocumented hardware behaviour** — none demonstrated.

| Finding | Mechanism | Evidence | Tested | Gain | Confidence | Risk |
|---|---|---|---|---|---|---|
| IMAD rate 6.15 G/s (>64/SM/cycle model) | issue width, not hidden units | E-bench, model-independent | yes | 0 | INCONCLUSIVE (left out of the SM argument by design) | n/a |
| FMA pipe rate-limited (170HX mechanism) | none — pipes issue at equal rate | E11: FADD 4.477 / FMUL 4.478 / FFMA 4.350 G instr/s | yes | 0 | DISPROVEN | n/a |
| `concurrentKernels = 1` means serialised kernels | attribute is meaningless on Pascal | E12: two 28-block streams = 3.87 ms vs 7.72 ms serial (**1.99×**) | yes | n/a (enables scheduling tricks) | DISPROVEN | none |
| Undocumented opcodes | — | no exotic SASS in our kernels | partly | unknown | UNTESTED | n/a |

**D. Ordinary performance optimisation** — the real prize.

| Finding | Mechanism | Evidence | Tested | Gain | Confidence | Risk |
|---|---|---|---|---|---|---|
| Q4 GEMV is dequant-ALU-bound, not bandwidth-bound | 8 nibbles = shift + I2F + FMA, no DP4A on sm_60 | 212 GB/s with dequant vs 337 GB/s without | yes (E14) | ceiling ≈210–250 GB/s | CONFIRMED | none |
| Shipped decode stack already at practical limit | llama.cpp ≈192 GB/s vs my 212 GB/s | 40.8 tok/s × ~4.7 GB/token | yes | **10–15 %**, not 2× (earlier 3.5× claim retracted) | CONFIRMED | none |
| Naive Q4 GEMV at 12 % of DRAM peak | dequant arithmetic, no DP4A | 72.8 GB/s, block-size sweep flat | yes | up to ~4× on that kernel | CONFIRMED | none |
| FP32 91 % of ceiling | ILP/dependency effects | E3 | yes | 3–5 % | CONFIRMED | none |
| PCIe ×8 | platform wiring | NVML/`lspci` + 6.0/6.5 GB/s | yes | 0 on-card | CONFIRMED | n/a |

**E. Unverified hypotheses** — explicitly not claimed.

| Hypothesis | Status | What would settle it |
|---|---|---|
| The 4 SMs are defective vs merely binned | UNKNOWN | NVIDIA data; not obtainable |
| A GP100 engineering sample shipped with 60 SMs | UNKNOWN (one lead 403'd) | access to an ES card |
| Fuse-mask granularity on GP100 (TPC vs SM) | CLAIMED (research tooling offsets) | proposed #1 |
| Pascal "FMA-avoidance" would find a limiter | DISPROVEN for this SKU by ratios, formally untested | proposed #5 |
| Compute-bound kernel concurrency exists | UNTESTED | proposed #2 |

---

## What a genuine unlock would require (and why GP100 does not have it)

The 2026 CMP work is the reference case, and its shape matters more than its numbers:

- **CMP 170HX / CMP 100-210** restrictions were **not** physical gates. They were *rate-select
  and geometry shadow registers* that the GPU's own firmware reads from fuses at boot. The
  published entry point is a firmware bug (an unbounded DMA into a canary-protected HS buffer)
  that lands `LEVEL2` code execution, which then writes plain PL0 BAR0 overrides that persist
  across FLR. On GA100 those overrides cover math rate, framebuffer geometry and PCIe generation;
  what resisted was PCIe Gen3, HBM MRS/ECC and lane width (physical).
- **CMP 100-210 (GV100)** is even more directly a VBIOS/DevInit story: `0x409664 ← 0x999` sets
  the FP64/tensor 1/16 rate, `0x088610 ← 0` sets Gen1 — writes, not fuses. FP64 went 0.44 → 6.88
  TFLOPS and tensor 7.1 → 102.1 while FP32 was unchanged.
- **NV40 (GeForce 6800LE)** is the historic mask-unlock case: the mask was *strapping resistors
  copied into a writable register at POST*, so RivaTuner could flip it (57 % success), and
  NVIDIA's countermeasure was to detect the device-ID change and slow the driver.

**GP100 sits outside all three.** Its FP64/FP16 rates are already the full architectural rates,
so there is no rate shadow to clear; its compute-unit count is fuse/per-part and never
soft-configurable in any retrieved source; and its glue firmware predates GSP-RM, so the
documented firmware-exploit entry point has no Pascal analogue. In short: on this card there is
nothing to unlock that is not already unlocked.

## Limits of this report

1. ~~No live register access~~ — **resolved**: with ComfyUI stopped, BAR0 was mapped read-only
   and the topology/fuse blocks were read (E13). Addresses came from fetched source and were then
   confirmed against silicon; the values are in `hardware/fuse_read.md`. Still not done: any
   write to those masks, which is the one action that could attempt a re-enable.
2. The full-VRAM integrity sweep was not run (ComfyUI holds 7 162 MiB) — proposed, not fudged.
   The two weaknesses this report originally flagged (bandwidth-bound concurrency test, no
   formal pipe-limiter test) were closed in-session as E11/E12; the earlier "no overlap"
   statement is retracted there and corrected in `research/driver_analysis.md`.
3. The 40.8 tok/s inference figure is prior-session evidence on the same card, restated as such;
   it was not re-measured because Ollama's model blobs on that host are broken pointers
   (`C:\Users\admin\...`) and the GPU is occupied.
4. NVIDIA's Pascal kernel module is a binary blob; the driver-side mechanism is inferred from
   nouveau's equivalent reads, not from vendor source.
5. Claims in the delegated research files that could not be opened (TechPowerUp pages behind bot
   walls, one forum thread returning 403) are labelled NOT FOUND rather than guessed.
