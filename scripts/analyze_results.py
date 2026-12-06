#!/usr/bin/env python3
"""project-gp100 :: rebuild the report tables from benchmark JSON.

Reads every benchmarks/results/bench*.json produced by scripts/bench.cu and prints a
comparison table plus the effective-SM derivation that decides the central question:

    effective_SMs = achieved_ops_per_sec / (ops_per_SM_per_cycle * calibrated_SM_clock)

For FP64 the architectural ceiling is 64 FLOP/SM/cycle on GP100; if the measured value
implies more than the driver-reported SM count, extra SMs are contributing. It never does.

Usage: python3 analyze_results.py [results_dir]
"""
import glob
import json
import os
import sys

CEILING = {  # ops per SM per clock cycle, GP100
    "fp32_fma": 128.0,
    "fp64_fma": 64.0,
    "fp16x2_fma": 256.0,
    "int32_imad": 64.0,   # model only; see research/instruction_set.md
}
ORDER = ["fp32_fma", "fp64_fma", "fp16x2_fma", "int32_imad"]


def load(results_dir):
    runs = {}
    for path in sorted(glob.glob(os.path.join(results_dir, "bench*.json"))):
        try:
            with open(path) as f:
                runs[os.path.basename(path)] = json.load(f)
        except Exception as exc:  # noqa: BLE001
            print(f"skip {path}: {exc}")
    return runs


def main():
    results_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "benchmarks", "results")
    runs = load(results_dir)
    if not runs:
        print(f"no bench*.json in {results_dir}")
        return 1

    first = next(iter(runs.values()))
    dev = first.get("device", {})
    sms = dev.get("sm_count")
    print(f"device        : {dev.get('name')}  CC {dev.get('cc')}  SMs {sms}  "
          f"L2 {dev.get('l2')} B  regs/SM {dev.get('regs_per_sm')}")
    print(f"clock (nominal): {dev.get('nominal_clock_khz')} kHz   memory bus "
          f"{dev.get('mem_bus_bits')} bit @ {dev.get('mem_clock_khz')} kHz")
    print()

    # ---- per-run arithmetic table -------------------------------------
    hdr = f"{'run':<12}" + "".join(f"{k:>22}" for k in ORDER)
    print(hdr)
    print("-" * len(hdr))
    for name, data in runs.items():
        row = f"{name:<12}"
        for key in ORDER:
            val = data.get(key, {})
            gops = val.get("gops")
            row += f"{(f'{gops:,.1f} G/s' if gops else '-'):>22}"
        print(row)
    print()

    # ---- effective SM derivation for each run -------------------------
    print("effective SM count (achieved / (ceiling x calibrated clock))")
    print(f"{'run':<12}{'smclock MHz':>12}{'fp64 eff SM':>13}{'fp64 % of 56-SM':>17}"
          f"{'fp32 eff SM':>13}{'fp16 eff SM':>13}")
    print("-" * 80)
    verdicts = []
    for name, data in runs.items():
        hz = data.get("sm_clock_calibrated_hz")
        if not hz:
            continue
        cells, eff = [], {}
        for key in ("fp64_fma", "fp32_fma", "fp16x2_fma"):
            ops = data.get(key, {}).get("ops_per_sec")
            e = (ops / (CEILING[key] * hz)) if ops else None
            eff[key] = e
            cells.append(e)
        pct = (100.0 * cells[0] / sms) if (cells[0] and sms) else None
        verdicts.append(cells[0])
        print(f"{name:<12}{hz/1e6:>12.1f}{(cells[0] or 0):>13.2f}{(pct or 0):>17.1f}"
              f"{(cells[1] or 0):>13.2f}{(cells[2] or 0):>13.2f}")
    print()
    if verdicts and sms:
        best = max(verdicts)
        print(f"highest effective SM count across all runs: {best:.2f} (driver reports {sms})")
        if best <= sms * 1.02:
            print("VERDICT: no evidence of additional active SMs "
                  "(would need >%.2f to indicate 4 extra)" % (sms * 1.07))
        else:
            print("VERDICT: measurement exceeds the reported SM count — investigate")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
