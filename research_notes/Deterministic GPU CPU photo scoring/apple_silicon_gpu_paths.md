# Fastest exact / near-exact GPU inference paths for CLIP RN50 image encoder on Apple Silicon (M5 Pro)

Research date 2026-12-17. About 11 tool calls; coverage is partial. Many sources are preprints, forum posts or secondhand sites, flagged as such. No source found measures CLIP RN50 or ResNet-50 fp32 vs fp16 on M-series GPU through Core ML, MLX, MPSGraph or MPS. The user's own measurements (117 s CPU, 45 s NN fp16, 89 s MLProgram) are the only RN50-class numbers in hand.

## Core ML compute precision: what FLOAT16 vs FLOAT32 and compute units do on GPU vs ANE; mixed precision

### Takeaway
For ML Program models, tensor dtypes in the model are a floor: a float32-typed model runs fp32 on CPU and GPU and is barred from the ANE. A float16-typed model may still run higher precision depending on op/hardware. NeuralNetwork format runs fp16 on GPU and ANE. Selective fp32 is possible in coremltools through an op_selector on the fp16 compute-precision transform. Whether the GPU accumulates in fp32 for fp16 storage is not documented in anything I found, except an ORT option that implies it does by default.

### Cited Findings
- Neural networks: "The GPU and NE use float 16 precision, and the CPU uses float 32"; the only guaranteed fp32 path is CPUOnly — [coremltools typed execution](https://apple.github.io/coremltools/docs-guides/source/typed-execution.html)
- ML programs: "The runtime respects the explicit types as the minimum precision, and will not reduce the precision." A float16 model may still run at fp32 depending on hardware/software. A float32 model runs fp32 on CPU and GPU; only the ANE is barred — same source.
- On GPU for ML programs, "all of the ops supported on the GPU runtime are now equally supported in float 16 and float 32 precisions"; CPU has fp16 only for a few ops such as convolution — same source.
- coremltools ML programs default to float16 compute precision; override with the compute_precision parameter — [coremltools docs](https://apple.github.io/coremltools/docs-guides/source/new-conversion-options.html) (via search snippet)
- Selective fp32: use `compute_precision=ct.transform.FP16ComputePrecision(op_selector=fn)`, where fn takes a MIL op and returns a bool. True means cast that op to fp16, False keeps it fp32. Do not combine with other op-selection methods — [coremltools quantization pass source](https://apple.github.io/coremltools/_modules/coremltools/converters/mil/mil/passes/defs/quantization.html); [typed execution example](https://apple.github.io/coremltools/docs-guides/source/typed-execution-example.html)
- ORT CoreML EP exposes `AllowLowPrecisionAccumulationOnGPU` (default 0): "0: Use float32 data type to accumulate data. 1: Use low precision data(float16) to accumulate data." — [ORT CoreML EP docs](https://onnxruntime.ai/docs/execution-providers/CoreML-ExecutionProvider.html)
- ANE: datapath multiplies in fp16 end to end, accumulator is fp32-class; inputs are rounded to fp16 on entry. bf16/fp32 are accepted as type annotations but "the backend does not implement them" — [ane-guide](https://ane-guide.readthedocs.io/en/latest/part-1-machine/01-what-the-ane-is.html) (community doc, not Apple)
- Apple forum post warns of silent fp16 overflow (>65,504) in coremltools conversions affecting ANE inference — [Apple forums](https://developer.apple.com/forums/thread/831370) (user post, not verified)

### Inferences
- Your two measured paths map onto this: NN fp16 is fp16 on the GPU (max diff 0.0097); MLProgram at 1e-4 is consistent with fp32-typed compute on the GPU. That matches the docs, but I did not see the MLProgram model's dtype confirmed. ORT's MLProgram may emit fp32 or fp16 depending on its builder; check with `ProfileComputePlan=1`.
- The target ("fp16 speed, fp32-like accuracy") most plausibly lies in a coremltools-converted ML Program with fp16 storage and an op_selector that keeps only precision-critical ops (final projection, attention-pool, normalisation, the score head) in fp32. Not measured anywhere I found; it needs an experiment.
- ORT cannot take this path directly: the ORT CoreML EP builds its own Core ML model from the ONNX graph, so it has no per-op precision hook. Per-op control needs converting with coremltools (PyTorch to ML Program) and calling Core ML directly.

### Gaps
- No Apple document found stating whether the GPU accumulates in fp32 when operands are fp16 (the ORT flag implies fp32 accumulation is default but not what Core ML internally does).
- No primary source on how ORT's MLProgram builder chooses tensor dtypes (fp32 vs fp16).

## ORT CoreML EP provider options

### Takeaway
Only ModelFormat, MLComputeUnits and AllowLowPrecisionAccumulationOnGPU affect precision or hardware; the others affect speed, caching or diagnostics. No option exists for per-op precision.

### Cited Findings
All from [ORT CoreML EP docs](https://onnxruntime.ai/docs/execution-providers/CoreML-ExecutionProvider.html):
- ModelFormat: default NeuralNetwork; MLProgram needs macOS 12+ and supports more ops.
- MLComputeUnits: CPUOnly, CPUAndNeuralEngine, CPUAndGPU, ALL (default ALL).
- RequireStaticInputShapes: default 0; dynamic shapes "may negatively impact" performance; 1 means only static-shape nodes go to the EP. This matters for variable-size photos.
- EnableOnSubgraphs: control-flow subgraphs only; irrelevant for RN50.
- SpecializationStrategy: Default or FastPrediction (macOS 10.15+/iOS 18+); "can affect model loading time and prediction latency"; docs do not describe the values.
- ProfileComputePlan: 1 logs MLComputePlan, i.e. which device each op runs on and estimated cost. This is the right tool to see CPU fallbacks and graph breaks.
- AllowLowPrecisionAccumulationOnGPU: see above. Worth testing with the NN path (should be the same or faster) and with MLProgram.
- ModelCacheDirectory: caches the compiled model; no change tracking.
- Pow only supports fp32 inputs in both formats (docs op table).
- A secondhand blog claims the NeuralNetwork path implicitly converts to FP16 and MLProgram keeps FP32 — [fooqux](https://fooqux.com/article/1454) (unverified; consistent with Apple's typed-execution doc and with your measurements).
- A recent ORT commit text says op-builder fixes removed graph breaks, implying fragmentation can cause slowdowns — [semanticdiff view of ORT commit](https://app.semanticdiff.com/gh/microsoft/onnxruntime/commit/6256762459854f492f2b8f082b24b7922f773f1c) (search snippet only; not read in full).

### Inferences
- Run ProfileComputePlan on the MLProgram session first. If any ops land on CPU, part of the 2x gap is partitioning rather than GPU fp32 cost.

### Gaps
- I did not find ORT 1.3x release notes or the provider source to confirm option defaults for 1.32 versus the docs page.

## Alternatives: MLX, MPSGraph, PyTorch MPS, direct Metal; determinism

### Takeaway
No ResNet-50 or CLIP image-encoder benchmark across these frameworks on M-series was found. Evidence is for other workloads; MLX's M5 neural-accelerator work targets matmul in LLMs, not convolution.

### Cited Findings
- MLX uses Metal 4 TensorOps / Metal Performance Primitives for M5 neural accelerators, needs macOS 26.2+; Apple's benchmarks are LLMs in BF16, 4-bit and MXFP4, and FLUX 4-bit. TTFT up 3.33x to 4.06x versus M4; generation 19 to 27% faster. FP16/FP32 not mentioned — [Apple ML Research](https://machinelearning.apple.com/research/exploring-llms-mlx-m5)
- Memory bandwidth M4 120 GB/s, M5 153 GB/s — same source.
- MLX vs MPS per-op benchmark on 8 chips: MLX usually faster than MPS for most ops, varies — [Towards Data Science](https://towardsdatascience.com/how-fast-is-mlx-a-comprehensive-benchmark-on-8-apple-silicon-chips-and-4-cuda-gpus-378a0ae356a0/)
- Small CNN on M2 Air: PyTorch GPU faster than MLX (850 ms vs 1100 ms for 10k images) — [Medium](https://medium.com/@koypish/mps-or-mlx-for-domestic-ai-the-answer-will-surprise-you-df4b111de8a0) (non-ResNet; M2; low rigor)
- Benchmark paper of on-device ML with MLX exists — [arXiv 2510.18921](https://arxiv.org/html/2510.18921v1) (not read in detail)
- Press release says apps using Core ML, MPS and Metal 4 "can automatically see immediate increases in performance" on M5 — [Apple newsroom](https://www.apple.com/newsroom/2025/10/apple-unleashes-m5-the-next-big-leap-in-ai-performance-for-apple-silicon/)

### Inferences
- MLX or MPSGraph fp32 would run the true fp32 compute on the GPU, so likely 1e-5-ish agreement with CPU, but speed relative to Core ML MLProgram fp32 is unknown. Conv-heavy RN50 is not what the M5 accelerators were advertised for (matmul).
- Integration cost from C++: MLX has a C++ API and MPSGraph is Objective-C/Swift (callable from Obj-C++); both require re-implementing the RN50 graph and loading CLIP weights (a conversion script plus layer code). Calling Core ML from C++ needs an Obj-C++ shim; coremltools conversion gives a .mlpackage. ORT stays simplest.

### Gaps
- Run-to-run determinism of MLX, MPS, MPSGraph and Core ML GPU: no source found. GPU reductions may use atomics in some kernels; this must be tested empirically (hash outputs over repeated runs).
- No ResNet-50 images/sec on any M-series GPU in fp32 vs fp16 found.

## Apple Neural Engine

### Takeaway
ANE is fp16 only (fp16 multiply, wide accumulator). It is very fast for convs and appears accurate for ResNet-18-class models, but a fp32-typed ML Program cannot use it, and fp16 rounding of inputs means it cannot match 1e-4 diffs.

### Cited Findings
- fp16 datapath, fp32-class accumulator; no fp32/bf16 backend — [ane-guide](https://ane-guide.readthedocs.io/en/latest/part-1-machine/01-what-the-ane-is.html)
- Same guide: a 3x3 conv with 256 channels runs about 3.8x faster than the GPU and about 9x more energy efficient; kernels over a ~2 MB on-chip working set stall.
- ResNet-18 direct-ANE forward pass 0.334 ms vs roughly 1.8 to 1.9 ms on GPU fp16 — [arXiv 2606.17090 ANEForge](https://arxiv.org/pdf/2606.17090) (preprint, direct API not Core ML, batch/res unstated in snippet)
- ResNet-18 on 50k ImageNet val: ANE fp16 top-1 69.76%, same as CPU fp32 reference, 0.11% of predictions differ — [arXiv 2611.19101](https://arxiv.org/pdf/2611.19101) (preprint)
- Community RN50 on M4 iPad Pro: about 1.03 ms (4-bit LUT, fp16) at presumably 224 px — [Hugging Face Groovy1/ANE_int8_int8_accel](https://huggingface.co/Groovy1/ANE_int8_int8_accel) (informal)
- Apple ML survey paper on ANE: [arXiv 2606.22283](https://arxiv.org/pdf/2606.22283) (not read)

### Inferences
- A ResNet-style CLIP image encoder (convs plus an attention-pool head) should map to ANE for the convs; the attention pool may or may not. At 768 px the activation working set is large, so the 2 MB limit may force tiling. 768 px RN50 cost is about 11x the 224 px FLOPs.
- ANE gives fp16-class accuracy, likely similar to the NN fp16 path (~1e-2 score diff), not 1e-4.

### Gaps
- No measured CLIP RN50 or ResNet-50 at 768 px on ANE through Core ML; no Core ML ANE speed on M5 Pro.

## Where the time goes: fp32 vs fp16 on the GPU

### Takeaway
Unresolved. Sources conflict on whether Apple GPU shader FP16 runs at twice the FP32 rate. Memory-bandwidth halving (fp16 activations) is a plausible second factor for a conv net at 768 px.

### Cited Findings
- Forum commenter: Apple GPU executes FP16 at the same rate as FP32, with lower register pressure helping — [MacRumors forum](https://forums.macrumors.com/threads/apple-silicon-deep-learning-performance.2319673/page-15) (forum; not authoritative)
- Spec sites: M4 about 4.3 TFLOPS FP32, M5 about 4.2 (flopper.io, not independently confirmed, [flopper M4 vs M5](https://flopper.io/compare/apple-m4-vs-apple-m5)); CPU-Monkey lists M5 10-core as 10.27 TFLOPS FP16 vs 5.13 FP32 — [cpu-monkey](https://www.cpu-monkey.com/en/igpu-apple_m5_10_core) (derivation unknown). These contradict each other.
- Apple says M5 matrix multiplication is up to 4 to 8x faster depending on precision, via neural accelerators programmed through Metal 4 tensor APIs — [Apple tech talk 111432](https://developer.apple.com/videos/play/tech-talks/111432); M5 still reports MTLGPUFamily.apple9, so accelerators need the new API — [arXiv 2607.19438 BaseRT](https://arxiv.org/pdf/2607.19438) (single-vendor preprint on an M5 Pro, LLM-focused)
- Apple forum benchmark: NNv7 8.73 TFLOPS vs CoreML 9 MLProgram MIL 15.60 TFLOPS on an M4 Mac mini (chip/OS dependent) — [Apple forums](https://developer.apple.com/forums/thread/862888) (user post; snippet only)

### Inferences
- If shader FP16 and FP32 were equal rate, the 2x gap would come from bandwidth, cast ops, or different kernel/partition selection between the two formats. If M5 neural accelerators accelerate fp16 convs (implicitly via Core ML on macOS 26.2+) but not fp32, that alone could explain about 2x. Neither is measured. A ProfileComputePlan comparison and a direct coremltools fp16-vs-fp32 ML Program test on the same machine would separate these.
- Check the macOS version: the M5 acceleration claims in Core ML/MLX require macOS 26.2+.

### Gaps
- No authoritative fp32 vs fp16 TFLOPS for M5 Pro GPU; no source says whether Core ML conv kernels use the neural accelerators in 2026.

## Speed knobs that do not change the answer: batch, resolution, NHWC, decode

### Takeaway
No sourced numbers found. Batch and layout are the usual free speedups but must be checked for score invariance.

### Cited Findings
- ORT docs: dynamic shapes may hurt Core ML EP performance; use RequireStaticInputShapes — [ORT CoreML EP docs](https://onnxruntime.ai/docs/execution-providers/CoreML-ExecutionProvider.html)
- Apple forum report: dynamic Core ML model inference significantly slower than static — [Apple forums](https://developer.apple.com/forums/thread/724930) (snippet only)
- ModelCacheDirectory avoids recompiling the Core ML model each launch (ORT docs).

### Inferences
- Fixed-shape 768 px input (or a small set of fixed shapes), model cache, and overlapped JPEG decode with GPU (decode on CPU threads) are free and answer-neutral. Batch size above 1 may change reductions in some kernels; it would need an exactness check. Not tested.

### Gaps
- No source on NHWC vs NCHW effects in Core ML (it chooses internally), nor batch scaling on the M5 Pro for RN50.

## Summary of candidate paths (speed and accuracy; claims vs measured)
| Path | Speed | Accuracy vs CPU fp32 | Status |
|---|---|---|---|
| ORT CPU fp32 | 117 s (measured, user) | reference | measured |
| ORT CoreML NN fp16 CPUAndGPU | 45 s (measured) | max score diff 0.0097 (measured) | measured |
| ORT CoreML MLProgram CPUAndGPU | 89 s (measured) | about 1e-4 (measured) | measured |
| coremltools ML Program, fp16 with op_selector keeping sensitive ops fp32 | unknown | unknown | supported by docs, untested; not usable through ORT |
| ORT MLProgram + AllowLowPrecisionAccumulationOnGPU=1 | unknown | unknown | option documented; untested |
| ANE (CPUAndNeuralEngine, fp16) | likely fastest for convs (claim from preprints) | fp16-class | untested at 768 px |
| MLX / MPSGraph fp32 on GPU | unknown | likely near-exact (INFERENCE) | needs a port; no RN50 benchmark found |

## Suggested experiments (not run)
1. Run ProfileComputePlan on the MLProgram session; look for CPU fallbacks.
2. Try AllowLowPrecisionAccumulationOnGPU=1 on both formats; also SpecializationStrategy=FastPrediction and RequireStaticInputShapes=1.
3. Convert with coremltools in an ML Program in fp16, then fp32, then mixed; time and diff on the same photos.
4. Try CPUAndNeuralEngine in ORT with MLProgram fp16 and measure the score diff.
5. Repeat each run twice and compare bit-for-bit for determinism.
