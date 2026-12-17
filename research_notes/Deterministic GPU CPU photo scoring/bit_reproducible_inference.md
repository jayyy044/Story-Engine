# Bit-reproducible CNN inference across CPU/GPU and precisions (CLIP RN50 / ORT 1.32 / Apple M5 Pro)

Research date 2026-12-17. ~22 tool calls. Many primary PDFs (ReproBLAS report, TFLite spec detail on requantization, OPEN-1B body) were not fully readable; flagged under Gaps. Items with no URL are in Inferences only.

## 1. Why floating-point results differ across hardware

### Takeaway
Non-associative addition means any change in accumulation order (kernel tiling, split-K, threads, algorithm choice) changes low bits; fp16 storage/accumulation and different transcendental implementations add further differences. Ordering, not "randomness", is the dominant cause.

### Cited Findings
- Float addition is non-associative: `(0.1 + 1e20) - 1e20` = 0 but `0.1 + (1e20 - 1e20)` = 0.1; one shuffled array summed in different orders gave 102 distinct results — [Thinking Machines, Sep 2025](https://thinkingmachines.ai/blog/defeating-nondeterminism-in-llm-inference/)
- Atomics make kernels run-to-run nondeterministic, but the post argues most forward-pass kernels avoid them; the real LLM-serving problem is lack of batch invariance (kernel output depends on batch size/shape) — [same](https://thinkingmachines.ai/blog/defeating-nondeterminism-in-llm-inference/)
- Split-K matmul splits the reduction dimension across cores and changes reduction order; fixed split count breaks invariance, fixed split size preserves it — [same](https://thinkingmachines.ai/blog/defeating-nondeterminism-in-llm-inference/)
- Thread count, cache size and summation algorithm can change DNN results; Gemm and Conv are the affected operators — [Agatha, arXiv 2105.04919](https://arxiv.org/pdf/2105.04919) (via search snippet)
- Winograd variant choice changes fp16 accuracy substantially (up to 6.5x ImageNet accuracy difference in one case) — [arXiv 1905.05233](https://arxiv.org/pdf/1905.05233) (snippet; not Apple-specific)
- Apple GPU mixed precision: fp16 inputs with fp32 output roughly halved relative error on M1 Pro MPS in Strassen-Winograd matmul — [arXiv 2612.03052](https://arxiv.org/pdf/2612.03052) (snippet)
- ORT CoreML EP has `AllowLowPrecisionAccumulationOnGPU`: 0 (default) accumulates in float32, 1 accumulates in float16 — [ORT CoreML EP docs](https://onnxruntime.ai/docs/execution-providers/CoreML-ExecutionProvider.html)
- Same fixed FP32 CNN on ORT CPU across Cortex-A53/A72/A76 showed no microarchitecture trace, but changing only the execution provider on A76 made FP32 outputs differ on every CIFAR-10 image, retaining on average 14.97 of 23 mantissa bits — [arXiv 2607.23227 abstract](https://arxiv.org/abs/2607.23227) (the "dispatch" effect: which kernel library runs matters, not which chip)
- RepDL (Microsoft) lists the controls needed: correctly rounded exp/log/sqrt, fixed summation order, explicit FMA contraction policy, separate API names per computation order — [RepDL, arXiv 2510.09180](https://arxiv.org/html/2510.09180v1)
- Apple forum reports: CPU vs GPU vs ANE outputs differ for same MLModel; one M1/Big Sur report of run-to-run differences on GPU, CPU and ANE; macOS 26.1 beta regression scrambled outputs — [Apple forums 689135](https://developer.apple.com/forums/thread/689135), [672384](https://developer.apple.com/forums/thread/672384), [804683](https://developer.apple.com/forums/thread/804683) (anecdotal, user-reported)

### Inferences
- FMA vs separate mul+add, Winograd vs im2col+GEMM vs FFT, and transcendental implementations (sigmoid/tanh/exp in softmax, attention pool) are all standard causes; only RepDL/RepOps sources above explicitly address FMA/transcendentals. For RN50, convs are the bulk; the only transcendental-ish ops are the final attention pool softmax and any GELU/sigmoid (RN50 body uses ReLU, so mostly exact).
- Your 1e-4 fp32 CPU-vs-GPU gap is consistent with differing conv algorithm/accumulation order (not a bug). The 0.0097 fp16 gap is consistent with fp16 storage of activations at every layer (NeuralNetwork format computes in fp16).

### Gaps
- No Apple primary doc found stating which conv algorithm (Winograd etc.) the Core ML GPU uses or whether fast-math is on.
- No source found isolating FMA effects on Apple CPU (NEON FMA is standard on arm64; compilers contract by default — unverified here).

## 2. Reproducible-FP libraries and methods

### Takeaway
Order-independent summation (ReproBLAS) and fixed-order kernels (RepOps, RepDL, batch-invariant ops) exist but target NVIDIA/CUDA, PyTorch or BLAS; none plug into ORT+CoreML. For a CNN inference engine the practical method is "own the kernels": a fixed-order fp32 conv/GEMM written once and run on CPU and Metal.

### Cited Findings
- ReproBLAS (Demmel, Nguyen, Ahrens): summation result independent of order, assumes round-to-nearest and no overflow; 6-word accumulator costs 7n additions for n summands; project page says single-core only in reproBLAS.h; aims at speed comparable to optimized BLAS — [Berkeley EECS-2016-121](https://www2.eecs.berkeley.edu/Pubs/TechRpts/2016/EECS-2016-121.html), [ReproBLAS page](https://bebop.cs.berkeley.edu/reproblas), [SC13 talk](https://bebop.cs.berkeley.edu/reproblas/docs/talks/SC13.pdf)
- Gensyn RepOps (in Verde): fixes reduction order; matmul parallelizes the two outer loops, runs the K loop sequentially in fixed order; re-implements exp/sin/cos/tanh with fixed order; FP32 only — [Verde, arXiv 2502.19405](https://arxiv.org/html/2502.19405v1)
- RepOps cost vs cuDNN-backed PyTorch: large matmul 30-70% slower (T4 ~35%, RTX 3090 60-70%), small 256-dim matmul ~200%; DistilBERT inference +74% (T4) / +84% (A100); Llama-3.1-1B inference +218% (T4) / +58% (A100); Llama-3.1-8B inference +98% — [same](https://arxiv.org/html/2502.19405v1)
- RepOps tested only on NVIDIA GPUs (T4, 3090, A100) in Verde paper; conv implementation not described — [same](https://arxiv.org/html/2502.19405v1)
- Gensyn later claims bit-identical ops across CPUs, NVIDIA GPUs and Apple GPUs, matching Apple's flush-to-zero subnormal behaviour; Gensyn docs expose `deterministic` (same hardware only) vs `reproducible` (RepOps, any supported hardware) modes — [Gensyn docs](https://docs.gensyn.ai/tech), [OPEN-1B arXiv 2609.17380](https://arxiv.org/abs/2609.17380) (Apple/subnormal claim came via search summary of the PDF; body not independently read)
- RepDL (Microsoft): sequential fixed-order summation as default (argues ResNet-50 conv has ~802,816 x B independent sum tasks per layer, so sequential per-output order still saturates GPU); allows FMA contraction (same on every device); FP32 only; "can degrade performance mildly", no benchmark numbers given — [RepDL](https://arxiv.org/html/2510.09180v1), [GitHub](https://github.com/microsoft/RepDL)
- Batch-invariant ops: matmul ~20% slower than cuBLAS (unoptimized); end-to-end Qwen3-8B 26 s default vs 55 s deterministic vs 42 s with improved attention — [Thinking Machines](https://thinkingmachines.ai/blog/defeating-nondeterminism-in-llm-inference/)
- Kahan/compensated summation: no primary source fetched in this run (see Gaps).

### Inferences
- RepDL's argument is directly relevant: for conv, fixed K-order per output element is cheap in parallelism terms because parallelism lives in output elements. So a fixed-order fp32 direct/im2col conv is the lowest-effort exact-across-backends route; cost is losing Winograd/tensor-style fast algorithms (likely 1.3-3x slower than vendor conv; INFERENCE from RepOps numbers, not measured on Apple).
- Cross-backend bit-exactness additionally needs both sides to use the same FMA policy (always fused or never fused), same fp32 rounding mode, and the same subnormal handling (Apple GPU flushes subnormals per Gensyn). Writing identical C++ (CPU) and Metal (GPU) kernels with explicit `fma()` and fixed loop order is how RepOps-style designs get there.
- None of these work through ORT or CoreML EP; they require a custom runtime or custom ops (ORT custom op on CPU; Metal compute kernels for GPU).

### Gaps
- ReproBLAS full-paper numbers (overhead vs MKL) and any GPU/Metal port: not read/found. Its stated scope is CPU BLAS summation, not convolution.
- Kahan/Neumaier cost and whether it gives bit-reproducibility (it reduces error but is NOT order-independent; INFERENCE from general knowledge, no source fetched).
- RepOps convolution implementation and any public Metal kernel source: not found.

## 3. Integer / fixed-point quantized inference

### Takeaway
Pure int8 with int32 accumulation is exact for the accumulate step regardless of order (integer addition is associative), so cross-backend bit-exactness is plausible — if requantization (scale multiply, rounding, clamp) is identical. Evidence exists for ORT-CPU/TFLite QDQ across ARM kernels; for Core ML GPU there is no evidence it runs int8 integer math.

### Cited Findings
- QDQ int8 PTQ made ORT outputs identical across both hardware and execution-provider axes on ARM; TFLite+XNNPACK MobileNetV2/ResNet50V2: every INT32 accumulator and final output byte-identical across SDOT (A76) and NEON MAC (A72) over 500 ImageNet images; the authors name x86 PMADDUBSW saturating INT16 intermediates as the mechanism that breaks exactness on x86 — [arXiv 2607.23227](https://arxiv.org/abs/2607.23227) (single-source, preprint, abstract read only)
- TFLite quantization spec: weights symmetric int8 in [-127,127], zero-point 0; int32 bias with scale = input_scale x weight_scale; per-axis for Conv/DepthwiseConv; spec says hardware may deviate slightly so implementations are "not bit-exact", acceptable in most cases; no hard guarantees possible; requantization math not described there — [LiteRT quantization spec](https://developers.google.com/edge/litert/performance/quantization_spec)
- ORT quantization: QOperator (QLinearConv, MatMulInteger) vs QDQ (tensor-oriented); S8S8 QOperator slow on x86-64; ConvInteger takes int8 inputs and returns int32 without fused requantization — [ORT quantization docs](https://onnxruntime.ai/docs/performance/model-optimizations/quantization.html), [QONNX paper](https://arxiv.org/pdf/2206.07527)
- Blog claims MLAS CPU implements MatMulInteger but not ConvInteger — [zenn.dev](https://zenn.dev/ux_xu/articles/ort-int8-ptq-cnn) (unverified, single blog)
- Core ML: W8A8 (int8 weights+activations) needs deployment target iOS17+; activations quantized per-tensor; int8-int8 compute path speedup is on the Neural Engine on newer hardware (A17 Pro, M4); Apple recommends activation quantization only when model runs mostly on the ANE, otherwise weights may be decompressed at runtime; on GPU the gain is runtime memory — [coremltools quantization overview](https://apple.github.io/coremltools/docs-guides/source/quantization-overview.html)
- ORT CoreML EP docs list no quantized operators (no QLinearConv/ConvInteger/QuantizeLinear in the supported list, either format) — [ORT CoreML EP](https://onnxruntime.ai/docs/execution-providers/CoreML-ExecutionProvider.html)
- zkML (EZKL): converts ONNX to fixed-point circuits; README warns outputs in Python and EZKL may differ slightly; rescaling done via integer division witness v = qB + r — [EZKL GitHub](https://github.com/zkonduit/ezkl), [survey arXiv 2502.18535](https://arxiv.org/pdf/2502.18535)
- opML is fraud-proof (disputes narrowed to one step run on-chain); its determinism mechanism not confirmed in found sources. TAO/NAO paper instead argues for tolerance-based verification of floating-point nets, not bit-exact — [arXiv 2510.16028](https://arxiv.org/html/2510.16028v2)

### Inferences
- Core ML GPU almost certainly dequantizes int8 weights to fp16 (INFERENCE; Apple doc says "decompressed at runtime" and GPU benefit is memory only). So quantizing the model for CoreML-GPU will NOT give integer-exact math; it would stay fp16 and still differ from CPU.
- Exact route therefore = integer inference on a CPU-side integer kernel and a self-written Metal integer kernel (int8 x int8 -> int32 accumulate, identical fixed-point requant: int32 multiplier + shift, round-half-away or half-even, clamp) — or just run int8 on CPU only on both "backends", which defeats the point.
- Quantizing CLIP RN50 to int8 changes scores vs the fp32 model (accuracy loss of the IQA scores). The cutoff flip problem would then be moved to "int8 model vs original", which is a fixed, backend-independent offset; recalibrating cutoffs on the int8 scores is the cost. Not measured.
- Residual adds, avg-pool, and the attention-pool softmax in CLIP RN50 are the hard-to-integerize parts (needs fixed-point softmax like EZKL/TFLite LUTs).

### Gaps
- No source confirming Core ML GPU integer execution or lack of it; no source on ORT CoreML EP handling of QDQ nodes (likely falls back to CPU; not verified).
- ORT MLAS requantization rounding mode vs TFLite's: not found; test empirically.
- 2607.23227 is a single preprint, ARM Cortex-A only (Raspberry Pi), not Apple M-series; not peer reviewed as far as found.
- opML bit-exactness mechanism: no primary doc fetched.

## 4. ONNX Runtime settings

### Takeaway
`use_deterministic_compute` only addresses atomic/nondeterministic kernels (mostly GPU/training) and does not make CPU and CoreML agree. Single-thread or fixed-thread CPU runs are the practical lever for CPU run-to-run stability; cross-thread and cross-chip identity is unverified.

### Cited Findings
- `session.use_deterministic_compute` defaults off; when on, forces deterministic algorithms with possible perf cost; kernels lacking a deterministic variant emit warnings (e.g. atomic-add gradient kernel); WebGPU EP disables Split-K when set — [ORT session options guide](https://xadupre.github.io/docs/yet-another-onnx-builder/design/misc/session_options.html), [ORT commit](https://app.semanticdiff.com/gh/microsoft/onnxruntime/commit/15cb2f5a8aa1bdbbb71de9560dc8835a943264d5)
- `intra_op_num_threads` = threads within one operator (e.g. matmul); 0 = auto — same guide
- ORT MLAS dispatches to KleidiAI SME2 micro-kernels when SME2 is detected at runtime, with fallback to default MLAS kernels; gating depends on TransA and SME2 availability; Arm's profile examples use a single intra-op thread and show KleidiAI under `MlasTrySimpleParallel` — [Arm learning path](https://learn.arm.com/learning-paths/mobile-graphics-and-gaming/performance_onnxruntime_kleidiai_sme2/kleidiai_integration/), [ORT KleidiAI docs](https://onnxruntime.ai/docs/performance/kleidiai/)
- CoreML EP options: ModelFormat (MLProgram/NeuralNetwork, default NeuralNetwork), MLComputeUnits (CPUOnly/CPUAndNeuralEngine/CPUAndGPU/ALL, default ALL), RequireStaticInputShapes, EnableOnSubgraphs, SpecializationStrategy, ProfileComputePlan, AllowLowPrecisionAccumulationOnGPU, ModelCacheDirectory — [ORT CoreML EP](https://onnxruntime.ai/docs/execution-providers/CoreML-ExecutionProvider.html)
- MLProgram supports Conv, Gemm, MatMul, Relu, pooling, Softmax, ReduceMean, LayerNorm etc.; NeuralNetwork requires constant Conv weights; both formats cap Pow to fp32 — same page

### Inferences
- MLProgram + `CPUAndGPU` + AllowLowPrecisionAccumulationOnGPU=0 is the most precise Core ML config the EP exposes; still does not control conv algorithm, so a ~1e-4 residual is expected (matches your measurement). Core ML MLProgram fp32: whether the GPU truly computes in fp32 or may still use fp16 internally for some ops is unverified.
- KleidiAI/SME2 on M4/M5 vs older chips: M4 supports SME; whether the M5 Pro CPU EP takes the SME2 path, and whether results differ from an M1/M2 (NEON only) machine, is plausible but UNTESTED. Practical check: run the same inputs at `intra_op_num_threads` 1/2/8 and with KleidiAI disabled, diff bitwise; any difference means the CPU path is not machine-portable either.
- Within one machine, same threads and same ORT build, CPU EP outputs are expected to be repeatable (static work partitioning) but I found no ORT statement guaranteeing it.

### Gaps
- No ORT doc or issue found guaranteeing bit-identical CPU EP across thread counts or chip generations; search found no matching issue. ORT issue #4611 (GPU nondeterminism) referenced but not read.
- The ORT 1.32 release notes were not checked for new CoreML/determinism options.

## 5. Is CoreML / Metal GPU deterministic run to run, across macOS and chips?

### Takeaway
No Apple guarantee found. Forum evidence shows same-machine variability reports, cross-compute-unit differences, and OS-version regressions; assume results can change with macOS update and chip.

### Cited Findings
- No official Apple statement guaranteeing bit-identical Core ML outputs across chips or OS versions was found (search result summary of forums) — see [Apple forums](https://developer.apple.com/forums/thread/695645)
- Report of different results across consecutive runs on GPU, CPU and ANE on M1/Big Sur — [Apple forums 672384](https://developer.apple.com/forums/thread/672384) (anecdotal, 2021-era)
- Different outputs on CPU, GPU, ANE for same model; reply notes ANE capabilities differ across hardware/software generations — [Apple forums 689135](https://developer.apple.com/forums/thread/689135)
- macOS 26.1 beta produced scrambled outputs for models that worked on 26.0.1 — [Apple forums 804683](https://developer.apple.com/forums/thread/804683) (beta)
- PyTorch-on-Mac (not Core ML) 14.1% of 87,840 models disagreed with an H200 baseline, due to operator bugs, not just rounding — [arXiv 2511.11601](https://arxiv.org/html/2511.11601v1)
- Thinking Machines: forward-pass kernels without atomics are run-to-run deterministic on a fixed shape — [blog](https://thinkingmachines.ai/blog/defeating-nondeterminism-in-llm-inference/) (NVIDIA context)

### Inferences
- Same machine, same macOS, same batch shape, no atomics: repeatable is the likely behaviour, but Core ML may recompile/specialize per OS version and device (ModelCacheDirectory caches compiled artifacts), so scores cached on one macOS/chip should not be assumed reproducible on another. Store model+OS+chip with each cached score.
- Because Core ML GPU is not guaranteed stable across OS updates, any design that needs bit-exact GPU output cannot rely on Core ML.

### Gaps
- No controlled measurement found of Core ML GPU run-to-run identity or across M-series generations. Cheap to test locally (run twice, bitwise compare; repeat after OS update).

## 6. Cost and effort per technique (with ORT+CoreML feasibility)

### Takeaway
Only options that fit ORT+CoreML unchanged are "tolerate it" ones. Bit-exactness across CPU and GPU needs a custom runtime or custom ops.

### Cited Findings
- Fixed-order kernels (RepOps): +30-70% on large matmul, +58-98% end-to-end for Llama on A100, up to +200% small ops — [Verde](https://arxiv.org/html/2502.19405v1)
- Batch-invariant kernels: ~20% matmul, ~1.6x end-to-end LLM serving after tuning — [Thinking Machines](https://thinkingmachines.ai/blog/defeating-nondeterminism-in-llm-inference/)
- RepDL: "mild" slowdown, no numbers — [RepDL](https://arxiv.org/html/2510.09180v1)
- ReproBLAS: 7n adds per sum with 6-word accumulator — [Berkeley](https://www2.eecs.berkeley.edu/Pubs/TechRpts/2016/EECS-2016-121.html)
- Int8 QDQ on ORT CPU deterministic across ARM dispatch — [arXiv 2607.23227](https://arxiv.org/abs/2607.23227)

### Inferences (ranked, INFERENCE throughout; no measurements)
1. Do nothing exact; make decision backend-independent: score everything with ONE backend (e.g. always CoreML, or always CPU) and record backend in the cache. Zero slowdown, trivial effort; works with ORT. Removes flips by construction, but cached scores from the other backend are not comparable.
2. Hysteresis / uncertainty band: treat |score - cutoff| < eps (e.g. 0.0097 fp16, 2e-4 fp32) as "borderline" and re-score borderline photos on the canonical backend (CPU fp32). Cheap; fits ORT. Cost = a small fraction of photos rescored.
3. Use MLProgram fp32 + CPUAndGPU + low-precision-accumulation off: cuts gap from 1e-2 to ~1e-4, no exactness. Config change only.
4. Custom fixed-order fp32 engine (RepDL-style: sequential K-order, explicit fma, flush-subnormals, correctly rounded or shared libm functions) in C++ and Metal: truly bit-exact, expected 1.5-3x slower than vendor kernels on GPU, weeks of effort, loses Core ML ANE/GPU optimized convs. Fits your "C++ engine" constraint but not ORT/CoreML EP.
5. Integer-only (int8 QDQ) engine with identical requant on CPU and Metal: exact accumulation, small effort per kernel, but needs fixed-point softmax/pool and re-validation of score accuracy and re-tuned cutoffs; GPU speed gain likely modest vs fp16 Core ML.

### Gaps
- No published Apple-Silicon benchmarks of any fixed-order or reproducible kernel; all slowdown numbers are NVIDIA CUDA or LLM workloads and may not transfer to a ResNet-50 CNN on Metal.
