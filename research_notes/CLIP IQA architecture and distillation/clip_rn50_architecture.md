# CLIP RN50 image encoder (ModifiedResNet): architecture, rationale, and this project's model

Sources abbreviated: [CLIP] = [Radford et al. 2021](https://arxiv.org/abs/2103.00020), full text read from the arXiv PDF; [model.py](https://raw.githubusercontent.com/openai/CLIP/main/clip/model.py); [pyiqa clip_model.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clip_model.py); [pyiqa clipiqa_arch.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clipiqa_arch.py); [CLIP-IQA](https://ar5iv.labs.arxiv.org/html/2207.12396). "ONNX" = local inspection of `backend/models/clipiqa_img.onnx` with Python `onnx` (installed into a scratch venv, project untouched). Note: WebFetch paraphrases pages rather than quoting verbatim, so per-layer channel numbers in the first section are from the fetched code summary plus ONNX checks, and flagged where only recalled.

## 1. Layer-by-layer structure of CLIP RN50 and what differs from standard ResNet-50

### Takeaway
CLIP RN50 is a ResNet-50 (blocks 3,4,6,3, width 64 -> 2048 channels, total stride 32) with a 3-conv stem, average-pool downsampling instead of strided convs/max-pool, and a single-layer multi-head attention pool (32 heads, 2048-d, output 1024) in place of global average pooling. About 38.3M image-tower parameters, about 12.2 GFLOPs (open_clip's count) at 224x224.

### Cited Findings
- CLIP says RN50 was chosen "due to its widespread adoption and proven performance", with modifications from ResNet-D (He 2019), antialiased rect-2 blur pooling (Zhang 2019), and attention pooling replacing global average pooling — [CLIP s2.4](https://arxiv.org/abs/2103.00020)
- Attention pool: "a single layer of transformer-style multi-head QKV attention where the query is conditioned on the global average-pooled representation of the image" — [CLIP s2.4](https://arxiv.org/abs/2103.00020)
- Table 19 (RN50 row): embedding dim 1024, input resolution 224, blocks (3, 4, 6, 3), ResNet width 2048, learning rate 5e-4; paired text transformer width 512, 12 layers, 8 heads — [CLIP App. F, Table 19](https://arxiv.org/abs/2103.00020)
- model.py: ModifiedResNet stem is three 3x3 convs (BN+ReLU each, first at stride 2) followed by AvgPool2d(2), not 7x7 conv + max-pool; four stages with widths w, 2w, 4w, 8w (bottleneck expansion 4); final feature dim = width*32; AttentionPool2d sized to input_resolution//32 — [model.py](https://raw.githubusercontent.com/openai/CLIP/main/clip/model.py), [pyiqa copy](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clip_model.py)
- model.py Bottleneck: all convs stride 1; if stride>1, AvgPool2d(stride) runs after the 3x3 conv; the shortcut is AvgPool2d(stride) then a stride-1 1x1 conv + BN — [model.py](https://raw.githubusercontent.com/openai/CLIP/main/clip/model.py)
- AttentionPool2d: flattens H*W tokens, prepends their mean as token 0, adds learned positional embedding of length (res/32)^2+1, runs nn.MultiHeadAttention-style F.multi_head_attention_forward with query = mean token only (output is just the first token), then output projection to output_dim — [model.py](https://raw.githubusercontent.com/openai/CLIP/main/clip/model.py)
- Heads: for ResNet, vision_heads = vision_width*32//64 = 2048/64 = 32 heads (head_dim 64); embed_dim from text_projection's second dim (1024 for RN50) — [model.py CLIP.__init__ / build_model](https://raw.githubusercontent.com/openai/CLIP/main/clip/model.py)
- Concrete RN50 sizes: layers (3,4,6,3), base width 64, grid 7x7 at 224 so positional embedding is 50 x 2048, c_proj 2048 -> 1024 (the last verified: ONNX initializer `clip.visual.attnpool.c_proj.weight [1024, 2048]`)
- Params/FLOPs at 224x224: RN50 total 102.01M, image tower 38.32M, text tower 63.69M; GFLOPs total 18.18, image 12.22, text 5.96. ViT-B-32: total 151.28M, image 87.85M, 8.82 image GFLOPs — [open_clip model_profile.csv](https://raw.githubusercontent.com/mlfoundations/open_clip/main/docs/model_profile.csv)
- The ONNX file has 38,189,927 initializer elements (BatchNorm appears folded into Conv by the exporter, which explains a count slightly below 38.32M) — ONNX inspection
- Stem and downsample ops confirmed in ONNX: first conv is 3x3 stride 2, the next two 3x3 stride 1; 8 AveragePool nodes (kernel 2x2 except a 1x1 identity in layer1's shortcut) — ONNX inspection

### Inferences
- INFERENCE: stem channel counts are width/2, width/2, width = 32, 32, 64 (recalled from model.py, not independently confirmed by the fetch); trace spatial sizes at 224: stem conv1 112, avgpool 56, layer1 56 (256 ch), layer2 28 (512), layer3 14 (1024), layer4 7 (2048), attention pool takes 49 tokens + 1 mean token.
- INFERENCE: open_clip's "GFLOPs" is very likely 2x multiply-accumulates (torchvision RN50 is about 4.1 GMACs; CLIP's ResNet-D plus 3-conv stem plus attnpool is heavier), but I did not verify how open_clip counts. Treat 12.22 as an upper-style figure and compare only within the same table.
- INFERENCE: since the attention-pool query is only the mean token, the layer costs about O(HW * 2048^2) for K/V projections, so it is not negligible at large inputs (K and V projections run on every token).

### Gaps
- Exact stem channel numbers not confirmed from a primary quote this run (fetch tool refused verbatim code).
- Whether open_clip FLOPs are MACs or 2*MACs not established.

## 2. What OpenAI said about each choice, and what prior work says each buys

### Takeaway
OpenAI gave no rationale for the modifications beyond citing the papers; the paper only says RN50 was chosen for adoption and track record. Prior work: ResNet-D/C gave about +1% ImageNet top-1 for about 13% more FLOPs; rect-2 blur pooling adds shift-stability and a little accuracy; attention pooling has no CLIP-specific ablation.

### Cited Findings
- OpenAI states only: ResNet-50 used "due to its widespread adoption and proven performance"; the edits are "ResNet-D improvements" and "antialiased rect-2 blur pooling"; no ablation of these changes is in the paper — [CLIP s2.4](https://arxiv.org/abs/2103.00020)
- 3-conv stem (ResNet-C): a 7x7 conv costs about 5.4x a 3x3 conv, so He et al. replace it with three 3x3 convs — [Bag of Tricks via ar5iv](https://ar5iv.labs.arxiv.org/html/1812.01187)
- Avg-pool before the 1x1 shortcut (ResNet-D): the original stride-2 1x1 shortcut conv "ignores" three quarters of the input; ResNet-D adds 2x2 avg pool stride 2 first and makes the conv stride 1. ResNet-B moves stride to the 3x3 conv for the same reason — [Bag of Tricks](https://ar5iv.labs.arxiv.org/html/1812.01187)
- Bag of Tricks Table 5 (ImageNet): ResNet-50 3.8 GFLOPs 76.21% top-1; -B 4.1 G 76.66; -C 4.3 G 76.87; -D 4.3 G 77.16; all about 25M params — [Bag of Tricks](https://ar5iv.labs.arxiv.org/html/1812.01187)
- Antialiasing: strided conv, max-pool and avg-pool ignore the sampling theorem and lose shift-equivariance; fix is a low-pass filter immediately before subsampling. Filters: Rect-2 (box, like average pooling), Tri-3, Bin-5. On ResNet-50 filtering improved accuracy +0.7 to +0.9 points; shift consistency +0.8 (Rect-2), +1.7 (Tri-3), +2.1 (Bin-5); ImageNet-C mCE 60.6 (baseline) -> 59.5 (Rect-2) -> 58.4 (Tri-3) -> 58.1 (Bin-5) — [Zhang 2019](https://ar5iv.labs.arxiv.org/html/1904.11486)
- The model.py implementation pools by AvgPool2d(stride) after the 3x3 conv in strided bottlenecks, which is exactly a Rect-2 blur (2x2 box) then stride-2 subsample — [model.py](https://raw.githubusercontent.com/openai/CLIP/main/clip/model.py)

### Inferences
- INFERENCE: avg-pool in the stem and shortcuts means every downsample is a box-filter anti-aliased step, so CLIP RN50 responds more smoothly to small shifts and likely to fine-scale noise/blur than a max-pool ResNet; this is relevant to a student, which should avoid plain strided convs if it wants the same sensitivity.
- INFERENCE: OpenAI's attention-pool motivation is probably that a transformer-style readout fits a transformer text tower and lets the pooled vector be content-dependent, but no source states this. Treat as unsupported.
- INFERENCE: the 1024 output dim is simply the chosen joint-embedding size for RN50 (RN101 is 512, RN50x4 640, RN50x16 768, RN50x64 1024, ViT-B/32 512), apparently scaled with width; no rationale published.

### Gaps
- No OpenAI statement of why 32 heads, why 1024-d, or why attention pool beats average pooling; no ablation found.
- The exact Zhang 2019 baseline ImageNet accuracy was not given in the fetched summary.

## 3. Training

### Takeaway
Contrastive InfoNCE-style symmetric loss over 400M image-text pairs (WIT), 32 epochs, batch 32,768, 224px for RN50, learnable temperature initialised to 0.07 and clipped at 100.

### Cited Findings
- Dataset: 400 million (image, text) pairs from the public internet, built from 500,000 queries ("WIT") — [CLIP s2.2](https://arxiv.org/abs/2103.00020)
- Objective: predict which caption pairs with which image in the batch; pseudocode: `I_e = l2_normalize(I_f @ W_i)`, `T_e = l2_normalize(T_f @ W_t)`, `logits = I_e @ T_e.T * exp(t)`, loss = mean of image-axis and text-axis cross entropy — [CLIP Fig. 3](https://arxiv.org/abs/2103.00020)
- Linear projection only (no non-linear projection head); only augmentation is random square crop from resized images — [CLIP s2.3](https://arxiv.org/abs/2103.00020)
- Temperature: "directly optimized ... as a log-parameterized multiplicative scalar", initialised to the equivalent of 0.07, clipped so logits are never scaled by more than 100 — [CLIP s2.3, s2.5, Table 18](https://arxiv.org/abs/2103.00020)
- Hyperparameters: 32 epochs, batch 32,768, Adam with decoupled weight decay 0.2, cosine schedule, 2000 warm-up iterations, beta2 0.999 (ResNet), eps 1e-8 (ResNet), mixed precision, gradient checkpointing, sharded similarity computation — [CLIP s2.5, App. F Table 18](https://arxiv.org/abs/2103.00020)
- Logit scale in code: learnable scalar `logit_scale = log(1/0.07)` at init (exp = 14.29); forward uses `logit_scale.exp() * image_feat @ text_feat.T` on L2-normalised features — [model.py](https://raw.githubusercontent.com/openai/CLIP/main/clip/model.py), [pyiqa clip_model.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clip_model.py)
- Compute: largest ResNet (RN50x64) 18 days on 592 V100s; ViT-L/14 12 days on 256 V100s. RN50 training time not stated in what I read — [CLIP s2.5](https://arxiv.org/abs/2103.00020)

### Inferences
- INFERENCE: the released RN50 weights have logit_scale at its cap: the project ONNX holds `clip.logit_scale = 4.60517` (exp = 100.0000064), see section 6.

### Gaps
- Number of V100 days for RN50 specifically not found.

## 4. Embedding properties relevant to distillation

### Takeaway
The embedding is the output of a linear projection then L2 normalisation, so it lies on the unit sphere and only direction matters; similarity is dot product = cosine. Final-layer CLIP features are reported to favour semantics over low-level quality (blur/noise); I found no source that compares layers directly.

### Cited Findings
- Image and text embeddings are L2-normalised before the dot product; `encode_image` itself returns un-normalised features, normalisation is in `forward` — [model.py / pyiqa copy](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clip_model.py)
- CLIP-IQA scores an image by a two-way softmax over cosine similarities to an antonym prompt pair ("Good photo." / "Bad photo."); the paper notes single prompts correlate poorly and pairing helps — [CLIP-IQA](https://ar5iv.labs.arxiv.org/html/2207.12396)
- A cited related paper argues that off-the-shelf CLIP "focus more on high-level semantics than low-level" characteristics such as noise and blur, and that L2 normalisation discards feature magnitude, which is more discriminative under heavy distortion — [Magnitude-Aware CLIP for NR-IQA](https://arxiv.org/html/2511.09948v3) (found through search snippet; claim not read in full)
- CLIP-IQA also reports the ResNet variant works better than ViT once positional embeddings are removed (see section 6) — [CLIP-IQA](https://ar5iv.labs.arxiv.org/html/2207.12396)

### Inferences
- INFERENCE: for a distillation student, matching the unit-norm 1024-d output with cosine loss (or L2 on normalised vectors) is the natural objective; matching the dot-products with the two fixed text vectors is what the quality score depends on (see section 6).
- INFERENCE: because quality is in a low-level-sensitive direction subspace after the pre-pool layers, a student that only imitates semantics could lose blur sensitivity; consider supervising intermediate stage features (layer2/layer3) or the score directly. This is my reasoning, not a published result.

### Gaps
- No direct study of which CLIP RN50 layers carry blur/noise vs semantic information was found (one search; only motivation statements).
- Magnitude paper details not fetched.

## 5. RN50 vs ViT-B/32 in CLIP

### Takeaway
RN50 is the smaller and weaker-semantic model on benchmarks (zero-shot ImageNet 59.6 vs 63.2; linear-probe ImageNet 73.3 vs 76.1) but has convolutional inductive bias which makes it much more usable at arbitrary resolution without positional embeddings (the CLIP-IQA finding).

### Cited Findings
- Zero-shot ImageNet: RN50 59.6, ViT-B/32 63.2 (last column, Table 11) — [CLIP App. Table 11](https://arxiv.org/abs/2103.00020)
- Linear probe ImageNet: RN50 73.3, ViT-B/32 76.1 (last column, Table 10) — [CLIP App. Table 10](https://arxiv.org/abs/2103.00020)
- Compute: RN50 image tower 38.32M params, 12.22 GFLOPs; ViT-B/32 image tower 87.85M params, 8.82 GFLOPs at 224 — [open_clip model_profile.csv](https://raw.githubusercontent.com/mlfoundations/open_clip/main/docs/model_profile.csv)
- ViT-B/32 embedding 512-d, width 768, 12 layers, 12 heads, patch 32 at 224; ViT adds an extra LayerNorm on combined patch+position embeddings — [CLIP Table 19 / s2.4](https://arxiv.org/abs/2103.00020)
- CLIP-IQA on KonIQ-10k (SROCC/PLCC): RN50 vanilla pos-emb 0.383/0.429; RN50 interpolated 0.682/0.690; RN50 removed 0.695/0.727; ViT-B/32 interpolated 0.634/0.643; ViT-B/32 removed 0.391/0.374. Authors adopt RN50 for all experiments — [CLIP-IQA](https://ar5iv.labs.arxiv.org/html/2207.12396)

### Inferences
- INFERENCE: RN50 has about 2.3x fewer image params but about 1.4x more FLOPs than ViT-B/32 at 224; at the project's larger inputs (up to 768) the RN50 cost grows roughly with pixel count (about 11.8x pixels over 224^2 for a 768x768-area input; the project resizes to long side 768).

### Gaps
- Other known behavioural differences (texture vs shape bias, typographic attacks) not researched this run.

## 6. This project's actual model

### Takeaway
It is pyiqa's `clipiqa+` (RN50, learned 2-prompt text vectors baked in), exported to ONNX taking raw RGB 0..1 at a variable size with long side at most 768; the positional embedding is removed (not interpolated); outputs `score` and a 1024-d unit-norm `embed`.

### Cited Findings (all local, read-only)
- Input: `image`, shape `[1, 3, h, w]` float, h and w dynamic; ONNX inspection confirms `in image [1, 3, 'h', 'w']`. Export script traced with a 768x576 dummy and dynamic axes 2 and 3 — `backend/tools/export_clipiqa.py:44-46`
- Preprocessing in C++: no centre crop and no fixed 224. If the long side is above 768 it is area-averaged (box filter over the covered input block) down so the long side is 768, aspect preserved; if the long side is 768 or less it is passed at native size, no upscale. Pixels are RGB bytes /255 into planar CHW floats — `backend/src/judge/clip/clip.cpp:30, 88-133` (kSide=768 at line 30)
- Mean/std normalisation is inside the graph: ONNX initializers `mean = [0.48145467, 0.4578275, 0.40821072]`, `std = [0.26862955, 0.2613026, 0.2757771]` (the standard OpenAI CLIP values), applied as `(x-mean)/std` — `export_clipiqa.py:35`, ONNX inspection
- Outputs (ONNX inspection): `score` shape `[batch, 1]` and `embed` with unspecified shape (runtime `[1, 1024]`). The C++ requests both by name and copies the element count of `embed` (1024) — `clip.cpp:53-76`; `clip.h:10-13`
- `embed` is the tensor `/clip/Div_output_0`, which the exporter renames; per export comment it is the unit-length 1024 vector (image features divided by their norm) — `export_clipiqa.py:47-56`. The graph has `Div` ops (4) and the assert guarantees the tensor exists. I did not execute the graph to check unit length numerically.
- Positional embedding: pyiqa's `CLIPIQA` has `pos_embedding=False` by default, and `AttentionPool2d` only interpolates (bicubic) and adds the positional embedding when the flag is true; when false it adds nothing — [pyiqa clipiqa_arch.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clipiqa_arch.py), [pyiqa clip_model.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clip_model.py). The export passes `net.pos_embedding` (`export_clipiqa.py:37`). The ONNX contains no initializer shaped like the 50x2048 positional table (checked by listing 2048-wide tensors). So: **removed, not interpolated**. Note the project's graph attnpool still has K/Q/V (2048x2048 MatMuls) and `c_proj [1024, 2048]`.
- Score computation: `logits = logit_scale.exp() * cos(img_embed, text_vectors)` for 2 text vectors (good, bad), reshape to (N, -1, 2), softmax over the pair, take the "good" probability, mean over prompt pairs (here 1 pair) — `export_clipiqa.py:36-39`; ONNX holds `clip.logit_scale = 4.60517` (exp = 100.0), and graph has Softmax nodes (2). So `score = e^{100 c_good} / (e^{100 c_good} + e^{100 c_bad})` = sigmoid(100 * (c_good - c_bad)), where c are cosines with the baked-in vectors. Header comment calls the score "blur score 0-1, lower = blurrier" — `clip.h:11`
- The 2 text vectors are the learned CLIP-IQA+ prompts (CoOp, 16 context tokens, "Good photo."/"Bad photo."), passed through the frozen text tower once and baked in — `export_clipiqa.py:12-14, 24`; [pyiqa clipiqa_arch.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clipiqa_arch.py), [CLIP-IQA](https://ar5iv.labs.arxiv.org/html/2207.12396) (SGD lr 0.002, 100k iterations, batch 64, MSE on KonIQ-10k, network weights fixed)
- Graph size: 298 nodes, opset 17; op counts: Conv 55, Relu 51, AveragePool 8, MatMul 6, Softmax 2 (ONNX inspection). File is 152,814,132 bytes (`ls -la`); 38,189,927 fp32 elements x 4 bytes = 152.76 MB, so the file is the image tower only (no text tower) plus small buffers.

### Inferences
- INFERENCE: with positional embedding removed, the attention pool becomes permutation-invariant over spatial tokens: the output depends on the set of 2048-d features, not on where they sit, so any resolution works and the student only needs the feature map statistics to match. With the original 224 training, the model sees 49 tokens; at 768x576 about 24x18=432 tokens, a very different token count that the weights were never trained on. The project therefore gets a resolution-dependent embedding: a student distilled from this encoder must be trained on the same variable-size inputs (or the same resize rule), not on 224 crops.
- INFERENCE: the sigmoid(100 * delta) form means the score saturates near 0 or 1 unless the cosine gap is under about 0.05, so distillation of the score should be done on the logit (100*delta) or on the embedding plus the two baked text vectors, not on the saturating score.
- INFERENCE: the 1024-d `embed` is score-relevant only through the two fixed text vectors; a student that matches embeddings to high cosine reproduces the score nearly exactly, but the score is sensitive to small cosine errors (gain 100).

### Gaps (could not determine)
- I did not run the ONNX graph, so I did not confirm numerically that `embed` has unit norm, nor its runtime shape.
- I did not read pyiqa's exact tensor shape for the baked text vectors beyond the export comment (2 x 1024).
- pyiqa constants values (`OPENAI_CLIP_MEAN/STD`) were taken from the ONNX initializers, not from pyiqa source.
