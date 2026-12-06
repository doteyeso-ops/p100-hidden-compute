# Sources

Consolidated index. Every source here was actually retrieved during this project; anything that
could not be opened is listed at the bottom as NOT FOUND rather than cited.

## Vendor documentation

| Source | URL | What it proves |
|---|---|---|
| GP100 whitepaper (WP-08019-001_v01.1) | https://images.nvidia.com/content/pdf/tesla/whitepaper/pascal-architecture-whitepaper.pdf | full die = 60 SMs, 6 GPCs, 30 TPCs, 64 FP32 + 32 FP64 lanes/SM, HBM2 4096-bit; FP16 at 2× FP32; no tensor cores |
| Tesla P100 PCIe datasheet | https://www.nvidia.com/content/dam/en-zz/Solutions/Data-Center/tesla-p100/pdf/nvidia-tesla-p100-PCIe-datasheet.pdf | 3 584 cores, 9.3 TFLOPS FP32, 4.7 FP64, 18.7 FP16, 732 GB/s, 250 W, CC 6.0 — the baseline all measurements were checked against |
| P100 product brief (BAR1 table) | https://www.nvidia.com/content/dam/en-zz/Solutions/Data-Center/tesla-product-literature/NV-tesla-p100-pcie-PB-08248-001-v01.pdf | BAR1 = 16 GB compute mode / 256 MB graphics mode |
| Quadro GP100 datasheet (PNY) | https://www.pny.com/file%20library/company/support/product%20brochures/nvidia%20quadro/english/pny-nvidia-quadro-gp100-datasheet-mixed-mode-computation.pdf | a second GP100 SKU, also 3 584 cores — no 60-SM product exists |
| `pci.ids` | https://pci-ids.ucw.cz/v2.2/pci.ids | `10de:15f8` Tesla P100 PCIe 16GB; `15c2` listed as "GP100 [CMP 100-100]" (a GP100-die mining SKU with no other documentation anywhere) |
| NVIDIA CMP product page | https://www.nvidia.com/en-us/cmp/ | CMP product framing (used only for card identification) |
| Digest of NVIDIA GPU UNLOCK work (RTAS'23) | https://www.cs.unc.edu/~jbakita/rtas23.pdf | independent academic statement that the P100 "SM mask" is effectively a TPC mask |

## Open source drivers / register databases (primary technical evidence)

| Source | Pin | What it proves |
|---|---|---|
| nouveau kernel driver | `gitlab.freedesktop.org/drm/nouveau` master, HEAD `b320789d6883cc00ac78ce83bccbfe7ed58afcf0` (Linux 6.17-rc4, 2025-08-31). Raw: .../nvkm/engine/device/base.c, .../nvkm/engine/gr/gf100.c, .../nvkm/engine/gr/gp100.c | chipset decode from PMC `0x000000` (case `0x130` = GP100); live GPC/TPC counts from `0x409604` and `0x502608 + gpc*0x8000`; masks written to GR are derived *from* those reads; `nvkm_fuse_read` never touches a TPC-disable fuse |
| envytools register DB + docs | `github.com/envytools/envytools` master, HEAD `f102b82381f3f11cee113d16374c87091db039d9`; docs at `envytools.readthedocs.io/en/latest` (e.g. `/hw/bus/pfuse.html`) | PFUSE window `0x021000` (+`0x100` array); `0x022430`/`0x022434` design GPC/TPC counts; `0x022400` bit 11 fuse-readout enable; CTXCTL `0x604`/`0x608` unit counts; fuses described as factory-set and not software-overridable |
| nvdebug (UNC) | `github.com/gohar94/nvdebug` master (`nvdebug.h`, `nvdebug_device_info_procfs.c`) | pre-Ampere fuse candidates: `0x021c1c` GPC disable mask, `0x021c38 + gpc*4` TPC disable mask (CLAIMED for Pascal — not vendor-documented) |
| NVIDIA open-gpu-kernel-modules | `github.com/NVIDIA/open-gpu-kernel-modules` main, `src/common/inc/swref/published/ampere/ga100/dev_fuse.h` | confirms the fuse-override ("shadow") model exists on GA100 — and that Pascal has no published equivalent |

Local copies of the fetched trees: `research/src/nouveau-master/`, `research/src/envytools-master/`,
`research/src/*.c`, `research/src/nv*.h`.

## Unlock research (primary claims; graded in the files)

| Source | What it claims | Grade |
|---|---|---|
| Jon Pry, *A Canary in the Crypto Mine*, Zenodo **10.5281/zenodo.20916112** (Jun 2026) | GA100 HS-firmware exploit → PL0 fuse-override writes; CMP 170HX 10→80 GB, FP32 393→12 233 Gflop/s, Gen1→Gen2 | B (single author, no independent reproduction; FP64 absolute figure does not reconcile with the SM/clock it implies) |
| arXiv **2505.03782** (2025) | >15× FP32 on a stock 170HX by avoiding the rate-limited FMA pipe — i.e. compiler/kernel, not fuse | B |
| `github.com/duggasco/CMP100-210` | GV100 restrictions are **VBIOS devinit writes** (`0x409664 ← 0x999`, `0x088610 ← 0`), FP64 0.443→6.876 TF, tensor 7.097→102.08 | A− (logs + reproduction notes; also publishes the negative result on GA100) |
| `github.com/amoghmunikote/cmpunlocker`, `github.com/Cyridd/cmpunlocker` | patched `nvidia-open` modules for 170HX; capacity/PCIe/ECC claims | B (single maintainer, screenshots) |
| `github.com/Zagitta/gpu-unlock` | pre-driver module writes SS0/SS1 rate selectors, FLR before `nvidia` binds → 4090 165→329 TFLOPS BF16 | B (Ampere "100+ reports"; Ada/Turing experimental) |
| `github.com/xrip/cmp50hx-unlock` | CMP 50HX compute unlock to 13.5 TFLOPS FP32 | B |
| `github.com/DualCoder/vgpu_unlock` | host-driver ioctl faking of PCI ID — proven on Pascal, cannot raise a fused cap | A− |
| RivaTuner NV40 docs (`radeon.ru/rivatuner/readme/`) | 6800LE pipe unlock via *writable* strapping-derived mask; 57 % full success | A− (historic reference case) |
| `techpowerup.com/forums/threads/how-to-unlock-gtx-465-and-upgrade-to-gtx-470.124447/`, `hardforum.com/threads/465-to-470-unlock-report.1534734/` | GTX 465→470 unlock reports | B |
| `overclockers.com/forums/threads/how-to-change-a-radeon-9500-to-be-a-radeon-9700.154682/`, `philscomputerlab.com/radeon-9500-to-9700-softmod.html` | Radeon 9500→9700 (contrast: mask disabled by resistor, reversible) | B |
| `techpowerup.com/312631/...` (nvflashk / BIOS signature lock) | VBIOS signing broken, crossflash tooling | C |
| `altechnative.net/.../how-to-modify-2xx-4xx-series-geforce-into-a-quadro/`, `guru3d.com/download/softquadro/` | GeForce→Quadro softstrap history | C |
| `forums.developer.nvidia.com/t/p100-not-showing-up-in-nvidia-smi/49554` | the `--gpumode graphics` route that made this T3600 boot (already executed in a prior session and verified) | B |
| `winraid.level1techs.com/t/quadro-gp100-vbios/102526` | Quadro GP100 VBIOS request — not a recipe | C |

## NOT FOUND / not usable

- TechPowerUp GPU-spec pages for CMP 170HX / 100-210 / 90HX / 50HX / 30HX — bot-walled, served a
  decoy page; only the ASUS CMP 40HX page text was retrievable.
- "74 SMs", "732–1 100 GB/s after unlock", "$250–800" figures from `docs.tokios.com`,
  `bytwork.com`, `cmp.wiki` — contradicted by the primary sources, treated as fabricated and not
  used.
- GeForce→Tesla / Tesla→Quadro strap conversions with measured numbers — no primary source found.
- GP100 engineering-sample SM count — the only lead (HardForum "Quadro GP100 ES") returned 403.
- NVIDIA Pascal register headers — not published (open kernel modules start at Turing).
