# Next steps

## If the goal is "more compute" — stop here

The silicon question is closed for this card: 56 SMs scheduled, 99.9 % of the 56-SM FP64
ceiling, no rate limiter, no BIOS field, no documented Pascal soft-override. Any further
"unlock" work on GP100 would be speculative fuse writing with no recovery path, which is why it
is documented as a *non*-recommendation rather than queued.

## If the goal is "more useful local AI performance" — three concrete moves

1. **Decode-path kernel work (biggest, zero risk).** Close the 28 % → 60 %+ memory-efficiency
   gap: warp-per-row Q4/Q5 GEMV with 128-bit vector loads and `half2` dots; verify with
   `nvidia-smi dmon` that SM clock stays at 1328 and power stays under 250 W. Target ≥300 GB/s
   streaming per token. Proposed experiment #4.
2. **Keep the card in graphics mode.** It is required for this T3600 to POST. Do not "restore"
   compute mode without a donor host, and note that 256 MiB BAR1 is the current constraint on
   any host-mapped buffer scheme.
3. **Second card = second replica.** Two P100s double throughput only for independent models or
   independent request streams; Gen3 ×8 and no NVLink make tensor parallelism a losing trade.

## If the goal is "prove the mechanism anyway" — read-only, one maintenance window

Run proposed experiment #1: read `0x022430`, `0x022434`, `0x409604`, `0x502608+i*0x8000`,
`0x021c1c`, `0x021c38+i*4` under nouveau (`nvapeek`), with ComfyUI stopped. That converts the
fuse-disablement *claim* (currently CLAIMED from research tooling, not CONFIRMED for GP100) into
a measurement of how many TPCs the mask kills. It still cannot prove the units are functional,
because proving that needs writes.

## Hygiene

- `benchmarks/results/*` are the raw artefacts; re-running `scripts/analyze_results.py` rebuilds
  every table in this report from the JSON.
- Any future measurement on this host should record: SM clock, power, temp, throttle reasons,
  ECC state, BAR1 size, and which model/ComfyUI process holds VRAM — all five have already
  changed the interpretation of a result once in this project.
