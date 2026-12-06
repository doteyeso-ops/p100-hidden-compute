# Memory benchmarks
Kernels: `scripts/bench.cu` (`k_mem_read`, `k_mem_copy`, `k_l2_read`, `k_smem`).
Results: `../results/bench4.log` -> read 605 GB/s (82.7 % of the 732 GB/s spec), copy 513 GB/s,
L2 1 397 GB/s, shared 8 312 GB/s aggregate.
