# FP16 benchmarks
Kernel: `scripts/bench.cu::k_fma_f16x2` (packed `__hfma2`, 4 FLOP/instruction) and
`scripts/inference_shapes.cu` (`cublasHgemm`).
Results: `../results/bench4.{json,log}` (17 396 GFLOP/s microbench, 1.998x FP32),
`../results/inference1.log` (HGEMM 16.77 TFLOPS).
Gotcha: constants must not round-trip to {1.0, 0.0} in binary16 or the compiler emits `HADD2`
instead of `HFMA2` and you end up measuring the packed-add pipe. Verify with `cuobjdump -sass`.
