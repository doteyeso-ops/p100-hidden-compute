# Executive summary

**Mission:** determine whether this Tesla P100 (GP100) contains usable compute beyond its
official configuration, and what would be required to unlock or exploit it.

**Verdict: no hidden compute is reachable on this card, and the reason is now measured rather
than argued.** The four missing SMs are real (60-SM die, 56-SM product), they are not scheduled
(the hardware stops at 56 blocks), and they contribute no throughput (FP64 sits at 99.9 % of the
56-SM architectural ceiling — four more SMs would have shown 107 %). There is also no artificial
rate limiter: FP64 is 0.547 of FP32 and FP16 is 1.998 × FP32, i.e. the datasheet ratios, at full
boost with 157 W of a 250 W envelope.

Three results carry the conclusion, and each is independent of the others:

1. **Wave-quantisation staircase.** With one block forced per SM (40 KiB smem, occupancy verified
   = 1), wall time is flat from 49 → 56 blocks (22.58 ms) and exactly doubles from 57 blocks
   (45.16 ms). The scheduler runs 56 SMs. A 60-SM card steps at 61.
2. **FP64 ceiling.** 4 758.2 GFLOP/s against a hard ceiling of `56 × 64 FLOP/cycle × 1328.8 MHz`
   = 4 764.1 → **99.9 %**, effective SMs **55.95**.
3. **Three interfaces agree.** CUDA reports 56 SMs, NVML reports 3 584 cores, the hardware
   scheduler places 56 blocks. A driver-only cover story would need all three to lie coherently.

**Where the effort actually pays:** the card runs local inference at ~28 % of its memory
bandwidth ceiling (40.8 tok/s for 7B Q4 versus ~147 tok/s theoretical). A naive Q4 GEMV of mine
managed 73 GB/s of 605. That gap — 3.5× — is kernel efficiency, it needs no hardware change, and
it dwarfs the 7.14 % that four phantom SMs would have represented even if they existed.

**One genuine product-configuration finding:** the card is in **graphics mode** (BAR1 256 MiB
instead of 16 GiB). That is why it POSTs in this T3600 at all, and it is the only exposed
configuration knob P100 has. It trades host-mapped aperture, not compute.

**Negative results worth keeping:** no tensor cores, no DP4A (`__dp4a` does not compile for
`sm_60`; it is an `sm_61` feature), no hidden VRAM (16 384 MiB = 4 × 4 GiB, 115 MiB reserved),
no VBIOS field that expresses an SM count, and no documented Pascal soft-override for unit
enablement (that primitive exists on GA100, not here).
