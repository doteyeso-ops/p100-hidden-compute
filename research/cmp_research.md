# NVIDIA CMP Mining Cards — Primary-Source Unlock Survey

**Project:** `project-gp100` — evidence base for what "unlock" means on NVIDIA silicon, assembled to test transferability to Pascal GP100.
**Compiled:** 2026-11-11
**Author of this document:** research subagent (desk research, no hardware in hand)

---

## 0. Method, and how to read the evidence grades

Everything below was checked against an artefact I actually opened: a repo README, a paper PDF, a patch series, a spec page, or `pci.ids`. New-site summaries (wccftech, TechTimes, "cmp.wiki", vendor blogs) are recorded only as *coverage*, never as proof.

Two things constrain the evidence and are stated up front:

1. **`web_extract` was unavailable** in this environment (search-only backend). All page text came from `curl`/browser fetches of raw files (`raw.githubusercontent.com`, `zenodo.org`, `arxiv.org`, `pci-ids.ucw.cz`). **TechPowerUp's GPU-database pages are bot-walled** (they serve a decoy "Radeon RX 7800 XT" page to non-browser clients, HTTP 200 with wrong content). Only the one TPU page whose full text arrived via search-index (`ASUS CMP 40HX`, `.b8754`) is used as a spec source; other TPU spec rows are marked **NOT FOUND**.
2. **Nearly the entire CMP unlock ecosystem is 2026-dated** and descends from one June-2026 preprint. That is not automatically disqualifying — the preprint is a real Zenodo deposit with a coherent, checkable mechanism — but it means "independent reproduction" is thin almost everywhere, and several secondary sites (`docs.tokios.com`, `bytwork.com`, `kentino.com`, `cmp.wiki`) are SEO/AI-generated pages recycling the same claims with inflated numbers. **No number in this file comes from those sites.**

**Evidence grades used in each record:**

| Grade | Meaning |
|---|---|
| **A** | Primary artefact with method + raw output + a reproduction path (repo with logs, paper with tables and code) |
| **B** | Primary claim by the person who did the work, no independent third-party reproduction |
| **C** | Secondary coverage (press/aggregator) — corroboration only |
| **NOT FOUND** | Could not open a source for this field; stated as unknown, not guessed |

---

## 1. Shipping configuration (what the cards actually are)

| Card | Die | PCI ID (`pci.ids`) | Cores / SMs | Memory | Bus / BW | FP64 rate (shipped) | PCIe (shipped) | TDP |
|---|---|---|---|---|---|---|---|---|
| **CMP 170HX** | GA100 (Ampere, 7 nm) | `10de:20c2`, `10de:2082` | not verified here (see §2.1 note) | 8 GB **and** 10 GB HBM2e variants | 4096-bit | 1/32 of FP32 (measured: 197 GFLOPS vs 393 GFLOPS FP32) | Gen1 ×4 | 250 W |
| **CMP 100-210** | GV100 (Volta, 12 nm) | `10de:1df4`, `10de:1d84` | **80 SM** (die census, duggasco) | 16 GB HBM2 | 4096-bit, 810 MHz → 820.8 GB/s measured | 1/16 ("2.0/32 FMA/SM/clk") | Gen1 ×1 | 250 W |
| **CMP 90HX** | GA102 (Ampere, 8 nm) | `10de:220d` | GA102-100, count NOT FOUND | 10 GB GDDR6X | — | — | Gen1 ×16 | 320 W |
| **CMP 50HX** | TU102 (Turing, 12 nm) | `10de:1e09` | TU102-100; 20 GB boards report 20,480 MiB | 10 GB GDDR6 (some 20 GB) | — | 1/32 (locked by selector, §2.4) | Gen1 ×4 | 250 W |
| **CMP 40HX** | TU106 (Turing, 12 nm) | `10de:1f0b` | **2304 cores / 36 SM** / 288 tensor / 36 RT | 8 GB GDDR6 | 256-bit, **448.0 GB/s** | **237.6 GFLOPS (1:32)** | **Gen1 ×4** | 185 W |
| **CMP 30HX** | TU116 (Turing, 12 nm) | `10de:2189` | 1408 cores (TU116-100) | 6 GB GDDR6 | 192-bit, ~336 GB/s | 1/32 class | Gen1 ×? | 125 W |
| *(GP100 note)* | GP100 | `10de:15c2` — **"GP100 [CMP 100-100]"** | — | — | — | — | — | — |

