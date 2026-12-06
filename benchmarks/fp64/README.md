# FP64 benchmarks  <-- the decisive one
Kernel: `scripts/bench.cu::k_fma_f64`.
Results: `../results/bench4.log` -> 4 758.2 GFLOP/s = **99.9 %** of the 56-SM architectural
ceiling (4 764.1 GFLOP/s). Effective SM count 55.95. Four extra SMs would have produced ~107 %;
they did not, in four separate runs.
