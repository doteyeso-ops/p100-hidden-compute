# FP32 benchmarks
Kernel: `scripts/bench.cu::k_fma_f32` (8 independent FMA chains, 448 blocks x 1024 threads).
Results: `../results/bench4.log` -> 8 699.9 GFLOP/s = 91.3 % of the 56-SM ceiling
(9 528 GFLOP/s at 1328.8 MHz). Ordinary dependency/issue shortfall, not a limiter.
