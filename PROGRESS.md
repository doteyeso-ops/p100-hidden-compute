# PROJECT GP100 — progress / resume state

**Current phase:** 8 of 8 — COMPLETE (report written, all artefacts collected)
**Last update:** 2026-11-11 (~23:00 CST) — session 1
**Host:** `ubuntu-ai` = 10.0.0.7, Ubuntu 24.04.4, kernel 7.0.0-38, Dell Precision T3600
(E5-1650, 32 GiB), GPU at `0000:03:00.0`, driver 580.178.04, CUDA 12.0 toolchain (`/usr/bin/nvcc`)
**Mirror:** `C:\Users\Laptop\Desktop\Projects\project-gp100` (laptop) ↔ `~/project-gp100` (GPU host)

---

## Headline state (do not re-derive)

| Question | Answer | Evidence |
|---|---|---|
| Driver-reported SMs | 56 | `cudaDeviceProp`, `nvmlDeviceGetNumGpuCores` = 3584 cores |
| **Fuse masks (read from silicon)** | GPC0 `0x1`, GPC5 `0x8` → 2 TPC = 4 SMs; GPC mask `0`; design 6×5 = 60 | `hardware/fuse_read.md`, `benchmarks/results/mmio_peek.log` |
| **Scheduler-visible SMs (measured)** | **56** | wave-quantisation staircase steps at K=57 blocks (`scripts/smcount_probe.cu`) |
| **Extra SMs contributing compute?** | **No** | FP64 = 4 758 GFLOP/s = 99.9 % of the 56-SM architectural ceiling |
| Pipe-specific limiter (170HX mechanism)? | **No** | E11: FADD 4.477 / FMUL 4.478 / FFMA 4.350 G instr/s |
| Kernel concurrency | **Full overlap (1.99×)** | E12: two 28-block streams 3.87 ms vs 7.72 ms serial |
| Q4 decode ceiling (hand-written kernel) | **212 GB/s** (bit-exact); 337 GB/s without dequant | E14; shipped stack ≈192 GB/s = 91 % of it → only 10–15 % left |
| Artificial FP64/FP16 limit? | No | FP64/FP32 = 0.547 (spec 0.5); FP16/FP32 = 2.00 (spec 2.0) |
| Tensor cores / DP4A | Absent | `wmma` and `__dp4a` fail to compile for `sm_60` |
| Card mode | **graphics mode** (BAR1 = 256 MiB, not 16 GiB) | `lspci` Region 1 = 256 MiB |
| PCIe | Gen3 **x8** of x16 | NVML + `lspci`; measured 6.0/6.5 GB/s |
| ECC | Disabled | NVML/`nvidia-smi` |
| Power | 250 W default = max; 157 W peak observed; no throttle bits | NVML |
| SM clock | 1328 MHz (spec boost) under load, calibrated in-kernel | `bench` calibration |

## Done
- Phase 1 research: delegated + merged (`research/*.md`).
- Phase 2 enumeration: `hardware/inventory.json`, `hardware/nvml_probe.json`, `hardware/topology.md`.
- Phase 3 topology: `research/disabled_sms.md`, measured staircase probe.
- Phase 4 firmware/driver: `research/firmware.md` (VBIOS structural analysis + gpumode diff), `research/driver_analysis.md`.
- Phase 5/6 benchmarks: `benchmarks/results/bench{1,2,3}.*`, `inference1.log`, `smcount_probe.log`.

## Delivered
`FINAL_REPORT.md`, `README.md`, all 9 research files, 5 hardware files, 5 benchmark dirs + 8 result
files, 4 experiment files, 8 scripts (2 of them runnable end-to-end: `benchmark_runner.py` was
exercised against the card this session, `analyze_results.py` rebuilds the tables from JSON),
5 report files. Synced to `~/project-gp100` on the GPU host.

Session log worth keeping: bench3's JSON write is missing (its `.log` is intact); bench4 is the
same measurement with the corrected FP16 build and is the one used in the tables.

## Open / next (see `experiments/proposed_experiments.md`)
1. Compute-mode BAR1 re-test (needs a host that POSTs with 16 GiB BAR1 — the T3600 does not).
2. Multi-GPU: second P100, PCIe P2P is not available on this platform; check x8/x16 slot.
3. ECC-on bandwidth delta (config change → needs approval).
4. Q4 GEMV kernel optimisation (measured 72 GB/s vs 603 GB/s ceiling).
5. Larger-context inference measurement once a local GGUF model is present (Ollama's model
   blobs on this host point at a stale `C:\Users\admin\...` path; ComfyUI holds 7.1 GiB VRAM).

## Do-not-repeat warnings
- Do **not** re-run the T3600 MMIOH/UEFI patch (failed, rolled back; see
  `Desktop/T3600-P100-diagnostics/FLASH-STATE-READ-FIRST.md`).
- Do **not** re-apply `nvflash --gpumode` — already applied and verified; `--listgpumodes`
  reporting N/A is expected on this utility version.
- Do **not** unload the nvidia driver to try Nouveau register peeks while the user's
  ComfyUI pipeline is holding 7.1 GiB of VRAM.
- Registers quoted in research files come from source code we fetched; do not invent others.