**The GP100 row matters for this project.** `pci.ids` (v2.2, fetched 2026-11-11) lists `15c2  GP100 [CMP 100-100]`, i.e. a GP100-die mining part exists in the PCI ID database. I could **not** find any product page, datasheet, teardown, BIOS dump or unlock attempt for it — **NOT FOUND**. It is the one CMP part that is architecturally identical to the project's target, and nobody in the 2026 unlock ecosystem mentions it. That is a real gap, not a negative result.

Sources: `pci.ids` v2.2 (`https://pci-ids.ucw.cz/v2.2/pci.ids`); TPU `ASUS CMP 40HX` (`https://www.techpowerup.com/gpu-specs/asus-cmp-40hx.b8754`) for the 40HX row; duggasco README for GV100 census; Pry preprint for 170HX measurements; NVIDIA CMP product page for 30/40/50/90HX SKU table.

---

## 2. Per-card claim records

### 2.1 CMP 170HX (GA100) — the firmware-exploit unlock

**CMP-170HX-A — "A Canary in the Crypto Mine" (the anchor source for the whole 2026 ecosystem)**

| Field | Value |
|---|---|
| URL | https://zenodo.org/records/20916112 (PDF: `…/files/main.pdf`); DOI **10.5281/zenodo.20916112** |
| Author / date | Jon Pry, June 2026 (preprint, CC BY-SA 4.0 — **not peer-reviewed**) |
| Arch + silicon | GA100, 7 nm, same die as A100 |
| Shipping config | 10 GB native as measured (paper abstract: "10 GB instead of 80 GB"); note NVIDIA/TPU also shipped an 8 GB SKU — the paper's card is the 10 GB one |
| Claimed unlock | SM math rate 1/32 → full; memory capacity 10 → **80 GB**; PCIe Gen1 → **Gen2**; lane width ×4 → ×16 **by soldering** |
| Actual restriction mechanism | **Fuse-read-by-firmware**, not a physical gate, for all three firmware axes. Paper's own taxonomy: "a fuse read by firmware" vs "a fuse that physically gates a datapath". The rate cap is a *feature-override shadow register* (per-pipe math-rate code), the capacity is a *framebuffer geometry shadow*, the link is an *XVE fuse-override* |
| Technique | Stack-canary defeat in **HS Falcon** firmware: unbounded DMA copy of an attacker-length "signature" into a fixed buffer whose master canary sits at the top of the writable data segment → single linear overflow normalises guard, saved copy and return address → `$pc` at LEVEL2 → open PLMs → then **plain PL0 BAR0 writes** drive the override registers. Emulator used as a state oracle (HS memory is unreadable) |
| Driver / firmware / HW mod? | **Firmware exploit** (signed booter abused, nothing flashed). No driver patch. Board rework only for lane width (24 AC-coupling caps soldered) |
| Independent reproduction | **No** for the full chain. The *technique* is reproduced by third parties on other dies (§2.2, §2.3, §2.4); the 170HX-specific numbers are single-card, single-author |
| Measured before/after | FP32 393 → 12,233–12,256 Gflop/s (~31×); FP64 197 → 11,668 Gflop/s (~59×); FP64-tensor 191 → 11,786 (~62×); TF32 6,242 → 94,103 (~15×); capacity 10 → 80 GB (8×); PCIe Gen1×4 → Gen2×4 (2× BW). 80 GB is **not stable** at stock refresh: 2,796 errors in one gpu-burn run; stable at 0 errors only with a shorter refresh interval, at ~32 % throughput cost (64.6 vs 94.6 TFLOPS) |
| Persistence | Override values live in an always-on island → survive FLR and a clean stock driver load; the exploit runs **once** |
| What resisted | PCIe **Gen3** (no override field found; PHY calibration appears fuse-gated), **on-die ECC / runtime HBM MRS** (controller source-ID-locked), **lane width** (physical: caps depopulated) |
| Applicability to Pascal GP100 | **Low for the exploit, high for the taxonomy.** The paper never mentions Pascal, GP100, V100 or Turing. Its primitive depends on a specific SEC2/GSP booter regression present in the 580-era open-kernel booter. Pascal has no GSP-RM and no open-kernel-module era |

**Internal inconsistency I have to flag (do not propagate these numbers unqualified).** The paper's own arithmetic does not close on FP64. Reconciling FP32 12.23 TFLOPS and TF32 94.1 TFLOPS against a GA100 die implies **64 SM at ~1.4 GHz** (A100 TF32 156 TFLOPS × 64/108 = 92 TFLOPS ✓; 64 SM × 64 FP32 lanes × 2 × 1.41 GHz = 11.6 TFLOPS ✓). But GA100 does **32** FP64 FMA/clk/SM, i.e. ~5.8 TFLOPS at 64 SM — the paper reports **11.7 TFLOPS FP64**, which implies 64 FP64 lanes/SM, double the A100 architectural rate. Either the DGEMM figure is 2× scaled or the card is not 64 SM. **The ratios (31×/59×) are probably directionally right; the absolute FP64 number is not physically consistent and should be treated as unverified.**

