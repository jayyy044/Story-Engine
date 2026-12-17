# CLIP RN50 reduced precision: effect on CLIP-IQA(+) scores and near-duplicate grouping

Research date 2026-12-17. About 15 tool calls. Most direct evidence (fp16/int8 CLIP-IQA vs human MOS; RN50 int8 CLIP accuracy; fp16 CPU vs GPU bit-identity) was NOT found in published sources. See Gaps. The core conclusion rests on arithmetic from the owner's own measurements (labelled Inference).

## Published evaluations of CLIP in reduced precision (fp16/bf16/int8/int4, PTQ, QAT)

### Takeaway
No source found with a clean fp16-vs-fp32 or int8-vs-fp32 table for CLIP RN50. The one systematic CLIP quantization study (2025) is simulated W8A8/W6A8/W4A8 on ViT/ConvNeXt, shows naive PTQ often fails (>5% relative drop) while rotation-based PTQ and QAT rarely do. fp16 inference is the default for the original CLIP GPU path but I found no published accuracy gap number.

### Cited Findings
- Bouguerra et al., "Can Less Precise Be More Reliable? A Systematic Evaluation of Quantization's Impact on CLIP Beyond Accuracy" (arXiv 2509.21173): 10 CLIP-family models; main study is simulated ("fake") W8A8, W6A8, W4A8. Methods: MinMax, SmoothQuant, IGQ-ViT, QwT, APQ-ViT, QuaRot, Outlier Suppression, Q-VLM (PTQ); LSQ and STE-QAT with contrastive or hybrid distillation. FP16/INT8/NF4 appear only in a memory/latency table (OpenAI CLIP B/32, B/16), not accuracy. RN50 not mentioned; per-model accuracy only in figures. — [arXiv html v4](https://arxiv.org/html/2509.21173v4)
- Same paper: "failure" = relative accuracy drop >5%. Failure rates: simple PTQ 62.0%, rotation PTQ 5.6%, rotation + LSQ 0.0%; overall 44.1% of PTQ evaluations fail, 25.0% of QAT. About 40% of evaluations had lower calibration error (ECE) after quantization; quantization sometimes improved accuracy (notably OpenAI/WIT-trained ViT-B-32, not the LAION one). — [arXiv html v4](https://arxiv.org/html/2509.21173v4) (I read only the first 100k of 109k characters)
- NVIDIA ModelOpt blog: CLIP-ViT-L-14 FP8 PTQ reported "comparable quality" to FP16 (FP8, not int8; no numbers captured). — via search result, [NVIDIA blog](https://developer.nvidia.com/blog/model-quantization-post-training-quantization-using-nvidia-model-optimizer/)
- Qualcomm AI Hub OpenAI-Clip (ViT-B/16) published assets are FP16 on NPU; no int8/w8a8 accuracy vs float found. — [Qualcomm HF card](https://huggingface.co/qualcomm/OpenAI-Clip)
- ONNX Runtime: S8S8 QDQ is the default; on x86-64 AVX2/AVX512 U8S8 uses VPMADDUBSW and "might suffer from saturation issues"; "no such issue on other CPU architectures (x64 with VNNI and Arm)". Page gives no CLIP/ResNet accuracy numbers. — [ORT quantization docs](https://onnxruntime.ai/docs/performance/model-optimizations/quantization.html)
- Unrelated-domain caution: a supervised ResNet-50 INT8 case reports ~6.5 point drop (73.0 to 66.5) on a small test, 3 seeds. Not CLIP; shows naive int8 can cost real accuracy. — [arXiv 2610.18575](https://arxiv.org/pdf/2610.18575)

### Inferences
- Because CLIP-IQA depends on a tiny cosine-similarity gap between two antonym prompts (see below), int8 PTQ error that is harmless for ImageNet top-1 could hurt IQA more; no evidence either way. fp16 is a far smaller perturbation than int8 (the owner measured min cosine 0.99906).

### Gaps
- No OpenCLIP / HF / original-CLIP-repo table of fp16 or bf16 vs fp32 zero-shot accuracy or retrieval was found (search returned nothing specific).
- No int8 PTQ numbers for CLIP RN50 from ORT, Intel Neural Compressor or MobileCLIP papers were found. MobileCLIP not searched directly.
- int4 evidence for CLIP RN50: none.

## CLIP-IQA / CLIP-IQA+: published performance, and reduced-precision evaluations

### Takeaway
Published SRCC for zero-shot CLIP-IQA (RN50) is 0.695/0.612/0.738; CLIP-IQA+ is 0.895/0.805/0.864 (KonIQ/LIVE-itW/SPAQ). I found no evaluation of CLIP-IQA or pyiqa under fp16/int8.

### Cited Findings
- Wang, Chan, Loy, AAAI 2023, Table 1 (SROCC / PLCC; learned methods trained on KonIQ-10k): CLIP-IQA zero-shot KonIQ 0.695/0.727, LIVE-itW 0.612/0.594, SPAQ 0.738/0.735. CLIP-IQA+ KonIQ 0.895/0.909, LIVE-itW 0.805/0.832, SPAQ 0.864/0.866. — [ar5iv 2207.12396](https://ar5iv.labs.arxiv.org/html/2207.12396)
- Backbone: ResNet-50 for all experiments (Appendix B). Table 2: RN50 without positional embedding 0.695/0.612 SROCC vs ViT-B/32 0.391/0.375. — [ar5iv 2207.12396](https://ar5iv.labs.arxiv.org/html/2207.12396)
- Score: cosine similarity of image feature to antonym prompts ("Good photo."/"Bad photo."), softmax over the two, giving [0,1]. CLIP-IQA+ tunes prompts with CoOp, network weights fixed. — [ar5iv 2207.12396](https://ar5iv.labs.arxiv.org/html/2207.12396)
- Later work notes CLIP-IQA shows low correlation between predicted quality and distortion degree ("CLIP is not intrinsically quality-aware"). — via search summary of [arXiv 2403.11176](https://arxiv.org/html/2403.11176v2) (not read directly)
- pyiqa: no fp16/half-precision evaluation found in docs/benchmarks. — [pyiqa PyPI](https://pypi.org/project/pyiqa)

### Inferences
- Because SRCC is rank-based, a perturbation matters only if it reorders images with close scores. Zero-shot SRCC ~0.70 vs human MOS means the metric's own error vs humans is far larger than 0.01 noise. Whole-dataset SRCC between fp32 and fp16 scores would be expected to be near 1.0 (not measured by me; owner can measure directly).
- Owner's actual use is thresholding at median x 0.9, a local decision; flips happen only for photos within ~0.01 of the threshold. That matches the owner's 8/469 flips (1.7%).

### Gaps
- Could not obtain the CLIP-IQA(+) score distribution (std, range) from any source; needs measurement on the owner's own 469-photo set (compute std, and fraction within 0.0097 of the threshold).
- No published fp16/int8 CLIP-IQA SRCC comparison. The only valid test is: compute SRCC of fp32 and fp16 scores against MOS on KonIQ/SPAQ, or against the owner's labels.

## Score noise vs human-judgment noise (inter-rater reliability)

### Takeaway
Human MOS itself is noisy relative to 0.01 on a [0,1] scale, but the sources I found do not give a clean inter-rater SRCC for KonIQ-10k or SPAQ. Qualitatively, human disagreement and model-vs-human error exceed fp16 noise by a wide margin.

### Cited Findings
- KonIQ-10k: 10,073 images, 1.2 million ratings from 1,459 crowd workers; reliability by random split-half over 200 repeats; effective group size about 57 votes per image (N=57 treated as "effective group size"); 120 votes per image used for MOS. — [KonIQ-10k, arXiv 1910.06180](https://arxiv.org/abs/1910.06180); details via search summary of the same paper
- KonCept512 SROCC vs MOS from a random half of raters: 0.918; vs full 120-vote MOS: 0.921. Paper says model performs "similar to having 9 subjective scores for each test image." — [arXiv 1910.06180](https://arxiv.org/abs/1910.06180)
- SPAQ: 11,125 images, 66 smartphones, 11 manufacturers; supplementary describes outlier subject removal (flag if >8 of ~80 scores, i.e. 10%, out of expected range). No reliability number retrieved. — [SPAQ repo](https://github.com/h4nwei/spaq), [supplemental](https://openaccess.thecvf.com/content_CVPR_2020/supplemental/Fang_Perceptual_Quality_Assessment_CVPR_2020_supplemental.pdf)
- KonX paper notes its SPAQ SOS-based reliability estimates were approximated and likely overestimated. — [arXiv 2212.05813](https://arxiv.org/pdf/2212.05813)

### Inferences
- Best-model-vs-MOS agreement is ~0.92 SROCC on KonIQ, and CLIP-IQA zero-shot is ~0.70. The residual disagreement is of order 0.1 to 0.3 in correlation terms, far above any fp16-induced rank change. I estimated this qualitatively; no study states "fp16 noise is below rater noise" explicitly.

### Gaps
- Exact KonIQ split-half SROCC/PLCC and MOS std/range not retrieved (PDF fetch returned binary). SPAQ inter-rater figures not found.

## Embedding noise vs near-duplicate detection

### Takeaway
A min cosine of 0.99906 is a cosine distance of about 9.4e-4, about 1.9% of the owner's 0.05 threshold. Duplicate thresholds in the literature vary by data and model, and no source I found gives CLIP RN50 duplicate/non-duplicate gap data. Flips are boundary effects only.

### Cited Findings
- Published near-duplicate cosine thresholds vary: 0.93 similarity ("common practice", 2026 curation pipeline); 0.86 min similarity (cosine distance cap 0.14); 0.7711 chosen by ROC on medical images. Thresholds are dataset- and model-specific, set from ROC on labelled pairs. — [arXiv 2603.25091](https://arxiv.org/pdf/2603.25091), [arXiv 2608.18957](https://arxiv.org/pdf/2608.18957), [arXiv 2312.07273](https://arxiv.org/pdf/2312.07273), [Morra and Lamberti benchmark](https://iris.polito.it/bitstream/11583/2733022/1/preprint_lq.pdf)

### Inferences
- Arithmetic: distance 0.05 (similarity 0.95) is stricter than the 0.07 to 0.14 distance thresholds above; a perturbation under 1e-3 only changes pair membership for pairs whose distance lies within about 1e-3 of 0.05. Pairs that are real near-duplicates (burst shots, re-exports) typically sit far below 0.05; 16/871 changed groupings suggest a population of borderline pairs, chained through grouping (transitive closure amplifies a single flipped edge).
- The 16 flips are "different", not demonstrably "worse": a pair at 0.0495 vs 0.0505 is a coin flip either way. Whether flips are errors needs human labels on those borderline pairs.

### Gaps
- No source with CLIP RN50 distance histograms of duplicates vs non-duplicates. Owner can plot the distance distribution of the 871 grouped photos and count pairs with |d - 0.05| < 0.001.

## Can one precision be canonical across backends? (fp16 CPU vs GPU/ANE; int8)

### Takeaway
Evidence says no for bit-identity across different hardware paths. CoreML itself states precision varies by hardware and OS version; accumulation order, fused kernels, and fp16 vs fp32 intermediates differ. A deterministic canonical result would need one implementation executed everywhere (e.g. fp32 CPU kernels) rather than "the same precision" on different engines.

### Cited Findings
- Apple coremltools typed-execution guide: NeuralNetwork models: "The CPU guarantees float 32 precision"; "The GPU and NE use float 16 precision"; "The execution precision varies based on the hardware and software versions" because graph partitioning changes. ML Programs: CPU has fp16 for a few ops (e.g. convolution); GPU supports all ops in fp16 and fp32; fp16 typed model may run at fp32 depending on op availability by hardware/software; fp32 typed model always runs fp32 and bars the NE. — [coremltools typed execution](https://apple.github.io/coremltools/docs-guides/source/typed-execution.html)
- Apple forum: same model gave different outputs per computeUnits; ANE capabilities vary by hardware generation and OS version (Apple staff reply); 16-bit weight quantization does not prevent activation overflow. — [Apple forum 689135](https://developer.apple.com/forums/thread/689135)
- Unofficial: GPU keeps fp16 storage but may compute in fp32 (option allowLowPrecisionAccumulationOnGPU); ANE appears to use fp16 throughout. Treat as unverified. — via search summary of [Apple forum 130960](https://developer.apple.com/forums/thread/130960) (not read directly)
- ORT CPU: ARM64 fp16 work I found (MatMulNBits PR #27692/#27820) converts fp16 to fp32 and computes in fp32, i.e. fp16 on CPU often means fp16 storage with fp32 compute, which differs from GPU fp16 execution. I could not confirm MLAS Conv fp16 accumulation. — [ORT PR 27692](https://app.semanticdiff.com/gh/microsoft/onnxruntime/pull/27692/overview)
- ORT int8: x86 U8S8 AVX2/AVX512 saturates (VPMADDUBSW) while VNNI and Arm do not, so int8 results can legitimately differ between CPU architectures running the same model file. — [ORT quantization docs](https://onnxruntime.ai/docs/performance/model-optimizations/quantization.html)

### Inferences
- Integer accumulation is exact and order-independent, so int8 matmul cores can agree bit-for-bit across hardware IF requantization/rounding and graph fusion are identical; in practice runtimes differ (saturation behaviour above, per-engine fusion, fp16 ops around the int8 ones). No source I found shows int8 CPU == GPU == ANE identical outputs.
- fp16 add is non-associative; GPU/ANE reduction order differs from CPU, so bit-identical fp16 is unlikely. This is reasoning, not a measured result.
- If cross-backend determinism matters, the practical path is a single canonical engine (fp32 CPU), and using GPU fp16 as a fast path only where flips are acceptable, or re-verifying borderline items (within ~0.01 of threshold or ~1e-3 of 0.05) on the canonical CPU path.

### Gaps
- No direct experiment of Arm FP16 CPU vs Apple GPU fp16 equality found. Not found: ORT CPU fp16 Conv accumulation semantics. No source checking int8 CPU vs ANE equality.

## Evidence that fp16 is "just different" rather than "worse" for perceptual metrics

### Takeaway
I found no study that directly shows it. Only indirect support: quantization studies report accuracy sometimes improves, so deviations are not systematically one-directional, and the owner's flips are boundary reclassifications.

### Cited Findings
- Quantization sometimes improved CLIP zero-shot accuracy (esp. harder tasks) and calibration in ~40% of evaluations. — [arXiv 2509.21173v4](https://arxiv.org/html/2509.21173v4)

### Inferences
- A test that would settle it for the owner's rule: correlate fp32 and fp16 scores to human labels (SRCC to MOS on KonIQ/SPAQ subset) and compare the two SRCCs with a bootstrap CI. If the difference is within CI, quality is unchanged in the owner's sense even though 8/469 membership flips occur. Not run by me.

### Gaps
- No published perceptual-metric study of fp16 vs fp32 (LPIPS, DISTS, CLIP-IQA) located. Also not searched: MobileCLIP papers, Intel Neural Compressor CLIP results, bf16 eval, OpenCLIP issue tracker.
