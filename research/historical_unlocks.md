# Historical GPU "Unlocks" — Primary-Source Case Files and GP100 Transferability

**Project:** `project-gp100`
**Compiled:** 2026-11-11
**Companion file:** `cmp_research.md` (CMP mining cards and modern RTX)

---

## 0. Why this file exists

Every "unlock" claim on the internet is one of six mechanisms wearing the same word. Before any GP100 experiment, it is worth knowing which ones have actually been demonstrated, on what silicon, by whom, and with what success rate — because the *mechanism* is what transfers, never the specific register.

**Evidence grades:** **A** = primary artefact with method + numbers + reproduction path · **B** = author's own claim, no disinterested reproduction · **C** = press/forum corroboration only · **NOT FOUND** = could not open a source; recorded as unknown.

---

## 1. The reference case: GeForce 6800LE / NV40 masked execution units (2004–05)

This is the canonical "unlock" and the yardstick everything else gets measured against, because the mechanism was documented by the tool's author rather than inferred from results.

| Field | Value |
|---|---|
| Primary source | RivaTuner documentation / FAQ by Alexey Nicolaychuk ("Unwinder"), mirrored at https://radeon.ru/rivatuner/readme/ |
| Tool | RivaTuner 15.x with the bundled **NVStrap** driver |
| Silicon | NV40 (6800 GT/Ultra/6800/6800LE), NV41, NV43 |
| Shipping config | 6800LE: **8 pixel pipelines / 4 vertex units**, 128 MB DDR. 6800: 12/5. GT/Ultra: 16/6. Same die throughout |
| Claimed unlock | 6800LE → 12/6 or 16/6 pipelines; 6200 (NV43) → 6600-class |
| **Actual mechanism (two independent locks)** | **(i) Software units mask** — the VGA BIOS simply doesn't enable a unit it could. **(ii) Hardware units mask** — "defined by strapping resistors located on GPU package", which hardwire the configuration-register bit to 0 |
| The crucial detail | NV40 has a **units configuration register** where each pixel/vertex unit is one bit. The *hardware* mask is stored in a **read-only visibility register** that only reports which units are bad; "the real mask, affecting configuration register bits' programmability is stored in different register, which is simply initialized by BIOS with value stored in hardwired register. So it is possible to reprogram it." **The strap is advisory because it is copied into a writable register at POST.** |
| Driver/firmware/HW mod? | Software only (NVStrap.sys, a boot bus extender loaded before the OS kernel). Optional ROM route: `NV40BIOSHwUnitsMaskEliminator` patch script to bake the unlock into the VBIOS for Linux use |
| Independent reproduction | **Yes — large-scale.** guru3D poll on the RC15.2 softmod: **139 (57.2 %) got 16 pipes + 6 vp working**; 8 (3.3 %) 16p/5vp; **69 (28.4 %) 12p/6vp**; 27 (11.1 %) failed. A Dutch community batch reported "~50 % fully operational after unlocking all pipelines, ~85 % allow at least 12 pipelines" |
| Measured before/after | Sparkle 6800NU: 3DMark03 **8752 → 9612** (12x1,5vp → 16x1,6vp) at stock clocks, **10371** with OC. Asus 6800: **9322 → 10304**. (Both self-reported forum numbers, grade B for the numbers, A for the mechanism) |
| Decision rule the author gave | If `SW units mask` reads `none`, the card's configuration is purely hardware-determined and only defective units are masked → **don't bother**. If it reads e.g. `pixel 0001b`, the vendor soft-locked good units → **~100 % success rate** |
| Failure mode | Bad units produce artifacts, instability, or (subtly) a card that refuses *any* overclock because the driver's clock stress test detects the broken units. The author explicitly warns against disabling that test |
| **Lesson for GP100** | A masked-unit unlock only pays when (a) the die is the same as a bigger SKU, and (b) the mask is *copied into a writable register* rather than gating the datapath. Both were true on NV40. Neither is true on a full-die P100 (§6) |