This also kills the popular "the 170HX has a weird FP64:FP32 ratio" framing: at *native* settings FP64/FP32 = 197/393 = **0.50**, exactly A100's 1:2 ratio. The card is not FP64-crippled relative to its own FP32 — both are scaled down ~32× together. After the unlock the reported ratio becomes ~0.95, which is the suspicious part.

**CMP-170HX-B — Xing Kangwei, application-layer workaround (the *other*, earlier, independent track)**

| Field | Value |
|---|---|
| URL | https://arxiv.org/abs/2505.03782 (PDF 2505.03782, 28 pp.) |
| Author / date | Xing Kangwei (Jiangsu Univ.), 2025 |
| Claimed capability | >15× FP32, >3× LLM inference on a **stock, unmodified** 170HX |
| Mechanism | **Compiler/kernel inefficiency**, not a fuse: the throttle sits on the FMA pipe, so CUDA source can be rewritten to avoid FMA-class instructions and route work through other pipes |
| Mod required | None — source-level only |
| Reproduction | Independent of, and prior to, the Pry work; methods (OpenCL-Benchmark, mixbench, llama-bench) are public |
| Numbers | "FP32 exceeds 15 times the original capability"; "inference performance for certain precision levels surpasses threefold" (per-precision, not uniform) |
| Applicability to GP100 | **Directly relevant as a cheap first experiment.** If a GP100 part has any pipe-specific rate limiter, an FMA-avoiding kernel exposes it without any firmware work. On P100 specifically this is expected to show nothing, because P100's FP64/FP32 are at full architectural rate |

This is the important epistemic point about the 170HX: **two independent mechanisms produced "the card is 15–30× faster than review benchmarks said"** — one at the application layer (2025) and one at the firmware layer (2026). Blog coverage routinely merges them into one story. They are different claims with different mechanisms.

**CMP-170HX-C — `cmpunlocker` (the packaged tool)**

