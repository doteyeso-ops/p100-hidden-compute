# Firmware / VBIOS analysis (offline, non-destructive)

Inputs: two dumps of **this** card's own VBIOS, taken with stock NVFlash 5.735 before and after
the vendor-supported `--gpumode graphics` change (both 276 992 bytes, SHA-256 recorded in
`Desktop/T3600-P100-diagnostics/card-side-research/actual-card-backup/MODE-CHANGE-STATE.md`).
Parser: `scripts/analyze_vbios.py` → `hardware/vbios_analysis.json`.

## What the image actually is

| Property | Value |
|---|---|
| Container | `NVGI`-wrapped NVFlash dump; ROM proper starts at file offset **0xAA1** |
| ROM size | 274 271 bytes |
| Version string | `Version 86.00.4D.00.01` |
| Board identity string | `GP100 PH400 SKU 201 HBM2 VGA BIOS`, `GP100 Board`, `gp100 found`, `Tesla P100-PCIE-16GB` |
| BIT (BIOS Init Table) | exactly **one**, at ROM offset **0x111** (`42 49 54 00 00 01 0C 06 11 46 32 01`) |
| NPDS pointer table | ROM offset **0xE824** |
| ASCII strings | 470 (board/version/BIT/NPDS related) |
| Largest DevInit opcode classes | 0x00 (1 285), 0x3F (819), 0x03 (306), 0x26 (275), 0x28 (228) |

So the P100 VBIOS is a conventional Pascal image: an x86/EFI option ROM plus a single BIT block
whose DevInit scripts program link training, memory timings, clock/voltage tables and the
board configuration records. **There is no field anywhere in it that encodes an SM or TPC or
GPC count** — nothing in the image can be edited to "turn on" execution units, because the ROM
never expresses that quantity in the first place.

## The one thing the ROM *does* control, measured

`nvflash --gpumode graphics` → compare as-shipped vs post-write dump:

| Metric | Value |
|---|---|
| Differing bytes | **18 813** |
| Differing runs | 213 |
| Where | **7 × 4 KiB pages, all inside file range `0x3A000–0x3FFF0`** |
| Rest of image | byte-identical |
| First changed bytes | `06 42 42 58 60 04 70 1E 20…` → `06 45 43 43 00 0E 70 00 B1…` (structured, offset-encoded board-config tokens, not code) |
| Effect on the card | BAR1 16 GiB → **256 MiB** (verified by `lspci`: Region 1 = 256 MiB @ `c0000000`) |

This is the direct evidence that **board configuration is firmware-resident and vendor-patchable**
— a ~20 KB configuration record, not a 2-byte fuse stub. It is also the *only* such knob P100
exposes, and it selects the memory aperture, not compute resources.

## What the VBIOS does *not* decide

- SM/TPC enablement: not present in the ROM (above), and the measured scheduler count is 56 with
  the current VBIOS. Nothing in this image can be edited to change it.
- Compute rates: FP64/FP16 rates are properties of the SM datapath. Measured at full
  architectural rate (E2, E4), so no ROM-side rate select is in play on this part (contrast:
  consumer GP102/104/106, where the rate select *is* the segmentation lever).
- ECC state: stored in InfoROM (H400.0201.00.08) / fuses, not in this image's BIT tables.

## Would flashing a different P100 VBIOS help?

No expected compute gain, and the risk is real (a wrong board's image can leave a headless
Tesla dead with no display to recover through). **Not executed.** If it were ever attempted, the
minimum bar is:

| Requirement | Status here |
|---|---|
| Verified full ROM backup of *this* card | ✅ two independent reads, identical SHA-256 |
| Same board part number (900-2H400-0100-030) and HBM population | must be verified per candidate image |
| Host that POSTs with the card | ✅ the T3600 does, in graphics mode only |
| Recovery path if the image is rejected | NVFlash `--protectoff`/recovery needs a POST; none established for a bricked card |
| Expected benefit | **none identified** — the field that would matter does not exist in the image |

**Risk classification: HIGH / benefit NONE. Do not attempt.**

## Where the SM count actually comes from (forward reference)

The GPU's *own* initialisation firmware (FECS/GPCCS microcode, loaded from the driver's signed
blobs — `/lib/firmware/nvidia/gp100/{acr,gr}` are the nouveau equivalents and were not used
here) plus the driver read the die's fuse/topology registers after reset. That is the mechanism
detailed with source-code citations in `research/disabled_sms.md`. The VBIOS is upstream of
none of it in the relevant respect.
