# Driver-stack analysis (read-only)

## The stack, layer by layer, with what was verified at each layer

```
application (ollama / comfyui / our kernels)
    ↓
CUDA runtime 12.0.140 (verified: `nvcc --version`, cubin .headerflags = EF_CUDA_SM60)
    ↓
CUDA driver API 13.x (verified: `p.cudaDriverGetVersion` = 13000)
    ↓
kernel module nvidia.ko 580.178.04 (verified: /lib/modules/7.0.0-38-generic/.../nvidia-580srv/nvidia.ko)
    ↓
GPU glue firmware (FECS/GPCCS microcode; NOT auditable here — see below)
    ↓
hardware scheduler (measured: 56 SMs, E1)
```

## Verified facts about each layer

| Layer | Evidence | What it means |
|---|---|---|
| Compiler | `cuobjdump -sass` shows `EF_CUDA_SM60` and real `DFMA`/`FFMA`/`HFMA2` | the code path is genuine sm_60 SASS, not a fallback |
| CUDA runtime/driver | driver API 13.0, runtime 12.0 | a 13.x driver running a 12.0 runtime is normal (minor-version compatibility) |
| Kernel module | `modinfo nvidia` → version 580.178.04, filename `nvidia-580srv/nvidia.ko` | proprietary blobs; **there is no open-source NVIDIA kernel module that covers Pascal** (NVIDIA's open modules start at Turing), so GP100 driver internals cannot be audited from source |
| Firmware | `/lib/firmware/nvidia/gp100/{acr,gr}` present (nouveau's signed firmware, unused while `nvidia` owns the device) | confirms GP100's glue firmware lives in signed blobs; no user-visible compute policy in them was found or readable |
| Presentation | CUDA `multiProcessorCount` = 56, NVML `numGpuCores` = 3584, scheduler = 56 | three independent interfaces agree (E9) |
| Policy switches | `Compute Mode = Default`, `GPU Operation Mode` not present on P100, no MIG, no vGPU | no per-process or per-workload compute policy is set |

## Is there a driver-imposed compute restriction on this card? — No, and the test is quantitative

A driver-side rate limiter would show up as one of these signatures; none is present:

| Signature a limiter would leave | Measured | Verdict |
|---|---|---|
| FP64 below the 1:2 architectural ratio | 0.547 (measured) vs 0.5 (spec) | no limiter |
| FP16 below 2× FP32 | 1.998× | no limiter |
| Throughput well below SM-count × pipe width × clock | FP64 = **99.9 %** of the 56-SM ceiling | no limiter; also no extra SMs |
| Clock pinned below boost with no throttle reason | 1328 MHz = max boost, `throttle_reasons = None`, 157 W of 250 W | no clock cap |
| Power limit reduced by SKU | 250 W default = 250 W max (min 125 W) | stock, unrestricted |
| Capability gated by device ID | identical limits to published P100 specs | no gate |

The *only* product-specific configuration found on this card is the **BAR1 aperture set by
`gpumode`** (256 MiB now; 16 GiB in compute mode) — a platform-compatibility trade, not a
compute restriction. It constrains host-mapped access, not kernels.

## Driver behaviour worth knowing for AI work

- **`concurrentKernels` = 1** in `cudaDeviceProp` is misleading on Pascal. Measured properly
  (two compute-bound 28-block kernels, 40 KiB smem, one block/SM: 7.72 ms serial vs **3.87 ms
  on two streams = 1.99×**) kernels overlap fully. The earlier "no benefit" result came from a
  bandwidth-bound pair, which *cannot* overlap — corrected here rather than left standing.
- **No unified-memory oversubscription.** `managedMemory = 1` (basic support) but Pascal has no
  page-faulting oversubscription; a 20 GB model cannot "spill" transparently. Any offload must
  be explicit (llama.cpp-style layer splitting), which is what the existing 40.8 tok/s setup does.
- **ECC is off.** Enabling it costs a small bandwidth/latency penalty and shrinks usable memory
  slightly; it was left untouched (config change needs approval, and nothing in this
  investigation depended on it).
- **`pci=realloc=on`** is on the kernel command line from the earlier POST work. It is what lets
  the 256 MiB aperture be placed; do not remove it without re-testing POST.

## What cannot be audited (and why the report does not claim otherwise)

- NVIDIA's Pascal kernel module is a binary blob: no source, no symbols for the topology read.
  The mechanism below is therefore established from **nouveau** (public source that implements
  the same register reads) plus the vendor whitepaper — see `research/disabled_sms.md`.
- Live register peeking (`nvapeek`, envytools) requires the device to be owned by `nouveau`, i.e.
  unloading the production driver while a user workload holds 7.1 GiB of VRAM. That was judged
  an unacceptable, non-reversible-in-place risk; it is listed as proposed experiment #5 with a
  proper rollback procedure.