---

## 2. NVStrap device-ID spoofing (GeForce ⇄ Quadro ⇄ Tesla), 2003–2010

| Field | Value |
|---|---|
| Primary source | Same RivaTuner documentation; plus https://altechnative.net/virtualized-gaming-nvidia-cards-part-3-how-to-modify-2xx-4xx-series-geforce-into-a-quadro/ (Fermi-era strap editing, with byte offsets) |
| Mechanism class | **(e) spoofing device IDs to get features** — no silicon change at all |
| How it worked (software) | `NVStrap.sys` is a **boot bus extender driver loaded before the OS kernel**, so "neither Windows nor Detonator driver will be able to detect the real PCI DeviceID". Maps GeForce→Quadro by OR-ing **8** into the DeviceID (GeForce4 and newer) or **3** (GeForce3 and older) |
| How it worked (firmware) | For FX and newer: **"Use ROM straps for PCI DeviceID programming"** — the device ID lives in a 16-byte strap block in the VBIOS (Fermi: file offset **0x58**), as AND-mask/OR-mask pairs. Device-ID bits are strap bits **10–13 (ID bits 0–3) and 28 (bit 4)**. `nvflash --straps 0x7FFC3FFF 0x10006000 0x7FF1FFFF 0x00020000` writes it with the checksum handled for you. Worked example: GTX 480 `0x06C0` → Quadro 6000 `0x06D8` |
| Vendor countermeasure (real, documented) | From **Detonator 30.82**, NVIDIA "protected the Detonator against the NVStrap driver": on detecting a modified DeviceID it "iteratively increases internal delay counter and purposely spend time in internal wait loops, emulating progressing system slowdown and finally system hang." Workarounds: the `NVStrapAntiprotection` patch script, or the ROM-strap route |
| Second countermeasure | From NV25 onward NVIDIA stopped using the PCI DeviceID to decide Quadro-ness, so "it's not enough to override the DeviceID only to unlock the professional Quadro features"; SoftQuadro4 driver patches were required, and even then often failed |
| Independent reproduction | **Yes, extremely widely** — this was mainstream practice for a decade; SoftQuadro/NVStrap threads on guru3D run to hundreds of posts with per-card results |
| Honest limits | GeForce→Quadro works when a Quadro clone exists on the same die. **GeForce→Tesla and Tesla→Quadro**: claimed repeatedly in forums, but I found **no primary source with before/after measurements** → **NOT FOUND**. Treat as unverified |
| **Lesson for GP100** | Device-ID spoofing is a **host-driver** trick. It changes what the driver *believes* and therefore which features it enables. It cannot create throughput that the firmware has gated, and NVIDIA has repeatedly responded by hardening the driver rather than the silicon |

### 2b. The same mechanism, modern and proven on Pascal: `vgpu_unlock`

| Field | Value |
|---|---|
| URL | https://github.com/DualCoder/vgpu_unlock |
| Date | 2021 (actively maintained thereafter) |
| Claimed capability | Run NVIDIA vGPU (GRID) on consumer GeForce/Quadro cards that the driver refuses to virtualize |
| Mechanism | Pure device-ID/feature spoofing at the driver boundary. (i) A **userspace script uses frida to intercept ioctl** traffic between `nvidia-vgpud`/`nvidia-vgpu-mgr` and the kernel, rewriting the reported PCI device ID to a vGPU-capable one. (ii) A **kernel-module hook** (`vgpu_unlock_hooks.c`) replaces `ioremap`/`memcpy` in `os-interface.c` to maintain a shadow view of the mapped BAR and patch what the driver reads back from the GPU |
| Supported | Maxwell, **Pascal**, Volta (untested), Turing; Ampere "work in progress" |
| Mod required | Patched driver (source-level hook) + frida injection; no firmware, no hardware |
| Independent reproduction | **Yes** — multiple downstream distros/patchers (`vgpu_unlock-rs`, `benjamindoron/vGPU-Unlock-Patcher`, Proxmox guides) and years of community use |
| **Lesson for GP100** | This is the one unlock family with **demonstrated Pascal support**. If a GP100 experiment needs a capability gated by PCI ID / driver feature table (vGPU, TCC-vs-WDDM, ECC toggling, MIG-like partitioning), it is already known-reachable on Pascal. Note it does **not** change throughput |

