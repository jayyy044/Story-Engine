# CLIP (RN50) and CLIP-IQA / CLIP-IQA+: what they are and what they can do

## CLIP itself (training, outputs, resolution, strengths/weaknesses)

### Takeaway
CLIP RN50 is a contrastively trained image/text pair model (400M web pairs, 224 px, 1024-d joint embedding). It is strong at semantic/zero-shot recognition and weak at counting, fine-grained and low-level properties. OpenAI's model card calls any deployed use out of scope.

### Cited Findings
- Training data WIT: 400 million (image, text) pairs, built from a 500,000-query list. — [CLIP paper](https://ar5iv.labs.arxiv.org/html/2103.00020)
- Objective: given a batch of N pairs, predict which of N x N pairings is real; maximise cosine similarity of the N true pairs, minimise the other N^2-N; symmetric cross-entropy. Batch size 32,768; 32 epochs for all models. — [CLIP paper](https://ar5iv.labs.arxiv.org/html/2103.00020)
- RN50 hyperparameters (Table 19): embedding dimension 1024, input resolution 224, learning rate 5e-4. So 1024 is correct for RN50. — [CLIP paper, appendix](https://ar5iv.labs.arxiv.org/html/2103.00020)
- Architecture: ResNet-D style modifications with antialiased (blur-pool) striding; the global average pool is replaced by a single QKV multi-head attention pooling layer whose query is the mean-pooled feature. — [CLIP paper](https://ar5iv.labs.arxiv.org/html/2103.00020); [clip/model.py](https://raw.githubusercontent.com/openai/CLIP/main/clip/model.py)
- Attention pool code: positional_embedding has shape (spatial_dim^2 + 1, embed_dim); the mean token is prepended, the positional embedding added, and only the mean token is the query. For 224 px the grid is 7x7 (224/32). — [clip/model.py](https://raw.githubusercontent.com/openai/CLIP/main/clip/model.py)
- Reference preprocessing: resize shorter side to n_px (bicubic), center-crop n_px x n_px, RGB, mean (0.48145466, 0.4578275, 0.40821073), std (0.26862954, 0.26130258, 0.27577711). Note: reference pipeline center-crops, so the sides of non-square photos are discarded in standard use. — [clip/clip.py](https://raw.githubusercontent.com/openai/CLIP/main/clip/clip.py)
- In the official CLIP.forward-style code image and text features are L2-normalised and logits = exp(logit_scale) * cosine similarity (pyiqa's copy of the model; paper's max temperature/scale 100). — [pyiqa clip_model.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clip_model.py); [CLIP paper Table 18](https://ar5iv.labs.arxiv.org/html/2103.00020)
- Zero-shot classification: class names are embedded by the text encoder to form a linear classifier; image-text cosine similarities are temperature-scaled and softmaxed. — [CLIP paper](https://ar5iv.labs.arxiv.org/html/2103.00020)
- Listed weaknesses: counting objects, handwritten digits (MNIST about 88%), fine-grained classes (car models, flowers, aircraft), abstract/systematic tasks, novel tasks such as estimating distance to nearest car (near random). — [CLIP paper](https://ar5iv.labs.arxiv.org/html/2103.00020)
- Model card: data is crawled web image-caption data, skews to younger male internet-heavy populations; research-use only; "any deployed use case of the model - whether commercial or not - is currently out of scope"; English only; struggles with fine-grained classification and counting; class-design-dependent bias (FairFace crime/non-human categories showed racial/gender disparities). — [model-card.md](https://raw.githubusercontent.com/openai/CLIP/main/model-card.md)
- Running without positional embedding: in the paper below, removing it worked slightly better than interpolating for the RN50 (KonIQ SROCC 0.695 vs 0.682) but was catastrophic for ViT-B/32 (0.391 vs 0.634). — [CLIP-IQA paper](https://ar5iv.labs.arxiv.org/html/2207.12396)
- QualiCLIP (follow-up) also drops the pos. embedding for any-resolution input on RN50, trains on 224 patches, infers on whole image, and reports interpolating gives comparable results (KonIQ 0.816 vs 0.817). — [QualiCLIP](https://arxiv.org/html/2403.11176v2)

### Inferences
- INFERENCE: the 1024 floats at /clip/Div_output_0 are the attention-pool output after the image projection, divided by its norm, i.e. the standard CLIP image embedding; it is trained to align with text, so distances mostly reflect semantics. (The node name matches the normalise division in the code above; I did not inspect the ONNX file.)
- INFERENCE: with pos_embedding removed, the embedding is no longer what CLIP was trained to produce at any resolution (the model saw 7x7 grids with learned positions), so zero-shot text similarity on the exported embed is off-distribution; prompts used with it should be validated empirically, not assumed to behave like standard CLIP zero-shot.
- INFERENCE: whole-photo 768 px input gives a 24x24 grid, about 11x more tokens than training (7x7); neither the paper nor QualiCLIP studies that large an input; KonIQ is 1024x768 and SPAQ was resized to short side 512 in CLIP-IQA, so about 512 to 1024 px is the tested regime.

### Gaps
- No reliable primary source for CLIP's behaviour on strong blur/exposure at the embedding level beyond the IQA papers.
- Training augmentation details (random square crop) and RN50 training compute were not confirmed from the sections I could read.

## CLIP-IQA / CLIP-IQA+ (method, training, benchmarks, look vs feel)

### Takeaway
CLIP-IQA (AAAI 2023) uses CLIP zero-shot with antonym prompt pairs to score "look" (quality) and "feel" (abstract) attributes. CLIP-IQA+ learns only CoOp-style prompt context on KonIQ-10k and reaches near-supervised KonIQ/SPAQ numbers, but the zero-shot version is weak on blur/noise.

### Cited Findings
- Problem: traditional IQA measures degradations loosely tied to language; abstract "feel" assessment normally needs supervised models and user studies. They use CLIP's priors zero-shot for both "look" (noise, blur) and "feel". — [arXiv abstract](https://arxiv.org/abs/2207.12396)
- Antonym prompt pair: compute cosine similarity of the image feature to each prompt's feature, softmax across the two; result is in [0,1], higher = closer to the first (positive) prompt. — [CLIP-IQA paper](https://ar5iv.labs.arxiv.org/html/2207.12396)
- Authors avoid resizing/cropping because they add distortions that change the score; positional embedding removed for arbitrary input size; SPAQ test images resized to short side 512. — [CLIP-IQA paper](https://ar5iv.labs.arxiv.org/html/2207.12396)
- CLIP-IQA+ training: KonIQ-10k; only the prompts are learned (CoOp-style, initialised from "Good photo." / "Bad photo."); network frozen; SGD lr 0.002, batch 64, 100,000 iterations, MSE loss to labels. — [CLIP-IQA paper](https://ar5iv.labs.arxiv.org/html/2207.12396)
- pyiqa PromptLearner: n_ctx=16, ctx initialised as shape (2, 16, ctx_dim) from the token embeddings of the two prompts; clipiqa+ loads a learned ctx tensor from CLIP-IQA+_learned_prompts-603f3273.pth; all CLIP weights frozen. — [clipiqa_arch.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clipiqa_arch.py)
- Paper Table 1 (trained on KonIQ-10k; SRCC/PLCC) — [CLIP-IQA paper](https://ar5iv.labs.arxiv.org/html/2207.12396):

| Method | KonIQ | LIVE-itW | SPAQ |
|---|---|---|---|
| BRISQUE | 0.705/0.707 | 0.561/0.598 | 0.484/0.481 |
| NIQE | 0.551/0.488 | 0.463/0.491 | 0.703/0.670 |
| CLIP-IQA (zero-shot) | 0.695/0.727 | 0.612/0.594 | 0.738/0.735 |
| HyperIQA | 0.904/0.915 | 0.760/0.776 | 0.811/0.805 |
| KonCept512 | 0.921/0.937 | 0.825/0.848 | 0.837/0.815 |
| MUSIQ | 0.924/0.937 | 0.793/0.832 | 0.873/0.868 |
| CLIP-IQA+ | 0.895/0.909 | 0.805/0.832 | 0.864/0.866 |

- Synthetic TID2013 (paper Table 5): CLIP-IQA 0.510 SROCC / 0.571 PLCC; CLIP-IQA+ 0.632 / 0.692; MUSIQ 0.578 / 0.683. — [CLIP-IQA paper](https://ar5iv.labs.arxiv.org/html/2207.12396)
- pyiqa's own benchmark (PLCC/SRCC/KRCC, from its CSV). clipiqa+ (RN50 default): livec 0.8312/0.8045, koniq10k 0.8454/0.8026, tid2013 0.701/0.6318, flive 0.5973/0.5746, koniq10k-1024 0.909/0.8954 (PLCC/SRCC). Plain clipiqa: livec 0.6883/0.6955, koniq 0.7211/0.6572, flive 0.5028/0.4674. For comparison topiq_nr koniq 0.9436/0.9299, maniqa 0.9133/0.8934, musiq-koniq 0.8958/0.8654, niqe koniq 0.3155/0.3769 (SPAQ 0.6692/0.6929), brisque koniq 0.2107/0.23. — [pyiqa NR_benchmark_results.csv](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/tests/NR_benchmark_results.csv)
- "Look" (quality): overall quality on KonIQ/LIVE-itW/SPAQ plus qualitative attribute tests (brightness, noisiness, colorfulness, sharpness, contrast) on synthetic and restoration data (LOL, PolyU, FiveK, RealBlur). "Feel": AVA attributes (complex/simple, natural/synthetic, happy/sad, scary/peaceful, new/old, plus warm/cold, real/abstract, beautiful/ugly, lonely/sociable, relaxing/stressful); user study about 80% agreement with humans over five attributes (15 pairs each, 25 subjects). — [CLIP-IQA paper](https://ar5iv.labs.arxiv.org/html/2207.12396)
- Paper-acknowledged limitations: sensitive to prompt choice/template; weak on uncommon professional terms such as "rule of thirds"; gap to task-specific methods. — [CLIP-IQA paper](https://ar5iv.labs.arxiv.org/html/2207.12396)
- Which does it measure: the training target (KonIQ MOS) and prompts ("good/bad photo", "sharp/blurry", etc.) mix technical quality and overall appeal; the paper's own framing is "look" = quality (noise, blur) and "feel" = abstract/aesthetic-like attributes, evaluated by separate prompts. — [CLIP-IQA paper](https://ar5iv.labs.arxiv.org/html/2207.12396)

### Inferences
- INFERENCE: the paper numbers (0.895 SRCC KonIQ) and pyiqa's own benchmark (0.8026 SRCC KonIQ at default size; 0.8954 on its "koniq10k-1024" setting) differ; the two agree when the images are fed at 1024 size, suggesting the model is notably input-size sensitive. Different evaluation protocol/split is the other candidate; I did not verify which.
- INFERENCE: a KonIQ-trained prompt predicts crowd-sourced MOS of smartphone/web photos; it is a good fit for "is this a generally acceptable photo", less so for isolating blur from exposure from composition.
- INFERENCE: learned parameters = 2 x 16 x 512 = 16,384 floats (assuming the RN50 text token width 512); I did not read ctx_dim in code. The pyiqa .pth file was not inspected.

### Gaps
- Epoch count, exact KonIQ train split size, and wall-clock training time not found.
- Paper's exact per-attribute numbers for look attributes are qualitative only; no SRCC table for sharpness-only prompts.
- CSIQ/LIVE tables not found in the paper content retrieved (paper reports TID2013 as synthetic set).

## pyiqa clipiqa+ implementation and licence

### Takeaway
pyiqa does no resizing; it normalises with OpenAI CLIP mean/std, takes logits from CLIP (logit scale applied), softmaxes per antonym pair and returns the mean positive probability. For clipiqa+ there is one pair (good/bad). The library is non-commercial.

### Cited Findings
- No resize/crop in CLIPIQA.forward; normalisation (x - mean)/std with OPENAI_CLIP mean/std; pos_embedding defaults to False and is passed to the CLIP forward. — [clipiqa_arch.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clipiqa_arch.py)
- Score: logits reshaped to (N, num_pairs, 2), softmax over each pair, return mean of the first (positive) probability, shape (N,1), higher better. Logits come from CLIP forward = exp(logit_scale) * cosine. — [clipiqa_arch.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clipiqa_arch.py); [clip_model.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clip_model.py)
- Base clipiqa uses five pairs: good/bad image, sharp/blurry image, sharp/blurry edges, high/low resolution image, noise-free/noisy image. — [clipiqa_arch.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clipiqa_arch.py)
- When pos_embedding is on, positional embedding is bicubically resized to the token grid; when off, ModifiedResNet only passes the flag to attnpool and the pos term is skipped. — [clip_model.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clip_model.py)
- Variants: `clipiqa+` (RN50, learned prompts only), `clipiqa+_rn50_512`, `clipiqa+_vitL14_512` (fully loaded fine-tuned weights, higher benchmark: koniq SRCC 0.8847 and 0.861 respectively in pyiqa's table). — [clipiqa_arch.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clipiqa_arch.py); [NR csv](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/tests/NR_benchmark_results.csv)
- Licence: pyiqa README says PolyForm Noncommercial License 1.0.0, with NTU S-Lab License for applicable components. — [pyiqa README](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/README.md)

### Inferences
- INFERENCE: exported single-pair score is a sigmoid-like function of (cos_good - cos_bad) * ~100; scores will bunch toward the extremes unless the cosine gap is small, so thresholds should be set from the observed score distribution of the user's own photos, not assumed.
- INFERENCE: the "+" in clipiqa+ is not fully fine-tuned; its ranking is limited by a frozen RN50, which is why the `_rn50_512` fine-tuned variant scores a bit higher on KonIQ.

### Gaps
- Licence of CLIP-IQA+ upstream (IceClear repo) and of the learned prompt .pth not retrieved; the user already holds verbal OK from an author (per project memory).
- The actual value of logit_scale in the CLIP RN50 checkpoint (commonly 100 after training) not read from the file.

## Failure modes and biases

### Takeaway
Zero-shot CLIP-IQA is weakly tied to distortion level; follow-up work finds it semantic-dominated. Specific tests for bokeh, night shots, motion-blur art are not published for CLIP-IQA itself.

### Cited Findings
- QualiCLIP: on 1000 KonIQ images with increasing synthetic distortion, CLIP-IQA's quality shows only a weak inverse correlation with distortion; off-the-shelf CLIP "focus[es] more on high-level semantics than low-level image characteristics, such as noise and blur"; in gMAD, CLIP-IQA fails to produce pairs with a clear quality gap at the low-quality level. — [QualiCLIP](https://arxiv.org/html/2403.11176v2)
- Prompt-only behaviour: CLIP-IQA's positive prompt alone gets SRCC 0.011 on KonIQ, the negative prompt alone 0.578. — [QualiCLIP](https://arxiv.org/html/2403.11176v2)
- Zero-shot CLIP-IQA numbers from QualiCLIP (SRCC/PLCC): KonIQ 0.699/0.733, CLIVE 0.611/0.593, FLIVE 0.287/0.349, SPAQ 0.733/0.728. — [QualiCLIP](https://arxiv.org/html/2403.11176v2)
- Semantic content bias: MA-CLIP reports the cosine similarity to prompts stays nearly constant across images with widely differing MOS, and proposes normalisation to reduce semantic-content bias. — [MA-CLIP](https://arxiv.org/html/2511.09948v3) (as summarised in search result; paper not fully read)
- Resolution: the model is input-size sensitive (see pyiqa benchmark difference above); CLIP-IQA authors say resizing/cropping distorts scores. — [CLIP-IQA paper](https://ar5iv.labs.arxiv.org/html/2207.12396)
- Prompt sensitivity and unusual terms as noted by authors. — [CLIP-IQA paper](https://ar5iv.labs.arxiv.org/html/2207.12396)
- Q-Probe (different model) separates artificial degradation from natural depth-of-field bokeh via context-aware cropping, implying whole-image scorers can confuse them; it names strong background/subject correlation as a failure case. — [Q-Probe](https://arxiv.org/pdf/2601.15356) (from search snippet)

### Inferences
- INFERENCE: intentional bokeh, night shots and motion blur plausibly get low scores because training MOS rewards sharp, well-lit photos; this is not tested for CLIP-IQA in any source I found.
- INFERENCE: content bias means "scenery vs people" scores will differ for reasons unrelated to quality; per-category thresholds are likely needed.
- INFERENCE: "reason" prompt pairs (blurry/dark) will inherit the weak distortion sensitivity; they are better for ranking within a set than absolute labelling.

### Gaps
- No direct study of CLIP-IQA on bokeh, night, or intentional motion blur.
- MA-CLIP and Q-Probe claims come from search-result summaries, not full-text reads.

## Other jobs for the same embedding (duplicates, retrieval, zero-shot)

### Takeaway
The embedding supports zero-shot categories and semantic retrieval well. For near-duplicate/same-scene detection the evidence favours self-supervised models (DINOv2) but no rigorous head-to-head was found.

### Cited Findings
- Zero-shot classification works by comparing image embedding to text-encoder embeddings of class prompts. — [CLIP paper](https://ar5iv.labs.arxiv.org/html/2103.00020)
- Roboflow vendor page: self-supervised models like DINOv2 are stronger for near-duplicate detection, instance retrieval and copy matching; CLIP suits concept-level/text-aligned search (product page, not a study). — [Roboflow](https://playground.roboflow.com/models/task/image-similarity)
- An ImageNet-flaws paper used DINOv2 for duplicate-candidate search after finding CLIP unsatisfactory, no numbers. — [arXiv 2412.00076](https://arxiv.org/pdf/2412.00076)
- Informal blog test: a CLIP encoder missed a lightly perturbed near-duplicate that HOG caught. — [blog](https://pkhw2023-ship-it.github.io/medium-posts/posts/12-clip-vs-hog-vs-pointnet-near-duplicates/post.html)
- Diversity paper qualitative: DINOv2 retrieves by composition/semantic similarity, CLIP prioritises appearance of human subjects. — [arXiv 2411.16171](https://arxiv.org/pdf/2411.16171)

### Inferences
- INFERENCE: for burst shots of the same scene a 1024-d CLIP embedding with a tight cosine threshold (0.07) is reasonable, but since CLIP is semantic, two different photos of the same subject/venue may fall inside it and two crops of one photo may fall outside; validate on labelled bursts.
- INFERENCE: pos-embedding removal and 768 px input shift the embedding off-distribution, so cosine thresholds must be calibrated on the user's data.
- INFERENCE: scenery-vs-people split via text prompts is a standard zero-shot use, but check it with the pos_embedding-less embed, since the text-aligned geometry may be degraded (see CLIP section).

### Gaps
- No benchmark of CLIP RN50 vs alternatives on near-duplicate or same-scene detection (INSTRE/Copydays/UKBench numbers not found).
- Whether the pos_embedding-less RN50 embed retains zero-shot text alignment is not documented; needs a quick local test.
