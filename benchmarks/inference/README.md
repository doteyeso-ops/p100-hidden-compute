# Inference-shaped benchmarks
Kernels: `scripts/inference_shapes.cu` (fp16 GEMV, Q4_0-style GEMV, HGEMM, block sweep).
Results: `../results/inference1.log` -> fp16 GEMV 279.6 GB/s streaming, Q4 GEMV 72.8 GB/s
(compute-bound on dequant: no DP4A on sm_60), HGEMM 16.77 TFLOPS.
Prior-session shipped-stack datapoint: 40.8 tok/s for Qwen2.5-7B Q4_K_M = ~28 % of the
bandwidth ceiling. See `reports/performance_findings.md`.