---

## 3. GTX 465 → GTX 470 (GF100, 2010) — VBIOS crossflash gated on die marking

| Field | Value |
|---|---|
| Primary sources | https://www.techpowerup.com/forums/threads/how-to-unlock-gtx-465-and-upgrade-to-gtx-470.124447/ ; https://hardforum.com/threads/465-to-470-unlock-report.1534734/ ; https://forums.guru3d.com/threads/how-to-unlock-your-gtx-465-into-a-gtx-470.322823/ |
| Silicon | GF100. GTX 465 = **352 shaders / 11 SM**, 1024 MB on 256-bit. GTX 470 = **448 shaders / 14 SM**, 1280 MB on **320-bit** |
| Claimed unlock | +96 SP, +12 TMU, +8 ROP, 320-bit bus, +256 MB |
| Actual mechanism | **VBIOS crossflash** (nvflash the 470 ROM). Not a register unlock — the extra SMs, ROPs and the wider memory bus were *enabled by the different VBIOS*, which means the silicon had to be a 470 already |
| The gate | The guide's first step is physical: **"check the number on GPU, if it's GF100-275-A3. That means you can unlock."** Hardforum: "It seems you need the **PNY GTX 465 black PCB** versions to unlock to a 470. The blue PCB versions were legitimate GTX 465s, 352 cores, 1024MB memory." |
| Driver/firmware mod? | Firmware (VBIOS). Booting from a USB stick with nvflash; `nvflash -9` to erase first |
| Independent reproduction | **Yes**, with a clear split: black-PCB (10-layer, 470-class) cards unlocked; blue-PCB cards did not. Success was **batch-dependent, not technique-dependent** |
| Failure mode | Wrong PCB → no boot / brick. This is the classic "crossflash a bigger card's ROM onto a smaller card" hazard |
| **Lesson for GP100** | The pattern to test first on a mysterious GP100 part: **does its PCB/board number and die marking match a bigger SKU?** If yes, a VBIOS crossflash is the cheapest possible unlock and is now much easier than in 2010 (§4). If no, it will brick |

---

## 4. nvflashk / OMGVflash — BIOS signature lock broken (2023)

| Field | Value |
|---|---|
| Primary sources | https://www.techpowerup.com/312631/nvidia-bios-signature-lock-broken-vbios-modding-and-crossflash-enabled-by-groundbreaking-new-tools ; https://github.com/B47741/nvflash (nvflashk) |
| Authors / date | **nvflashk** by "Kefinator", **OMGVflash** by "Veii" (forum handles); TechPowerUp coverage 2023-08-21 |
| Claimed capability | Flash almost any signed vBIOS onto almost any GeForce; bypass the BIOS **signature check** and the **vendor/device ID checks** that blocked crossflashing |
| Mechanism | Patched `nvflash` (userspace tool patching), not a silicon or firmware vulnerability. Removes the signature/ID validation in the flashing utility so the ROM is written; the GPU then boots it |
| Mod required | Tool patch only. Custom (unsigned) BIOS support was still "coming soon" at release |
| Independent reproduction | **Yes** — two independently developed tools released within days of each other, plus years of downstream use; the release includes `--protectoff` and a backup-first workflow |
| Why it matters here | It converts "can I get this ROM onto the card" from a hard problem into a solved one, which is what made the 2026 CMP work practical (e.g. flashing alternate CMP 50HX ROMs to fix fan/idle behaviour). It does **not** make an incompatible ROM boot |
| **Lesson for GP100** | Useful as *delivery* tooling for a devinit-level VBIOS edit (§CMP-100-210). Note duggasco's finding that modern RM refuses to POST a card whose NVIDIA-authored ucode image differs by one byte — signature bypass at the flash level does not bypass the **driver's** image integrity check |