| Field | Value |
|---|---|
| URL | https://github.com/amoghmunikote/cmpunlocker |
| Date | 2026 (README self-describes coverage by Tom's Hardware, wccftech, LTT) |
| Claimed | Full SM throughput (SS0/SS1); 8 GB→**64 GB**, 10 GB→**40 GB** geometry; PCIe Gen2; **ECC DRAM+SRAM working**; 64 GB BAR1; JTAG Host2Jtag; VFIO passthrough; GPU profiling; persistence via patched modules |
| Mechanism | Patched `nvidia-open` 610.x kernel modules (in-driver unlock, not a pre-OS exploit); requires root, Secure Boot off |
| Reproduction | **B** — single maintainer, screenshot-level proof (`docs/img`), community Discord |
| Note | The 8→64 / 10→40 GB pair implies the two SKUs differ in stack population, not just strap |
| Conflict | Claims **ECC works**. Pry reports on-die ECC **resisted** and calls the HBM MRS path source-ID-locked. Unresolved — either "ECC" here means something narrower (SRAM ECC + DRAM ECC enable bit rather than on-die HBM ECC), or one of the two is wrong. Treat as **contradiction, unresolved** |

**CMP-170HX-D — claims I could NOT verify and am marking down**

- "74 SMs", "732–1,100 GB/s after unlocking", "$250–800 cards" — from `docs.tokios.com` / `bytwork.com` / `kentino.com`. **NOT FOUND** in any primary source. Pry reports no bandwidth increase at all: the capacity axis changes *framebuffer geometry*, not the HBM PLL or bus width, so bandwidth should be unchanged. **These bandwidth numbers are almost certainly fabricated.**
- "HBM2e/PCIe unlock" as a single feature is a conflation: HBM **capacity** was unlocked (with a stability caveat), HBM **bandwidth** was not addressed, and PCIe went to **Gen2, not Gen3, and not ×16 without a soldering iron**.

---

### 2.2 CMP 100-210 (GV100) — the best-documented unlock in the set

| Field | Value |
|---|---|
| URL | https://github.com/duggasco/CMP100-210 (README + `PORTING-2026-09-08-other-cards.md` + `docs/evidence/`) |
| Author / date | duggasco, Sept 2026. Licence CC BY-NC 4.0 / PolyForm NC |
| Arch + silicon | GV100, 12 nm, `10de:1df4`. Its own `OPT_PCIE_DEVIDA` fuse reads **0x1DB4 = Tesla V100-PCIE-16GB**; FWSECLIC byte-identical to a stock V100 built the same day |
| Shipping config | 80 SM (two TPCs cut), 16 GB HBM2 4096-bit at 810 MHz = 820.8 GB/s measured, FP64 at **1/16** (0.443 TFLOPS, "2.0/32 FMA/SM/clk"), tensor 7.097 TFLOPS, PCIe **Gen1 ×1**, video engines floorswept off |
| Claimed unlock | FP64 **15.5×**, tensor **14.4×**, PCIe **3.95×**, memory clock +8.4 % |
| Actual restriction mechanism | **Not fuses. VBIOS devinit register writes.** The die census (39,930 BAR0 registers, 1508 PLMs, 256-row OTP) found `OPT_SM_FMLA_SPEED_SELECT` / `IMLA` / `DP` **all read 0** — nothing is fused off. Diffing CMP VBIOS vs stock V100 at the devinit level: 7 differing writes of 431, of which 5 matter: `0x409664 ← 0x999` (FP64+tensor to 1/16), `HBMPLL_COEFF` NDIV 60 vs 65, `0x088610 ← 0` (PCIe→Gen1), NVENC/NVDEC floorsweep |
| Technique | Two-tier. **Three of four levers need no exploit** (plain L0 writes: PCIe CYA bits in `NV_XVE_PRIV_MISC_1` 0x08841C; memory PLL 6-step sequence). Only `0x409664` is PLM-guarded (`PLM @0x409650 = 0x8F`, write-level-3 only), reached via an **unbounded U16 InfoROM size copy in FWSECLIC** (`0x607E` → fixed 1123-byte DMEM buffer at `0x49D9`) whose stack canary is a **compile-time constant** `D[0x1B0] = 0x00006BD1`. Chain of 12-byte links via `mpopret` gadget `0x22C5/0x22C7/0x22C9`, resume at `0x41AC`. The payload (90 bytes in an InfoROM object) is delivered by **ordinary VBIOS reflash** and re-fires every boot |
| Driver / firmware / HW mod? | VBIOS mod (payload in InfoROM). No driver patch. No hardware mod for the four successful levers |
| Independent reproduction | **No** — one card. But the write-up includes a *negative* reproduction on a second SKU (below), which is stronger evidence than a claim |
| Measured before/after | FP64 0.443 → **6.876 TFLOP/s**; tensor HMMA 7.097 → **102.082**; FP32 12.756 → 12.741 (**unchanged** — proves the lift is pipe-specific, not a clock effect). Both throttled figures are *exactly* 1/16 flat across 9 occupancy/ILP configs → "a hardware rate divider rather than a latency artifact". Device read 820.8 → **889.4 GB/s**. H2D 0.20 → 0.79 GB/s, D2H 0.21 → 0.83. Numerics validated (DGEMM max abs err 8.882e-15 vs 9.095e-13 bound) |
| Negative results (valuable) | Permanent VBIOS devinit edit is **refused by RM**: `RmInitAdapter failed! (0x31:0xffff:2780)`, 6/6 reproducible, check lives in `nv-kernel.o`, card's own firmware happy (`BIOSCERT_ERR = 0`) → driver-side image integrity check. ECC gated by one VBIOS bit `bFlag5 bit0 SKU_SUPPORTS_ECC`, unreachable. Video engines: mask lift lands, then **Xid 79** (falls off bus 4.5 s later) because devinit skipped engine bring-up. NVLink fused off (`OPT_NVLINK_DISABLE = 0x3F`) |
| **Second SKU did NOT port** | Nine `10de:1d84` (PG500 SKU 110, VBIOS 88.00.9D.00.00): restrictions **are** fused there (`SM_FMLA/IMLA/DP_SPEED_SELECT` all read 1, both PCIe boot-disable fuses 1), and FWSECLIC ships **AES-encrypted** (7.99 bits/byte vs 6.81; 50 repeated AES blocks). Nothing written, nothing unlocked. Honest scope: *same product name, two different products* |
| **CMP 170HX port failed — tested, not assumed** | The same FWSECLIC bug is present on GA100 but **PreOS is not heavy-secure there** (`IMEMSecBase/Size = 0x0/0x0`; `SCTL = 0x00007011` → LSMODE 1, HSMODE 0, **UCODE_LEVEL 1**). Level 1 is not a privilege tier on GA100: across 319 live PLM rows, **zero** grant L1 while denying L0; 22 rows are `0xD` (L0,L2,L3) where L1 is *worse*. Self-promotion closed (`SCTL.HSMODE` read-only; all 25 `iowr` sites use r9+, outside the r0–r8 `mpop` restores). Also the 170HX overflow can't even reach the stack: `0x1FC7` bytes of flash above the directory vs `0xF257` needed |
| CMP 90HX note | "unguarded at the version check, but PreOS is not heavy-secure there either" |
| Applicability to Pascal GP100 | **This is the single most transferable document in the set**, because it establishes the *diagnostic procedure* (die census → devinit diff → PLM map → "is PreOS heavy-secure?") and because Volta is architecturally closer to Pascal than Ampere is: pre-Ampere 3-level PLM layout, pre-Ampere fuse array survives into Turing. Two GP100-relevant open questions it creates: **(a)** is Pascal `FWSECLIC` plaintext or encrypted? **(b)** does Pascal PreOS run in HS with `IMEMSecBase != 0`? Both are readable with a VBIOS dump and a disassembler — no hardware risk |

---

### 2.3 CMP 90HX (GA102) — compute unlock, and the driver as a second lock

| Field | Value |
|---|---|
| URL | https://github.com/WildFlash1st/cmp90hx-unlock-for-windows (UEFI/Windows); https://github.com/bendy2/cmp90hx (Linux, persistent) |
| Date | 2026 |
| Arch + silicon | GA102, `10de:220d` |
| Shipping config | 10 GB GDDR6X, 320 W, Gen1 ×16 per the tool's own "honest expectations" |
| Claimed unlock | llama-bench pp512 **~230 → ~3,705 t/s (16×)**; graphics via patched driver |
| Actual restriction mechanism | Firmware-gated compute selectors **plus a second, independent driver-side lock**: "The stock NVIDIA driver still blocks CMP cards from rendering (the restriction lives in the driver too, not only the firmware)" |
| Technique | Pre-OS EFI app drives SEC2 through its secure boot: open WPR2, load signed "canary" payload (V67) into the SEC2 booter, open PLM, set **SS0/SS1** and `GFX_SPEED_SELECT = 4`, FLR, then chainload Windows with **no POST** (a POST would drop the unlock). Explicitly cites Pry for the bug and `jdowning100`/`bendy2` for the port |
| Driver / firmware / HW mod? | Firmware exploit + **unsigned EFI** (Secure Boot off) + patched driver for graphics only. Volatile across POST |
| Reproduction | **B/A** — "verified on two real systems", with artefacts in `tests/` (llama-bench output, HWiNFO log, game screenshot). Gaming numbers came *with* soldered capacitors |
| Numbers | pp512 3705.40 ± 410.21 t/s, tg16 139.20; 10,239 MiB VRAM visible; gaming 31–63 FPS (avg 48.7) at 1875 MHz, ~145 W, 44–57 °C |
| Linux variant (bendy2) | Patched open module 580.159.03 that lifts **nine RM issue-rate fields** — `DP`, `FFMA`, `FMLA16`, `FMLA32`, `IMLA0`–`IMLA4` — via a bootstrap `nvidia.ko` inside the init window, then two PCIe bus resets, then the stock module. Explicitly does **not** touch VRAM/FBPA/LMR/ECC/VBIOS/OTP/PCIe rate. ~2 min per card, 11 min for six cards |
| Applicability to GP100 | The bendy2 list is the useful artefact: **the cap is expressed as per-pipe "issue rate" fields queryable through RM**, which is a mechanism a Pascal driver plausibly also has. Nothing to lift on P100 if FP64/FP32 are already full rate |

---

### 2.4 CMP 50HX (TU102) — "same performance as a 2080 Ti", and what that phrase actually meant

| Field | Value |
|---|---|
| URL | https://github.com/xrip/cmp50hx-unlock (branch `master`); measurement file `efi-unlock/runs/20260910-ab-stock-vs-efi.md` |
| Date | Sept 2026 (live run 2026-09-10, host `.224`) |
| Arch + silicon | TU102, `10de:1e09`, board `10de:1554`, subsystem `1462:371f` |
| Shipping config | 10 GB GDDR6 (20 GB boards validated: 20,480 MiB), Gen1 ×4 |
| Claimed unlock | **"Same performance as RTX 2080 Ti achieved"**; full compute + DP4A; PCIe Gen2; ReBAR; P2P |
| Actual restriction mechanism | Compute: SS0/SS1 speed-select, opened via PLM (firmware). PCIe: XVE capability registers, but with a **hardware-controlled** bit — "`PL_LINK_RATE` bit 20 … is hardware-controlled — no driver or EFI write can change it" |
| Technique | Port of `PZH1gdmu/CMP40HX-Unlock` v3.0.0 UEFI app; V67 canary Booter exploit pre-OS; chainload Linux boot manager with no POST. `EnableGpuFirmware=1` on Windows so the state survives into the GSP-based driver |
| Driver / firmware / HW mod? | Firmware exploit, no kernel patch needed for compute. Gen2 needs either the Windows BYOVD logon task or a patched module |
| Reproduction | **B** — A/B against the **stock unpatched** driver on one host: **FP32 0.427 → 13.512 TFLOP/s (31.7×)**, **DP4A 1.689 → 47.984 TIOP/s (28.4×)**, zero Xid. Multiple third-party reporters in the linked issue thread (mixed results, some boards hang at `[50HX f] 2 root bridge(s)`) |
| On "= 2080 Ti" | **True only in FP32 TFLOPS.** 13.512 TFLOPS ≈ 2080 Ti's 13.45. It is *not* a die/BIOS identity change, and it does **not** fix the parts of the 2080 Ti experience that come from elsewhere: no display outputs, Gen1 (or Gen2) ×4 rather than Gen3 ×16, and ray tracing that "does not run on this card" per multiple reporters |
| Applicability to GP100 | Turing keeps the **pre-Ampere fuse array** (duggasco), so TU102's selector layout is the closest published analogue to Pascal's. The PCIe finding is the transferable negative: a link-rate bit that is hardware-controlled defeats firmware unlocking, which is exactly the class of thing to expect on a P100 |

**The "CMP 50HX → 2080 Ti crossflash" question, answered precisely.** Three different things get called this, and only one of them is real:

1. **VBIOS crossflash to an RTX 2080 Ti ROM — NOT FOUND as a working practice, and strongly indicated to fail.** What people actually flash is *other CMP 50HX VBIOSes* (e.g. TPU VBIOS 262191 / 241788) using **nvflashk** to change fan behaviour and idle power. No source shows a 2080 Ti ROM booting a 50HX. A 2080 Ti VBIOS expects 11 GB on 352-bit and a different board; the 50HX is 10 GB on 320-bit.
2. **Driver name spoofing to display "RTX 2080 Ti" — real but worthless.** `dartraiden/NVIDIA-patcher` issue #453: the reporter decrypted the driver's GPU-name tables in 472 and 581 and patched the card to identify as RTX 2080 Ti across OpenGL/Vulkan/CUDA/PhysX/OpenCL. His own verdict: *"Does it give any benefits to the card? I don't think so. Purely visual crap."* Also notes it breaks if GSP firmware is loaded.
3. **Compute unlock to 2080 Ti-class FP32 — real** (xrip, above).

And the pre-unlock state of the art, from the same issue thread, is a clean statement of the mechanism everyone was stuck behind: *"Do not expect it to be on pair with the real RTX 2080 Ti since there is artificial slow downs of some gpu math functions. Still not solved by anyone - this requires hacking the card itself, stupid Falcon bird gets in a way."*

**x16 lane restoration on 50HX: tried and failed, publicly.** Tom's Hardware reports Professional Review's attempt to re-enable the other 12 lanes on a 50HX with a solder job — *"wasn't able to bring them back online"*. This is the correct contrast with Pry's 170HX success (he soldered 24 AC-coupling caps and did get ×16): the caps are depopulated on both, but success depends on the specific board having the pads, the correct cap values, and per-lane receiver detection working afterwards. **Hardware lane restoration is board-specific, not a technique.**

---

### 2.5 CMP 40HX (TU106) — the most-reproduced compute unlock

| Field | Value |
|---|---|
| URL | https://github.com/PZH1gdmu/CMP40HX-Unlock (v3.0.0, MIT, Windows/UEFI); https://github.com/Cyridd/cmpunlocker (Linux + Windows fork); https://github.com/NoPantsNoLife/cmp40hx_unlocker (independent Linux patch set) |
| Date | 2026, multiple independent maintainers |
| Arch + silicon | TU106-100, `10de:1f0b`, PG161 SKU 100 |
| Shipping config | 2304 cores / 36 SM, 288 tensor, 8 GB GDDR6 256-bit **448 GB/s**, FP32 7.603 TFLOPS, **FP64 237.6 GFLOPS (1:32)**, PCIe **Gen1 ×4**, BAR1 64 MiB |
| Claimed unlock | Compute/tensor full rate; PCIe **Gen2 ×16** (~6.4 GB/s); **ReBAR 8 GiB**; optional Vulkan pipeline-bind throttle patch |
| Actual restriction mechanism | Three separate, explicitly separated by the maintainers: (i) protected **GSP/SEC2 init state** (PLM-gated selectors), (ii) XVE PCIe policy registers + a real link retrain, (iii) BAR1 aperture sizing. Plus (iv) a genuine **artificial delay in the userspace driver** on classic `vkCmdBindPipeline` paths, patched in `libnvidia-glcore.so` |
| Technique | `SS0 = 0x88888888`, `SS1 = 0x00000008`, `FECS_PLM = 0xFFFFFF8F`, WPR2/SEC2 `RESET_PLM`. Payload injected into the SEC2 Booter flow at privileged phase. Windows path = unsigned EFI app; Linux path = patched open modules (580.173.02 / 610.57.04 / 615.78.08) or a pre-driver CPU-RM module with GSP off |
| Driver / firmware / HW mod? | **All three variants exist**: patched kernel module (Linux), unsigned pre-OS EFI (Windows), no VBIOS flash in any of them |
| Reproduction | **Strongest in the set.** ≥4 independently-maintained repos, multiple forks with their own release notes and bug threads (`Cyridd/cmpunlocker` #22, `PZH1gdmu` #29), third-party confirmation of individual fixes |
| Numbers | Tensor `SS0=0x88888888`, FP16 HGEMM **~50 TFLOPS** (locked ~8 T); FP32 **~1.9 → ~8.35 TFLOPS** (≈4.4×); PCIe Gen2 ×16 ≈6.4 GB/s vs Gen1 ≈3.4 GB/s; ReBAR 64 MiB → 8192 MiB |
| Volatility | Explicitly volatile: "cleared by POST, FLR, driver reset, or a power cycle" |
| Not unlocked | "PCIe Gen3 and RT-core unlocks are research topics and are not advertised as working features" |
| Applicability to GP100 | Medium. TU106 is the same 12 nm generation as GV100 and shares the pre-Ampere fuse/PLM layout. The **`0x409664` / SS0-SS1 selector family is the mechanism to look for on Pascal**. But 40HX gains come from a 1/32 FP32 rate that P100 does not have |

---

### 2.6 CMP 30HX (TU116) — the card with no compute unlock

| Field | Value |
|---|---|
| URL | https://github.com/ngthaihoc/CMP30HXmodtoGEN2; driver side: https://github.com/dartraiden/NVIDIA-patcher (issues #530, #591) |
| Date | Sept–Nov 2026 |
| Arch + silicon | TU116-100, `10de:2189`, 1408 cores, 6 GB 192-bit |
| Claimed unlock | **PCIe Gen2 ×16 only** (~6.4 GB/s); 3D acceleration via patched driver |
| Actual restriction | Link training / lane identification, partly **physical** — the project's prerequisites include "a CMP 30HX with a physical resistor modification for x16 lane identification" |
| Technique | BAR0 MMIO writes via kernel access + root-port retrain; Windows AIO script changes ASPM, fast startup, Memory Integrity, vulnerable-driver blocklist |
| Driver / firmware / HW mod? | **Hardware resistor mod required**, plus unsigned EFI/driver helper, plus system security settings |
| Reproduction | **C** — 67 stars, 1 contributor report chain; issue #591 is a user success report, #530 an "interesting case" with Gen3 ×16 |
| Compute unlock | **NOT FOUND.** No project claims an SM/tensor unlock for TU116. Consistent with TU116 having no tensor cores and no rate-limited pipe worth lifting — its locks are PCIe width/speed, display outputs and driver policy |
| Applicability to GP100 | Low, but it is the clean example of "some cards have nothing to unlock on the compute axis, and the interesting lock is elsewhere" |

---

## 3. Mechanism taxonomy (the part that matters for GP100)

| # | Mechanism | Where it was actually observed | How it is defeated | Does it transfer as a *concept*? |
|---|---|---|---|---|
| 1 | **Fuse read by subvertible firmware** (advisory, not physical) | 170HX SM rate, 170HX capacity, 170HX link-cap | Get code execution at L2/L3, open PLMs, write the *shadow override* register | Yes, *if* Pascal's PreOS runs in HS (§2.2) |
| 2 | **VBIOS devinit register writes** (no fuse at all) | CMP 100-210: `0x409664 ← 0x999`, PCIe `0x088610 ← 0` | Plain L0 write after opening one PLM, or a ROM payload | Yes — and this is the cheapest thing to test on GP100: dump the VBIOS, diff against P100, look at devinit |
| 3 | **RM issue-rate limiter fields** | CMP 90HX: DP/FFMA/FMLA16/32/IMLA0–4 | Patched driver, pre-driver bootstrap module | Yes, driver-side, no exploit |
| 4 | **Driver-side feature/name gating** | CMP rendering blocked by stock driver; 40HX Vulkan bind delay; 50HX name spoof | Patch the driver (or its userspace lib) | Yes, but cosmetic/per-feature |
| 5 | **Physically depopulated lanes / missing caps** | 170HX ×4→×16 (soldered 24 caps, worked); 50HX ×4→×16 (soldered, **failed**) | Soldering iron | Board-specific, not a technique |
| 6 | **Mass-masked / mis-binned hardware** | 6800LE (see `historical_unlocks.md`); 170HX 80 GB errors at stock refresh | Software unmask, then accept yield risk | Yes as a *warning*: a "locked" unit may be a QC reject |
| 7 | **Encrypted secure firmware** | CMP 100-210 `10de:1d84` branch | Nothing in-band; "undetermined" not "absent" | Yes — this is the likely hard stop on any Pascal part |

---

## 4. What is solid, what is thin

**Solid (A):**
- CMP 100-210's restrictions are **devinit writes, not fuses**, with a register-level diff and numeric validation. The FP64/tensor 1/16 → full lift is cleanly A/B'd on one boot, one binary, one register.
- The V67/PLM mechanism, as described in the Pry preprint, with explicit negative results (Gen3, ECC, HBM MRS, lane width).
- CMP 40HX: independent repos, independent forks, published failure modes, explicit volatility.

**Thin (B or worse):**
- Every CMP 170HX **number** is single-card, single-author, and the FP64 figure does not reconcile with GA100's architecture.
- No card in this survey has been reproduced by a *disinterested* third party with instrumentation. The "independent" repos all cite each other and the same 2026 preprint.
- CMP 30HX compute unlock: **does not exist** as far as I can find.
- GP100 `CMP 100-100`: exists in `pci.ids`, **zero** documentation anywhere else.

**Explicit contradictions to carry forward:**
1. Pry: on-die ECC **could not** be enabled (HBM MRS source-ID-locked). `cmpunlocker`: ECC DRAM+SRAM **working**. Unresolved.
2. Pry: 80 GB physically present but **fails stress** at stock refresh (QC-binned). Marketing coverage: "the VRAM was there all along" (implying it was purely artificial). **Pry's own data says it was partly a bin.**
3. `duggasco`'s related-parts table lists the CMP 90HX as `10de:16e8`; `pci.ids` says `220d` (and `16e8` is a Broadcom Ethernet partition). Use `220d`.
4. "1/32 FP64" is true for 40HX/50HX but the 170HX's native FP64:FP32 is **1:2**, not 1:32 relative to FP32 — the whole card is scaled ~32×, not FP64 specifically.

---

## 5. Sources index

| ID | URL | Type |
|---|---|---|
| S1 | https://zenodo.org/records/20916112 | Preprint (PDF, 16 pp.), primary |
| S2 | https://arxiv.org/abs/2505.03782 | Preprint, 28 pp., primary |
| S3 | https://github.com/duggasco/CMP100-210 | Repo + evidence dir, primary |
| S4 | https://github.com/amoghmunikote/cmpunlocker | Repo, primary |
| S5 | https://github.com/xrip/cmp50hx-unlock | Repo + A/B run logs, primary |
| S6 | https://github.com/PZH1gdmu/CMP40HX-Unlock | Repo (MIT, v3.0.0), primary |
| S7 | https://github.com/Cyridd/cmpunlocker | Fork w/ independent release notes |
| S8 | https://github.com/WildFlash1st/cmp90hx-unlock-for-windows | Repo + `tests/` artefacts |
| S9 | https://github.com/bendy2/cmp90hx | Repo, RM issue-rate field list |
| S10 | https://github.com/Zagitta/gpu-unlock | Repo (RTX consumer tensor unlock) |
| S11 | https://www.techpowerup.com/gpu-specs/asus-cmp-40hx.b8754 | Spec page (only TPU page readable) |
| S12 | https://pci-ids.ucw.cz/v2.2/pci.ids | Device-ID ground truth |
| S13 | https://github.com/dartraiden/NVIDIA-patcher (issues #453, #530, #575, #591) | Driver-patch project + field reports |
| S14 | https://github.com/ngthaihoc/CMP30HXmodtoGEN2 | Repo (30HX, PCIe only) |
| S15 | https://www.tomshardware.com/pc-components/gpus/crypto-mining-version-of-rtx-2080-ti-crippled-by-pcie-lanes-in-gaming-test | Press, but reports a *specific failed experiment* |
| S16 | https://github.com/jdowning100/cmpunlocker | Referenced upstream (rejoin16 PLM/render-mask) — **not opened**, cited by S8 |
| S17 | https://www.nvidia.com/en-us/cmp/ | Vendor SKU table (hash rate, TDP, memory) |

Not opened / not found: TPU spec pages for 170HX, 100-210, 90HX, 50HX, 30HX (bot-walled); any GP100 "CMP 100-100" documentation; any `CMP 220HX`.
