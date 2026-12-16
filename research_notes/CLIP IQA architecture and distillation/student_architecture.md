# Student architecture for distilling CLIP-IQA+ (CLIP RN50 embedding + quality score)

## 1. The capacity gap (Mirzadeh TA; Cho & Hariharan)

### Takeaway
Both papers find that a student much smaller than its teacher mimics poorly, and that a bigger teacher is not a better teacher beyond a point. Intermediate "assistant" sizes recover some of the loss, but the gains are small (about 0.4-0.8 pt in the tables read). Neither paper studies embedding regression; both study classification logits.

### Cited Findings
- Mirzadeh et al.: a teacher "can effectively transfer its knowledge to students up to a certain size, not smaller"; an intermediate "teacher assistant" (TA) bridges the gap; also multi-step TA. Tested on CIFAR-10/100 and ImageNet. — [arXiv 1902.03393](https://arxiv.org/abs/1902.03393)
- TAKD Table 1 numbers: CIFAR-100 plain CNN 41.09 (no KD) / 44.57 (KD) / 44.92 (TAKD); CIFAR-100 ResNet 61.37 / 61.41 / 61.82; ImageNet ResNet 65.20 / 66.60 / 67.36. — [TAKD HTML](https://arxiv.org/html/1902.03393v2)
- TA-size effect: the best TA is the one whose accuracy is closest to the average of teacher and student, not the layer-count midpoint. With a fixed student, student accuracy first rises then falls as teacher size grows (ResNet student 8 layers, teacher 110: TA=56 -> 61.47, 32 -> 61.55, 20 -> 61.82, 14 -> 61.5). — [TAKD HTML](https://arxiv.org/html/1902.03393v2)
- Cho & Hariharan: "larger models do not often make better teachers"; small students "are unable to mimic large teachers"; multi-step distillation sequences reported ineffective; stopping the teacher's training early mitigates the gap. — [arXiv 1910.01348](https://arxiv.org/abs/1910.01348)
- Beyer et al. ("patient and consistent teacher"): a ResNet-50 reaches 82.8% ImageNet top-1 via long, function-matching distillation; the abstract says implicit design choices drastically affect results (the specific choices are not in the abstract; per my reading, consistent augmentation of teacher and student inputs is one, but I did not verify that in the full text). — [arXiv 2106.05237](https://arxiv.org/abs/2106.05237)

### Inferences
- INFERENCE: Our teacher (RN50, ~38M-param image tower; open_clip lists 102M total for the full model, 12.22 GFLOPs image) is not large by modern standards. A student of roughly 1/4 to 1/2 the teacher's FLOPs is well within the range where gap papers show no failure. The gap problem bites at ~10x+ reductions.
- INFERENCE: These papers distill softened logits on classification, where the target is low-information. A 1024-d embedding regression target is richer (and has a continuous, cosine-based loss), so the gap findings only loosely transfer. Teacher-assistant sizing is probably unnecessary because the teacher is fixed and the teacher's outputs can be precomputed once on a large unlabeled pool.
- INFERENCE: The "sweet spot" is likely found empirically: train 2-3 student sizes (e.g. ~2, ~4, ~8 GFLOPs at the target resolution) and plot cosine fidelity and score MAE against GFLOPs.

### Gaps
- No exact numbers for the failure threshold in terms of FLOP or param ratio; neither paper gives a rule. Neither paper tests regression-of-embedding distillation.
- I read only abstracts for Cho & Hariharan and Beyer; no per-model numbers.

## 2. Same family or different (CNN->CNN vs CNN->ViT)

### Takeaway
Evidence favours matching or staying close to the teacher's family when using feature/embedding-level matching: hint-style feature losses degrade across families, and OFA-KD had to project to logit space to cope. Gains from cross-architecture methods are modest on ImageNet (<=0.7 pt).

### Cited Findings
- OFA-KD: CKA analysis shows large feature divergence between heterogeneous teacher/student (CNN, Transformer, MLP), making hint-based (intermediate feature) methods ineffective; fix is to project intermediate features into a shared logit space and add adaptive target enhancement. Max gain 8.0% CIFAR-100, 0.7% ImageNet-1K. — [arXiv 2310.19444](https://arxiv.org/abs/2310.19444)
- Cross-Architecture KD (Liu et al.): transfers from Transformer teacher to CNN student by aligning features in two projected spaces (partially cross attention projector + group-wise linear projector) plus multi-view robust training; reported to beat 14 prior methods. No numbers on the abstract page. — [arXiv 2207.05273](https://arxiv.org/abs/2207.05273)
- TinyCLIP: finds "similar architecture and strong performance matter more than raw teacher strength"; inheriting from OpenCLIP ViT-B/32 gives 53.5% vs ViT-H/14 teacher 41.1% for the same student. — [TinyCLIP HTML](https://arxiv.org/html/2309.12314)
- MobileCLIP (a CNN/hybrid student, FastViT-based, trained against CLIP-style teachers) works well in practice, but via contrastive reinforced training on large data, not feature matching. — [MobileCLIP](https://arxiv.org/html/2311.17049v2)

### Inferences
- INFERENCE: Our target is the teacher's final embedding (a function-matching loss), not intermediate features, so the cross-family penalty is smaller than for hint losses. Output-space matching is architecture-agnostic, which is the logic OFA-KD uses.
- INFERENCE: The inductive-bias argument that matters for IQA is locality and resolution behaviour: a conv student has the same translation-equivariant, local-receptive-field behaviour as the RN50 teacher, so reproducing blur/noise responses should be easier. Pure-ViT students with patch embedding (stride 16 or 32) discard sub-patch detail early. I found no paper testing this directly for IQA.
- INFERENCE: Hybrids with conv early stages (MobileOne/FastViT/RepViT, which are conv-heavy) are a reasonable compromise; pure ViTs less so.

### Gaps
- No inductive-bias analysis in the abstracts read; I did not read full OFA-KD or CAKD text.
- No paper found that compares CNN-vs-ViT students specifically for IQA-embedding distillation.

## 3. A thinner copy of the teacher (weight inheritance, pruning)

### Takeaway
TinyCLIP shows inheritance helps strongly in a short-training regime (about +17 pt ImageNet at 1 epoch for a ViT) and includes CLIP RN50 -> ResNet-19M/30M results. But "Rethinking the Value of Network Pruning" finds that with a long enough schedule, scratch training of the pruned architecture matches fine-tuned inherited weights. So inheritance buys speed and sample efficiency more than final ceiling.

### Cited Findings
- TinyCLIP Table 3 (ViT-B/32 compressed 50%, LAION-400M, 1 epoch): no inheritance 37.8% ImageNet top-1; manual inheritance 54.0; automatic (learned masks) 54.9. Table 4 gives a no-inheritance baseline of 36.2 and inheritance 53.5 (+17.3); the two tables disagree (37.8 vs 36.2) on the baseline. — [TinyCLIP HTML](https://arxiv.org/html/2309.12314)
- TinyCLIP, CLIP ResNet-50 teacher: ResNet-30M 59.1% ImageNet (1.3x fewer params, 1.2x throughput); ResNet-19M 56.4% (2.0x throughput), 2.7 pt below the 30M. — [TinyCLIP HTML](https://arxiv.org/html/2309.12314)
- TinyCLIP learned masks pruned the image encoder mostly in width (768 -> 526) and the text encoder mostly in depth. Abstract: weight inheritance trains 1.4-7.8x faster than from scratch; ViT-8M/16 reaches 41.1% ImageNet zero-shot with 8.9% of ViT-B/16 params. — [arXiv 2309.12314](https://arxiv.org/abs/2309.12314)
- Liu et al.: for every state-of-the-art structured pruning method tested, fine-tuning the pruned model gave "comparable or worse" results than training the pruned architecture from random init; the pruned architecture matters more than the inherited weights. — [arXiv 1810.05270](https://arxiv.org/abs/1810.05270)
- Affinity mimicking added +2.1 pt in TinyCLIP (53.4 -> 55.5) at 1 epoch. — [TinyCLIP HTML](https://arxiv.org/html/2309.12314)

### Inferences
- INFERENCE: A thinned RN50 (say 0.5x width, fewer blocks in layer3) initialised from teacher weights is the lowest-risk option for fidelity. The teacher's own features for low-level cues (stem, layer1-2) are preserved, which matters for IQA. Expect the clearest benefit with small training budgets (a single Mac/MPS).
- INFERENCE: With a long schedule and a large unlabeled pool, scratch training of a modern efficient architecture can match it (Liu et al.), but Liu et al. used classification; I found no embedding-distillation evidence.
- INFERENCE: Because the thinned copy stays a ResNet with attention pool, ONNX export is trivial (plain Conv/BN/ReLU/MatMul), and the positional-embedding-free head carries over unchanged.

### Gaps
- No ablation of inheritance vs scratch for ResNet specifically in TinyCLIP (scratch comparison only for ViT in the tables read).
- No numbers for fidelity (cosine) rather than classification accuracy.

## 4. Quality sensitivity (low-level cues, resolution, augmentation, IQA distillation)

### Takeaway
IQA work consistently finds that resizing to 224 destroys the quality signal and that CLIP-IQA only works at native resolution (the reason for removing the positional embedding). Standard KD augmentations such as resize/crop plausibly corrupt it. Anti-aliased downsampling is already in CLIP RN50, so the student should preserve it.

### Cited Findings
- CLIP RN50 uses ResNet-D modifications, "antialiased rect-2 blur pooling from Zhang", and replaces global average pooling with attention pooling. — [CLIP, ar5iv](https://ar5iv.labs.arxiv.org/html/2103.00020)
- Zhang (anti-aliased CNNs): max-pool/strided conv ignore the sampling theorem; low-pass filtering before downsampling improves ImageNet accuracy for ResNet, DenseNet, MobileNet and improves stability and robustness to corruptions; naive insertion hurts, so it must be integrated correctly. — [arXiv 1904.11486](https://arxiv.org/abs/1904.11486)
- CLIP-IQA: resizing/cropping can add distortions that change the score and makes the model insensitive to resolution; removing positional embedding beat interpolating it (KonIQ SROCC 0.695 vs 0.682; LIVE-itW 0.612 vs 0.583 per the page reading). CLIP-IQA+ learns prompts (CoOp) with the backbone frozen; KonIQ SROCC/PLCC 0.895/0.909, LIVE-itW 0.805/0.832, SPAQ 0.864/0.866. — [CLIP-IQA, ar5iv](https://ar5iv.labs.arxiv.org/html/2207.12396)
- MobileIQA: student MobileNetV3-large-100 (teacher MobileViTV2-200); feature MSE on three opinion features plus score MSE with weight 2; 100 GMACs at 3840x2160 vs teacher 1199 G (91.7% less); student validation SRCC 0.775 vs teacher 0.777 (KRCC .582/.585). Authors state resizing high-res images to low resolution causes "substantial loss of detailed information"; resolution gains flattened between 1271x820 and 1907x1231. The paper has an internal inconsistency (Table 7 SRCC 0.755 vs Table 1 0.775). — [MobileIQA](https://arxiv.org/html/2409.01212v1)
- DP-IQA: diffusion-prior teacher distilled into a lightweight EfficientNet CNN student with MSE on feature maps plus ground-truth supervision (per search snippet only). — [arXiv 2405.19996](https://arxiv.org/html/2405.19996v5)
- LEAF (MLLM teacher -> lightweight regressor on unlabeled images, then small MOS calibration) and a CLIP-based IQA vision-language distillation paper exist (snippets only; I could not read the latter, its PDF was not parseable). — [LEAF](https://arxiv.org/html/2601.20689), [VL distillation](https://arxiv.org/pdf/2507.15680)
- Common pattern across these: a large teacher distilled into a small CNN/MobileNet-style student. (Search summary; not an exhaustive survey.)

### Inferences
- INFERENCE: Preserve the teacher's recipe: ResNet-D stem with the 3-conv stem, blur-pool before stride, and no early aggressive downsampling. The student should not use a 16x16 patchify stem or a 7x7 stride-2 + maxpool without blur.
- INFERENCE: Augmentations. Color jitter changes exposure and saturation, which changes the teacher's quality score; blur/noise augmentations change the signal itself. But because the target is the teacher's output on the same augmented image, any augmentation is legitimate as long as the teacher sees the exact same augmented pixels (function matching; consistent with Beyer et al.). The corrupting case is resizing, which both changes quality and alters what the student sees. Use random crops at native pixel scale (no resampling), flips, and photometric changes only if the teacher is run on the augmented image. Resize-based augmentation should be avoided or limited to teacher-consistent cases.
- INFERENCE: Training resolution should match deployment resolution (or tile native-resolution crops of, say, 384-512 px); conv students trained on crops transfer to larger inputs, but the attention-pool head is trained with global context and should be fine-tuned at the deployment resolution. A teacher-in-the-loop pipeline can generate unlimited labels, so the labeled-data limit of MobileIQA does not apply.

### Gaps
- No paper found that tests whether specific KD augmentations (RRC, color jitter, blur) degrade IQA-distillation fidelity; the augmentation analysis above is reasoning, not evidence.
- Did not find a paper directly distilling CLIP-IQA+ or CLIP RN50 to a student for IQA.

## 5. Attention pooling and arbitrary resolution

### Takeaway
CLIP-IQA removes the positional embedding so the RN50 can accept any resolution, and that beat interpolation. Keeping an attention-pool head without positional embedding is therefore the most direct way to match the teacher; the student's backbone must output a spatial feature map in an equivalent channel space.

### Cited Findings
- CLIP-IQA: ResNet variant depends less on positional embedding; they remove it for arbitrary-size inputs; removal outperformed interpolation. — [CLIP-IQA PDF/HTML](https://ar5iv.labs.arxiv.org/html/2207.12396); search summary at [arXiv 2207.12396](https://arxiv.org/pdf/2207.12396)
- pyiqa implementation defaults to RN50 with `pos_embedding=False`. — [pyiqa source](https://iqa-pytorch.readthedocs.io/en/latest/_modules/pyiqa/archs/clipiqa_arch.html)
- CLIP replaces global average pooling with attention pooling. — [CLIP](https://ar5iv.labs.arxiv.org/html/2103.00020)

### Inferences
- INFERENCE: Student design: backbone -> 1x1 projection to the teacher's attention-pool input width (2048 for RN50) -> a copy of the attention-pool layer (initialised from the teacher's weights, which are small compared to the backbone) -> 1024-d output. This keeps the head's arbitrary-resolution behaviour and lets you inherit the output projection, so the score head (fixed text vectors, sigmoid of dot product) is reproduced with no new layers.
- INFERENCE: Attention pool cost is O(HW) in tokens with no positional embedding, so it is cheap relative to the backbone at the output stride of 32; ONNX export of the multi-head attention with dynamic spatial size needs a dynamic-axes test (I did not verify this).
- INFERENCE: Because the score is a sigmoid of embedding dot text vectors, a student with high cosine to the teacher embedding gives a score error bounded by the angle error; train with both a cosine/MSE embedding loss and a score MAE term (MobileIQA's loss pairs feature MSE with score MSE).

### Gaps
- No source on how the student's dynamic-shape ONNX export of attention pooling behaves in ORT C++/CoreML EP.
- Source on exact attention-pool head parameter share not found.

## 6. Candidate small backbones (params, compute, latency)

### Takeaway
On Apple devices the reparameterised conv-hybrid families (MobileOne, FastViT, RepViT) report 0.8-1.9 ms iPhone 12 latency at 224 with 71-80%+ ImageNet top-1, beating MobileNet-class models at equal latency. Plain ResNet-18/34 are the easiest to export and the closest to the teacher but are heavier per accuracy. All latencies below are iPhone (Core ML), not M-series or ONNX Runtime, so they are not directly transferable.

### Cited Findings
Reference teacher: open_clip lists RN50 (image tower at 224) at 12.22 GFLOPs; total (image+text) params 102.01M. — [open_clip model_profile.csv](https://raw.githubusercontent.com/mlfoundations/open_clip/main/docs/model_profile.csv)

| Backbone | Params | Compute | Latency / accuracy (as reported) | Source |
|---|---|---|---|---|
| MobileOne S0-S4 | not on page | not on page | iPhone 12 Pro 0.79 / 0.89 / 1.18 / 1.53 / 1.86 ms; top-1 71.4 / 75.9 / 77.4 / 78.1 / 79.4 | [ml-mobileone](https://github.com/apple/ml-mobileone) |
| FastViT T8 / T12 / S12 / SA12 / SA24 / SA36 / MA36 | not on page | not on page | iPhone 12 Pro 0.8 / 1.2 / 1.4 / 1.6 / 2.6 / 3.5 / 4.6 ms; top-1 76.2 / 79.3 / 79.9 / 80.9 / 82.7 / 83.6 / 83.9 (distilled: 77.2 ... 84.6) | [ml-fastvit](https://github.com/apple/ml-fastvit) |
| MobileCLIP image encoders (MCi) S0 / S1 / S2 / B | 11.4 / 21.5 / 35.7 / 86.3 M | not given | image latency 1.5 / 2.5 / 3.6 / 10.4 ms (iPhone 12 Pro Max per paper; the repo table does not name the device) | [ml-mobileclip](https://github.com/apple/ml-mobileclip) |
| RepViT M0.9 / M1.0 / M1.1 / M1.5 / M2.3 | 5.1 / 6.8 / 8.2 / 14.0 / 22.9 M | not given | iPhone 12 (Core ML, Xcode 14) 0.9 / 1.0 / 1.1 / 1.5 / 2.3 ms; top-1 (300e) 78.7 / 80.0 / 80.7 / 82.3 / 83.3 | [RepViT repo](https://github.com/THU-MIG/RepViT) |
| EfficientFormer L1 / L7 | not on page | not given | iPhone 12 (CoreML) 1.6 / 7.0 ms; top-1 79.2 / 83.3; L1 matches MobileNetV2x1.4 latency (74.7% top-1) | [arXiv 2206.01191](https://arxiv.org/abs/2206.01191) |
| MobileNetV3-large-100 | 5.5 M (5.48 M) | 0.23 GMACs at 224 (timm CPU benchmark CSV) | top-1 75.77 (older timm) / 76.31 (ra4) | [timm results](https://huggingface.co/docs/timm/results); [CPU CSV](https://huggingface.co/datasets/datacomp/ImageNetTraining60.0-frac-1over64/blob/main/pytorch-image-models/results/benchmark-infer-fp32-nchw-pt221-cpu-i9_10940x-dynamo.csv) |
| EfficientNet-B0 | 5.3 M | 0.4 GMACs | top-1 77.70 (224, older timm) | [timm B0 card](https://huggingface.co/timm/efficientnet_b0.ra4_e3600_r224_in1k/blame/main/README.md); [timm results](https://huggingface.co/docs/timm/results) |
| ResNet-34 | 21.8-22 M | not found | top-1 75.11 at 224 (older), 78.95 at 288 (ra4) | [timm results](https://huggingface.co/docs/timm/results) |
| ResNet-18 | 11.69 M | not found | not found for plain resnet18; resnet18d 72.26 | [timm results](https://huggingface.co/docs/timm/results) |

- MobileCLIP: MCi is FastViT-based; MCi2 3.6 vs FastViT-MA36 4.3 latency (units not stated) with zero-shot 60.0 vs 58.9; MobileCLIP-S0 is ~5x faster and 3x smaller than ViT-B/16 CLIP at the same average accuracy. — [MobileCLIP](https://arxiv.org/html/2311.17049v2)
- Reparameterisation: MobileOne/FastViT train multi-branch, then `reparameterize_model(model)` after `eval()` for inference, with fused checkpoints published (MobileOne page lists CoreML, not ONNX). RepViT: `utils.replace_batchnorm(model)`; the repo documents Core ML export, not ONNX. — [ml-mobileone](https://github.com/apple/ml-mobileone), [ml-fastvit](https://github.com/apple/ml-fastvit), [RepViT](https://github.com/THU-MIG/RepViT)
- MobileIQA's MobileNetV3 student: 100 GMACs at 4K and 3636 ms (1271x820, FP16, single CPU on a Xiaomi 10S), slower than a crops-based HyperIQA at 1907x1231 (6465 ms vs 5762 ms for 25 crops at 224). — [MobileIQA](https://arxiv.org/html/2409.01212v1)
- TinyCLIP's pruned CLIP RN50 students: 30M (1.2x throughput) and 19M (2.0x throughput). — [TinyCLIP HTML](https://arxiv.org/html/2309.12314)

### Inferences
- INFERENCE (ONNX friendliness): ResNet, MobileNetV3, EfficientNet are plain ops in ONNX; reparameterised MobileOne/RepViT/FastViT collapse to plain conv at export (good for ORT), but I found no statement in the sources that export to ONNX is supported or tested, and FastViT's attention stages (SA/MA) include MHSA that may be less efficient in ORT's CoreML EP. Test before committing.
- INFERENCE (candidates): (a) thinned RN50 with inheritance (closest family, lowest risk); (b) MobileOne-S1/S2 (pure conv after reparam; cheapest, 0.9-1.2 ms); (c) RepViT-M1.0/M1.1; (d) ResNet-18/34-D with blur-pool as a robust baseline. MobileNetV3/EfficientNet-B0 have very low FLOPs but depthwise/SE/hard-swish ops are often not efficient on Apple GPUs/ANE, and MobileIQA shows MobileNetV3 can work for IQA; treat as baselines.
- INFERENCE: Latencies are 224x224 on iPhone; at native photo resolution (e.g. 1-2 MP) compute scales by ~20-40x, so ranking by FLOPs at the real deployment resolution matters more than the 224 numbers.

### Gaps
- No M-series latency or ONNX Runtime latency for any candidate; all device numbers are iPhone 12-class Core ML.
- Param/FLOP numbers missing for MobileOne, FastViT, EfficientFormer, ResNet-18/34 from the pages read.
- No measured ONNX export friendliness evidence.

## 7. What the CLIP image encoder spends compute on, and where a student can save

### Takeaway
I found no sourced per-stage FLOPs breakdown for CLIP RN50. Only the total is sourced (12.22 GFLOPs at 224). The breakdown below is general ResNet-50 knowledge and is INFERENCE.

### Cited Findings
- CLIP RN50 image tower: 12.22 GFLOPs at 224 (open_clip counts FLOPs, so it is roughly twice the commonly quoted ~4.1 GMACs for ResNet-50 plus the attention pool and a 3-conv stem). — [open_clip model_profile.csv](https://raw.githubusercontent.com/mlfoundations/open_clip/main/docs/model_profile.csv)
- RN50 vs RN101: 12.22 vs 19.54 GFLOPs; ViT-B/32: 8.82. — same source
- TinyCLIP learned pruning of image encoder reduced width (768 -> 526) rather than depth. — [TinyCLIP HTML](https://arxiv.org/html/2309.12314)

### Inferences
- INFERENCE (from general ResNet-50 structure, not sourced here): the four bottleneck stages each cost a similar share (roughly 15-30% each, with stage 3 with 6 blocks the largest), the stem and 7x7 (here three 3x3 convs) at full resolution cost proportionally more activations/memory than FLOPs, and the attention pool is a small share. At high input resolution the early high-resolution stages dominate memory bandwidth and latency on Apple GPU/ANE.
- INFERENCE: Savings come from (1) width reduction in stages 3-4 (the 1024/2048-channel layers, where parameters concentrate; TinyCLIP's finding that the image tower is better pruned by width supports this), (2) reducing blocks in stage 3, and (3) lowering the input resolution if the fidelity target allows it. Do not cut the stem and stage 1-2 first, since those carry the blur/noise cues; profile by ablating one stage at a time and measure cosine/score drop on a held-out set.
- INFERENCE: A good experiment order: profile the teacher per stage in PyTorch (fvcore or torch profiler) and with ORT on the Mac, then measure the fidelity cost of each candidate cut.

### Gaps
- No sourced per-stage breakdown. Needs a measurement (fvcore/torch profiler) on the actual teacher at the real deployment resolution.

## Overall recommendation (INFERENCE)
1. First candidate: thinned CLIP RN50 (narrower stages 3-4, fewer layer3 blocks), stem/blur-pool/attention-pool head and output projection inherited from teacher, input 1024-d targets and scores pre-computed from the teacher at native resolution.
2. Second candidate: a reparameterisable conv hybrid (MobileOne-S1/S2 or RepViT-M1.0) with a 1x1 projection into a copied attention-pool head; train from scratch or ImageNet-initialised.
3. Loss: cosine plus MSE on embedding, MAE on score; teacher is run on exactly the augmented pixels the student sees; avoid resize augmentations; fine-tune at deployment resolution.
4. Evaluate by cosine-grouping agreement and score MAE/SRCC against the teacher, not ImageNet accuracy.

## Not checked / could not determine
- No M-series, ONNX Runtime or MPS-training measurements for anything.
- Full text of OFA-KD, CAKD, Cho & Hariharan, Beyer et al., MobileOne/FastViT/RepViT/EfficientFormer papers not read; only abstracts/repo pages.
- Whether KD augmentations hurt IQA fidelity: no direct evidence found.
- Open-clip's RN50 12.22 figure was taken from a fetch summary of the CSV (the fetch tool's note said the table has a different column layout than I asked about); verify the column meaning before quoting it as GFLOPs.
