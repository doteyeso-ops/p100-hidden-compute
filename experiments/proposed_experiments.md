# Proposed experiments (ranked by value ÷ (risk × cost))

None of these were executed. Each states what it would prove, and what would make it a
waste of time.

---

## 1. ~~Read the GP100 fuse block~~ — **DONE (E13): 2 TPC masked, GPC0 + GPC5, design 60 → live 56**

**Question:** are the 4 missing SMs disabled by *one* mask word, and is the mask
per-TPC (i.e. 2 SMs at a time) or finer? Does the live GR count (56) differ from the design
topology registers?

**Method:**
1. Schedule a maintenance window in which ComfyUI/Ollama are stopped (currently 7.1 GiB of VRAM
   in use by ComfyUI).
2. Boot a *second* kernel with `nouveau.modeset=1` (kernel parameter change, reversible), or use
   envytools' `nvapeek` under nouveau.
3. Read-only reads: `0x022430`, `0x022434` (design GPC/TPC), `0x409604`,
   `0x502608 + gpc*0x8000` (live counts), `0x021c1c`, `0x021c38 + i*4` (research-tool fuse
   offsets), `0x022400` bit 11 (fuse readout enable).
4. Compare: design vs live vs fuse mask. A mask that disables exactly 4 TPCs worth of SMs
   (or 2 TPCs × 2 SMs) confirms unit-granular yield/harvest disablement.

**Proves:** *which* layer holds the 56, and the granularity. **Cannot** prove the SMs are
functional — that needs a write, which is out of scope.
**Risk: MEDIUM** (driver swap; no writes). **Cost:** ~1 h. **Reproducibility:** high.
**Kill criterion:** if design registers read 56 too, the die is binned per-part and there is
nothing left to investigate.

---

## 2. ~~Compute-bound multi-stream overlap~~ — **DONE (E12): full 1.99× overlap**

**Question:** my only concurrency test was bandwidth-bound, so it could not show overlap.
**Method:** two `k_fma_f64` kernels (each sized to half the SMs) on two streams with per-stream
events; compare 1-stream-serial vs 2-stream wall time.
**Proves:** whether kernel-level concurrency exists at all on P100 (it affects inference
scheduling, not unlocking).
**Risk: NONE.** **Cost:** 15 min (edit `bench.cu`, add a `--concurrency` mode).

---

## 3. ECC-on cost measurement

**Question:** how much bandwidth/latency does ECC cost on HBM2 GP100 (affects whether ECC should
be on for a production inference box)?
**Method:** `nvidia-smi -e 1`, reboot (P100 requires it), re-run E6/E2, then `-e 0` and reboot
back. Full before/after with the same binaries.
**Proves:** a real operating-point choice, not an unlock.
**Risk: LOW-MEDIUM** (config change, requires two reboots; needs approval).
**Cost:** ~30 min wall clock.

---

## 4. Q4 GEMV kernel that is actually bandwidth-bound (biggest real speedup available)

**Question:** the shipped stack runs at ~28 % of the memory ceiling (40.8 tok/s vs ~147
theoretical for 7B Q4 at 605 GB/s). Where does the 3.5× go?
**Method:** (a) profile the per-token cost of a real GGUF model with `llama.cpp`'s
`llama-bench`/`nsys` if a model is present; (b) write a warp-per-row Q4 GEMV with
`__ldg`/128-bit loads and `half2` dot products, target ≥300 GB/s; (c) compare with cuBLAS
HGEMM prefill. My naive kernel is at 73 GB/s (12 %), so this has 4× headroom to close.
**Proves:** how much inference throughput is left on the table with *zero* hardware change.
**Risk: NONE.** **Cost:** 2–4 h. **Value: highest of the set** for the local-AI goal.

---

## 5. Pascal "FMA-avoidance" limiter test (cheap negative control, borrowed from the 170HX paper)

**Question:** the arXiv 2505.03782 result (>15× on a 170HX) works by routing work around a
*rate-limited FMA pipe*. P100 measures at 99.9 % of architectural FP64 rate, so nothing should
appear — but the test costs 20 minutes and closes the hypothesis class formally.
**Method:** re-run E2/E3 with (a) ADD-only chains, (b) MUL-only, (c) mixed FMA, (d) `IADD3`
instead of `IMAD`; compare per-pipe rates against the 128/64/64 FLOP-per-SM-cycle model.
**Proves:** absence of a pipe-specific cap on this SKU, or finds one.
**Risk: NONE.** **Cost:** 30 min.

---

## 6. Full-framebuffer allocation and page-integrity sweep

**Question:** is every one of the 16 384 MiB physically present and error-free? (Not answered
here because ComfyUI holds 7.1 GiB.)
**Method:** with the GPU idle, allocate in 256 MiB chunks until `cudaMalloc` fails, `memset`
each with a per-block pattern, read back, compare; log total allocatable.
**Proves:** capacity integrity; would expose a fused-off memory partition if one existed.
**Risk: LOW** (only with the GPU idle; watch for Xid).
**Cost:** 20 min.

---

## 7. Cross-check the GP100 die census against a Quadro GP100 or P100 SXM2

**Question:** do all GP100 SKUs really ship 56 SMs (uniform harvest), or does some part have 60?
**Method:** `cudaDeviceProp` + the staircase probe on a second GP100 card of a different SKU.
**Proves:** whether the disable is a die-level constant or SKU-dependent.
**Risk: NONE / cost = hardware access.** **Value:** confirms the "no 60-SM GP100 product" claim
empirically rather than from press material.

---

## Explicitly **not** proposed

- **VBIOS crossflash from another P100 board.** No SM-count field exists in the image
  (`research/firmware.md`), so the expected gain is zero and a bad image bricks a headless card.
- **Writing fuse-disable masks.** No documented GP100 mechanism, no recovery path, and the
  measured evidence says the units are not schedulable. This is where the 170HX/GA100 work
  differs: that card's overrides live in an always-on island that survives FLR, with a published
  firmware bug as the entry point. Pascal has no GSP-RM and no such published primitive.
- **`nvflash --gpumode compute`** on this T3600: already known to break POST on this host.
