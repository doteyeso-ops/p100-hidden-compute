<img src="banner.png" width="100%" alt="56 of 60 SMs schedulable; inference at 28% of the HBM2 bandwidth ceiling">

# The P100 has 60 SMs. You can schedule 56.

**A measured investigation of hidden compute on a Tesla P100 (GP100, Pascal) — and why the
interesting headroom isn't the missing SMs.**

Ran on the live card: register reads, a wave-quantisation probe, an FP64 ceiling test, and an
inference shape sweep. Nothing was flashed, no fuse written, no driver replaced.

## Verdict

The die has **60 SMs**, the product schedules **56**, and the missing four are neither scheduled nor
contributing — FP64 runs at **99.9%** of the 56-SM architectural ceiling. There is no rate limiter,
no hidden VRAM, no tensor or DP4A hardware, and no VBIOS field that changes any of it.

**The real headroom is memory efficiency.** Inference on this card runs at roughly **28% of the HBM2
bandwidth ceiling**. Recovering that is a **3.5×** opportunity, against the **7.1%** that four phantom
SMs would have been worth if they had existed and could be unlocked.

## The three decisive measurements

| # | Measurement | Result |
|---|---|---|
| 1 | Wave-quantisation staircase — one block forced per SM | time flat to **K=56** (22.58 ms), exactly **2× at K=57** (45.16 ms) → 56 SMs schedulable |
| 2 | FP64 FMA vs architectural ceiling | **4,758.2** of 4,764.1 GFLOP/s = **99.9%**, 55.95 effective SMs |
| 3 | API cross-check | CUDA 56 SMs · NVML 3,584 cores · scheduler 56 |

Measurement 1 is the one that settles it. If a 57th SM existed, a 57-block grid would still fit in
one wave. It doesn't — it takes exactly two, every time, at every size above 56.

```
largest grid that still fits in ONE wave: 56 blocks
=> scheduler-visible SM count = 56 (driver reports 56)
```

## Why this matters now

When I started, a used P100 16GB was about **$80**. That was the point: a 16 GB HBM2 card for the
price of a bad consumer GPU, and a path to putting real models in front of people who couldn't buy an
A100. That window is closed — as of December 2026 they sell for about **$210** (most $204–$226), with
a median asking price of **$279** and new listings at $310.

So the question changed. It isn't "what is the cheapest card I can start on" any more. It's **"how
much can I get out of the hardware I already own"** — and that answer is a kernel question, not a
hardware-unlock question. Four unreachable SMs are worth 7.1%. Sitting at 28% of memory bandwidth is
worth 3.5×.

That finding is what the follow-on work acts on:
[`qwen4-p100`](https://github.com/doteyeso-ops/qwen4-p100) runs a 35B-parameter model on this card at
34 tok/s, and [`legacy-fastpath`](https://github.com/doteyeso-ops/legacy-fastpath) is the sm_60 kernel
work that came out of it.

## What this is not

To save you the time I spent:

- **No hidden VRAM.** The full 16 GB is exposed; there is no masked partition.
- **No tensor cores, no DP4A.** GP100 predates both. FP16 runs at 2× FP32 through plain FMA pairs,
  which is why the fp16 path helps and why every modern quant trick has to be rewritten for this chip.
- **No unlockable fuses.** The TPC-disable state is factory-set and read-only from software; I checked
  the PFUSE window and the nouveau/envytools register descriptions against the actual read path.
- **No rate limiter.** FP64 at 99.9% of ceiling means the card is not being held back by firmware.

## Reproduce

On the GPU host (Ubuntu 24.04, driver 580, **CUDA 12.0** — CUDA 13 dropped `sm_60`, so do not upgrade
the toolkit for this card). No Python packages required; every script is stdlib.

```bash
python3 scripts/discover_gpu.py hardware/inventory.json      # read-only inventory
python3 scripts/nvml_probe.py hardware/nvml_probe.json       # NVML capability dump

nvcc -O3 -arch=sm_60 benchmarks/bench.cu -o benchmarks/bench -lcublas
./benchmarks/bench --json benchmarks/results/bench.json      # ~90 s

nvcc -O3 -arch=sm_60 benchmarks/smcount_probe.cu -o benchmarks/smcount_probe
./benchmarks/smcount_probe                                   # ~2 min, the SM-count proof

nvcc -O3 -arch=sm_60 benchmarks/inference_shapes.cu -o benchmarks/inference_shapes -lcublas
./benchmarks/inference_shapes

python3 scripts/analyze_results.py                           # rebuilds the tables from JSON
```

## Safety rules observed

No firmware flash, no fuse write, no MMIO write, no driver replacement, no power or thermal limit
change. Every test was bounded and telemetry-monitored; no Xid errors occurred. Anything risky is
written up in `experiments/proposed_experiments.md` and was **left unexecuted** — including the
experiments that would have required writing to the card.

## Provenance and honesty

Register-level claims in `research/disabled_sms.md` were checked against the actual source before use:
nouveau at `b320789d6883cc00ac78ce83bccbfe7ed58afcf0` and envytools at
`f102b82381f3f11cee113d16374c87091db039d9`. Those trees are **not vendored here** — pin the commits
above if you want to follow the read path yourself.

Claims that could not be verified are labelled `CLAIMED` or `UNKNOWN` in the source docs, never
presented as measurements. The report's limits section says what a genuine unlock would have required
and why GP100 does not have the hardware for it.

## Tree

```
p100-hidden-compute/
├── README.md · FINAL_REPORT.md · PROGRESS.md
├── research/      architecture, disabled_sms (register-level), firmware, driver analysis,
│                  instruction set, memory configuration, historical unlocks, sources
├── hardware/      inventory.json, nvml_probe.json, vbios_analysis.json, topology, fuses
├── benchmarks/    bench.cu, smcount_probe.cu, inference_shapes.cu + results/ (JSON, logs, telemetry)
├── experiments/   hypotheses, executed_tests, results, proposed_experiments
├── scripts/       discover_gpu, nvml_probe, analyze_vbios, benchmark_runner, analyze_results
└── reports/       executive_summary, hardware_findings, software_restrictions, performance_findings
```

Start with [`reports/executive_summary.md`](reports/executive_summary.md), then
[`FINAL_REPORT.md`](FINAL_REPORT.md).

## License

MIT — see [LICENSE](LICENSE). The upstream sources referenced in `research/sources.md` keep their own
licenses (nouveau: GPL-2.0, envytools: MIT) and are not redistributed here.