---

## 5. RTX 20/30/40 "tensor core unlock" (2026)

| Field | Value |
|---|---|
| Primary source | https://github.com/Zagitta/gpu-unlock (GPL-2.0, Linux kernel module, v2.0.0) |
| Claim | GeForce cards ship with tensor cores capped to **half rate for FP16/BF16/TF32 with FP32 accumulate** — the math nearly all training and unquantized inference uses — while the same silicon sold as an RTX A-series runs at full rate. `gpu_unlock` removes the cap at boot |
| Mechanism | **Rate selector, not masked units.** At boot, before `nvidia` binds, the module runs the same V67/PLM technique as the CMP work and writes **SS0 = `0x88888888`** (full BF16 rate) and **SS1 = `0x8`** (4-bit IMLA4), then performs an **FLR before the unmodified driver binds**. "No patched driver, no VBIOS flash, nothing to redo when NVIDIA releases a new driver" |
| Supported | Ampere RTX 30: **"Stable, 100+ user reports"**. Turing RTX 20 and Ada RTX 40: **Experimental**. Blackwell RTX 50: not supported, "unlikely to happen" |
| Driver/firmware mod? | Neither — a kernel module in the initramfs, opted in via `gpu_unlock.targets=` on the kernel command line |
| Measured before/after (dense BF16, FP32 accumulate, stock power limits) | 3060 12 GB 27→51 TFLOPS (+87 %); 3060 Ti 37→68 (+82 %); 3070 40→72 (+81 %); 3080 65→113 (+73 %); 3090 75→125 (+65 %); 3090 Ti 88→157 (+80 %); 4070 Ti 81→150 (+84 %); 4080 104→193 (+87 %); **4090 165→329 (+100 %)** |
| Real-workload gains | LLM prefill +25–55 %; TTFT −25–30 %; LoRA/full fine-tune +25–50 %; SDXL-class image gen +30–55 %; FlashAttention/SDPA +50–60 %; **decode/token-gen 0 %** (memory bound); INT8/FP8/INT4 0 %; gaming/FP32 0 % |
| Crucial honesty | "The RTX 4090 runs out of power before it runs out of tensor cores, so large GEMMs at stock power limits gain much less than the peak rate suggests." Outputs are **bit-identical** before/after — only speed changes |
| Independent reproduction | **B+** — 100+ user reports via the issue tracker for Ampere, plus an independent Windows port (https://github.com/impacifist/Windows-GPU-UNLOCK) and a Turing port (`haohervchb/Turing-unlock`, `unitypit71/rtx4070tisuper-tensor-unlock`). No controlled third-party study |
| Counter-argument to weigh | GA102 has **512** FP16-FMA/clk/SM vs A100's 1024, i.e. the consumer part is genuinely narrower per SM. A clean 2.00× gain is consistent both with "a selector bit was half" **and** with "the benchmark was issue-limited". Bit-identical output argues for a rate selector. **The claim is plausible; the mechanism is not independently instrumented** |
| **Lesson for GP100** | This is the most *architecturally transferable* claim in the whole set: the SS0/SS1 selector family exists pre-Ampere (duggasco: "Turing keeps the pre-Ampere fuse array"), and the technique needs only PLM access at boot. **But** the dividend exists only if Pascal has a rate-limited pipe. On P100, FP64/FP32 are already at architectural rate (see §6) — there is nothing to lift |

---

## 6. Contrast cases (things that look like unlocks but aren't)

### 6a. Radeon 9500 → 9700 (R300, 2002–03) — the *hardware* lock

- **Sources:** https://www.overclockers.com/forums/threads/how-to-change-a-radeon-9500-to-be-a-radeon-9700.154682/ ; https://www.philscomputerlab.com/radeon-9500-to-9700-softmod.html
- **What it took:** only the **128 MB Radeon 9500 non-Pro with the L-shaped memory layout** (physically a 9700 board) could do it. Two separate steps: **BIOS flash** to enable the **256-bit** memory bus, and **resoldering a capacitor** to enable all 8 pipelines. The ATI Omega drivers later shipped a softmod that opened the 4 dormant pipes in software only.
- **Why it's a contrast, not a precedent:** on the 64 MB / non-L-shaped boards the second 128-bit memory channel and its chips were **not present**. Forum consensus: "The only 9500 models that can honestly mod to a true 9700 are the NON-pro cards that had the L-shaped layout… Those cards actually did have 256-bit memory bus from the very beginning."
- **Lesson:** when the missing capability is missing *silicon*, software cannot help. This is the same wall as the 12 GB Tesla P100 (§7).

### 6b. RTX 4090 48 GB / 4080 Super 32 GB (2024) — added hardware, not an unlock

- **Sources:** https://www.tomshardware.com/pc-components/gpus/nvidia-gaming-gpus-modded-with-2x-vram-for-ai-workloads ; https://www.tomshardware.com/pc-components/gpus/blower-style-rtx-4090-48gb-teardown-reveals-dual-sided-memory-configuration-pcb-design-echoes-the-rtx-3090
- **Mechanism:** custom PCB with memory on both sides (24 modules instead of 12), GPU core and existing 2 GB GDDR6X chips reballed and transplanted. **Stock GeForce drivers recognise the card.** Reported use of leaked NVIDIA internal tools (MATS/MODS) to configure VRAM size and disable dead channels without breaking checksums.
- **Why it matters:** it is the clean modern proof that "capacity" can be a *board* property rather than a die property — and the clean modern proof that this costs a rework station, not a driver patch. **Core throughput is unchanged.**

### 6c. GTX 465's sibling: "LHR" and clock/power policy

Not unlocks in the sense used here. LHR (2021) was a driver+firmware mining throttle that was partially defeated by driver versions and by avoiding the detection handshake — a **rate/behaviour limiter**, category (b), and explicitly out of scope for GP100 (no LHR on Pascal). `nvidia-smi -pl` / application clocks are policy, not locks.

---

## 7. Pascal GP100 ground truth (from NVIDIA's own datasheet)

Source: `https://images.nvidia.com/content/tesla/pdf/nvidia-tesla-p100-PCIe-datasheet.pdf` (Oct 2016). Quoted values:

| Spec | Tesla P100 PCIe |
|---|---|
| CUDA cores | **3584** (56 SM × 64) |
| Double precision | **4.7 TFLOPS** |
| Single precision | **9.3 TFLOPS** |
| Half precision | 18.7 TFLOPS |
| Memory | **16 GB HBM2 @ 732 GB/s** *or* **12 GB HBM2 @ 549 GB/s** |
| System interface | **PCIe Gen3** |
| TDP | 250 W |
| ECC | **Yes** |

Three consequences that reshape the whole transferability question:

1. **FP64 is at architectural rate.** 4.7/9.3 = **0.505**, i.e. Pascal's 1:2 FP64:FP32 — full rate. There is no FP64 cap to lift. The single most valuable CMP trick (FP64 15.5×, tensor 14.4×) is worth **exactly zero** on a P100.
2. **The 12 GB part is missing a memory stack, not masking one.** 549/732 = **0.750** = 3 of 4 stacks. A 12 GB P100 cannot be "unlocked" to 16 GB — the HBM is not on the package. This is the Radeon-9500 lesson, with an NVIDIA datasheet behind it.
3. **PCIe is already Gen3 ×16.** The CMP Gen1→Gen2/Gen3 axis is moot. What *is* worth checking on a GP100 mining part is whether it was strapped down to ×4/×1 with depopulated AC-coupling caps — the CMP 170HX pattern (caps depopulated; ×16 restored by soldering 24 caps) and the CMP 100-210 pattern (IFR byte `0x214` forces `LINK_SPECIFIER` to `00_00`; one byte `0x42 → 0x02` neutralises it, but the caps are still absent).

Also note the GP100 CMP part: `pci.ids` lists **`15c2  GP100 [CMP 100-100]`**. No datasheet, teardown, VBIOS dump, or unlock attempt could be found for it — **NOT FOUND**. It is the only CMP SKU that shares the project's silicon, and it is undocumented.

---

## 8. Ranked transferability to GP100

Ordered by *expected value per unit of risk*, not by how famous the technique is.

| Rank | Mechanism | Historic proof | Verdict for GP100 | Why |
|---|---|---|---|---|
| **1** | **Devinit / VBIOS-write restriction** (CMP 100-210 pattern) | GV100 card whose "restrictions" were 5 devinit writes, not fuses; found by diffing against the stock V100 ROM | **TRANSFERABLE — test first, read-only** | Cheapest, zero-risk first move: dump the GP100 VBIOS, diff devinit records against a stock P100/Quadro GP100 ROM. If the part is a re-badged P100 capped in devinit, the cap is *visible as bytes* before any write. Precedent is one architecture away (Volta) and Turing kept the same pre-Ampere fuse/PLM layout |
| **2** | **Device-ID / feature-table spoofing** (NVStrap, `vgpu_unlock`) | 20 years of GeForce→Quadro; `vgpu_unlock` explicitly supports **Pascal** | **TRANSFERABLE — proven on Pascal already** | Pure host-driver work, no silicon, no firmware. Works for *features the driver gates* (vGPU, TCC, ECC toggling, name/identity) and **cannot** raise a fused throughput cap. Lowest risk of anything in this table |
| **3** | **VBIOS crossflash** (GTX 465→470, plus `nvflashk` as delivery) | Works only when PCB/die marking already matches the bigger SKU; blue-PCB 465s never unlocked | **TRANSFERABLE WITH A HARD GATE** | Only sane if the board number / die marking / PCB match a P100 or Quadro GP100 exactly. Requires a full ROM backup and a recovery path (iGPU + CH341A-class programmer). High brick risk, and low payoff because P100 already has the features |
| **4** | **Rate-selector override via PLM** (SS0/SS1; CMP 40HX/50HX/90HX; RTX tensor unlock) | Multiple independent CMP repos; 100+ RTX user reports | **UNKNOWN, and probably worthless even if it works** | The technique needs (a) PLM escalation and (b) a rate-limited pipe. On GP100 (b) is absent: FP64/FP32 are already full rate. Worth one read-only check — does the part expose `SS0`-family selectors with a non-full value? — and nothing more |
| **5** | **HS-firmware exploit (V67 canary / FWSECLIC unbounded copy)** | Pry (GA100) and duggasco (GV100) — both single-card; **explicitly does not port from Volta to Ampere because Ampere PreOS is not heavy-secure** | **UNKNOWN — and the known failure mode is exactly GP100's generation gap** | Two hard preconditions, both untested on Pascal: is the PreOS/FWSECLIC image **plaintext** (the `1d84` GV100 branch ships it AES-encrypted, and then "undetermined" is the honest answer), and does PreOS run in **heavy secure** with `IMEMSecBase != 0`? Both are answerable offline from a VBIOS dump. Until answered, treat as blocked |
| **6** | **Masked execution units** (NV40 / 6800LE) | 57 % full success, 85 % partial, with a documented pre-check (`SW units mask`) | **BLOCKED** | A P100 is a **full 56-SM GP100** — there is no bigger SKU to unlock to and no harvested SMs to recover. The NV40 trick also required the mask to be copied into a *writable* register; nothing suggests that on Pascal |
| **7** | **PCIe lane/width restoration** | 170HX ×16 restored by soldering 24 caps (worked); 50HX ×16 attempted by soldering (**failed**) | **BLOCKED (physical)** | Depends on the individual board's pads, cap values and per-lane receiver detection. Not a technique, a rework. On a P100 the link is already Gen3 ×16 unless a mining SKU strapped it down — in which case inspect for empty cap pads before believing any software claim |
| **8** | **Memory capacity unlock** | 170HX 10→80 GB (with 2,796 errors at stock refresh — a QC bin, not pure marketing); 50HX 10→20 GB | **BLOCKED on a 12 GB P100** | 549/732 GB/s = 3 of 4 stacks. The silicon is absent. On a 16 GB P100 there is nothing to gain. The only capacity story that *did* work (4090 48 GB) was a PCB rework |
| **9** | **Clock/power policy** (`nvidia-smi -pl`, app clocks, P-state) | Trivially available everywhere | **TRANSFERABLE but not an unlock** | Include for completeness: on a 250 W P100 this is the only lever that changes performance without touching firmware, and it is fully reversible |

### The one-line answer for the parent task

On GP100 the *interesting* surface is **not** the four axes that made CMP cards famous (FP64 rate, tensor rate, capacity, PCIe gen). P100 already has full-rate FP64, no tensor cores, a memory population that matches its bandwidth, and Gen3 ×16. What is left is **(1)** whether a given GP100 part is a re-badged/strapped P100 whose caps are devinit writes, and **(2)** whether Pascal's PreOS is heavy-secure and unencrypted — both answerable **offline from a VBIOS dump**, which is where the next experiment should go.

---

## 9. Sources index

| ID | URL | Grade |
|---|---|---|
| H1 | https://radeon.ru/rivatuner/readme/ | A (author documentation, mechanism) |
| H2 | https://forums.guru3d.com/threads/rt-rc15-2-softmod.108905/ (poll + pages 2, 11, 22) | B (per-card reports, large n) |
| H3 | https://forums.anandtech.com/threads/unlocking-geforce-6800-from-12-pipes-to-16-pipes-yes-or-no.1664529/ | B |
| H4 | https://framebuffer.io/project/project-6800le-x800se | B (single worked example w/ artifacts) |
| H5 | https://altechnative.net/virtualized-gaming-nvidia-cards-part-3-how-to-modify-2xx-4xx-series-geforce-into-a-quadro/ | A (byte-level strap procedure) |
| H6 | https://www.guru3d.com/download/softquadro/ | C |
| H7 | https://github.com/DualCoder/vgpu_unlock | A |
| H8 | https://www.techpowerup.com/forums/threads/how-to-unlock-gtx-465-and-upgrade-to-gtx-470.124447/ | B |
| H9 | https://hardforum.com/threads/465-to-470-unlock-report.1534734/ | B |
| H10 | https://www.techpowerup.com/312631/nvidia-bios-signature-lock-broken-… | C (press) + https://github.com/B47741/nvflash (A, tool) |
| H11 | https://github.com/Zagitta/gpu-unlock | B+ |
| H12 | https://github.com/impacifist/Windows-GPU-UNLOCK | B (independent port) |
| H13 | https://www.overclockers.com/forums/threads/how-to-change-a-radeon-9500-to-be-a-radeon-9700.154682/ | B |
| H14 | https://www.tomshardware.com/pc-components/gpus/nvidia-gaming-gpus-modded-with-2x-vram-for-ai-workloads | C |
| H15 | https://images.nvidia.com/content/tesla/pdf/nvidia-tesla-p100-PCIe-datasheet.pdf | A (vendor datasheet) |
| H16 | https://pci-ids.ucw.cz/v2.2/pci.ids | A (ID ground truth) |

**Could not verify:** GeForce→Tesla / Tesla→Quadro strap conversions with measured before/after; any GP100 `CMP 100-100` documentation; whether Pascal PreOS runs heavy-secure; whether Pascal FWSECLIC ships plaintext. The last two are the decisive unknowns.
