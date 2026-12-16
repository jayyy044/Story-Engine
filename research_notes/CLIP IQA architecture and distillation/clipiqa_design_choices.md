# CLIP-IQA / CLIP-IQA+ design choices on top of CLIP RN50, and what a distilled student must reproduce

Sources used (shorthand): PAPER = [CLIP-IQA, ar5iv 2207.12396](https://ar5iv.labs.arxiv.org/html/2207.12396); ARCH = [pyiqa clipiqa_arch.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clipiqa_arch.py); CM = [pyiqa clip_model.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clip_model.py) (ARCH and CM were also downloaded and read line by line; line numbers below refer to those files as fetched 2026-12-15); COOP = [CoOp, ar5iv 2109.01134](https://ar5iv.labs.arxiv.org/html/2109.01134); QC = [QualiCLIP, arXiv 2403.11176v2](https://arxiv.org/html/2403.11176v2). Background already in `../Tuning CLIP IQA for Story photos/clip_and_clipiqa_capabilities.md` is not repeated except where needed.

## 1. Why RN50 rather than a ViT backbone

### Takeaway
The paper's stated reason is that the ResNet has a stronger inductive bias, so it survives having its positional information removed; a ViT does not. There is no backbone sweep (no RN101, ViT-L): the only comparison is RN50 vs ViT-B/32 in the positional-embedding table, and with the embedding intact ViT-B/32 is actually better than RN50.

### Cited Findings
- "We adopt the ResNet variant since it can provide a stronger inductive bias to complement the removal of positional information." (Sec 2.1) — [PAPER](https://ar5iv.labs.arxiv.org/html/2207.12396)
- "Note that we adopt ResNet-50 based CLIP-IQA for all experiments." (App. B) — [PAPER](https://ar5iv.labs.arxiv.org/html/2207.12396)
- Sec 3.2: the Transformer variant "shows better performance than the ResNet variant with the positional embedding", and is "expected" to drop more when the embedding is removed; the ResNet "depends less on the positional embedding, and adopts the embedding only in deep layers during multi-head attention." — [PAPER](https://ar5iv.labs.arxiv.org/html/2207.12396)
- Table 2 (SROCC/PLCC, zero-shot, "Good/Bad" prompt), KonIQ-10k and LIVE-itW — [PAPER](https://ar5iv.labs.arxiv.org/html/2207.12396):

| Backbone / positional embedding | KonIQ-10k | LIVE-itW |
|---|---|---|
| RN50 vanilla (224 input) | 0.383 / 0.429 | 0.481 / 0.400 |
| RN50 interpolated | 0.682 / 0.690 | 0.583 / 0.555 |
| RN50 removed (= CLIP-IQA) | 0.695 / 0.727 | 0.612 / 0.594 |
| ViT-B/32 vanilla | 0.416 / 0.464 | 0.488 / 0.479 |
| ViT-B/32 interpolated | 0.634 / 0.643 | 0.503 / 0.491 |
| ViT-B/32 removed | 0.391 / 0.374 | 0.375 / 0.365 |

- The paper never mentions RN101 or ViT-L in this analysis (fetch confirmed only ViT-B/32 appears). pyiqa later ships `clipiqa+_vitL14_512` and `clipiqa+_rn50_512`; per the earlier note their koniq SRCC are 0.861 and 0.8847 in pyiqa's table (so RN50 fine-tuned beats ViT-L/14 there) — [ARCH](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clipiqa_arch.py), [NR csv](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/tests/NR_benchmark_results.csv)

### Inferences
- INFERENCE: RN50 is not shown to be a better IQA feature extractor than ViT; it is the backbone that tolerates dropping position and variable size. The "vanilla" row is 224x224-resized (the "vanilla" resize penalty is mixed with the pos-embedding), so Table 2 does not isolate backbone quality.
- INFERENCE: ViT "removed" (0.391) is below ViT "vanilla" (0.416) and far below ViT "interpolated" (0.634), consistent with the paper's claim; ViT-B/32 also has patch-based tokens with no convolutional locality to compensate.

### Gaps
- No comparison of larger CLIP backbones for zero-shot IQA inside the paper.

## 2. Removing the attention-pool positional embedding

### Takeaway
What is removed is the learned positional-embedding addition inside the RN50 `AttentionPool2d` (one (H*W+1) x C table added to the mean token + spatial tokens). Everything else (conv trunk, QKV pooling, projection, L2 norm) is untouched. Removal beats bicubic interpolation slightly on RN50 (KonIQ 0.695 vs 0.682) and vanilla by a lot (0.383).

### Cited Findings
- The paper's text: "we propose to remove the positional embedding to relax the size constraint." It does not name the attention-pool layer; it only says the ResNet "adopts the embedding only in deep layers during multi-head attention." — [PAPER](https://ar5iv.labs.arxiv.org/html/2207.12396)
- In code: `AttentionPool2d.forward` flattens NCHW to (HW)NC, prepends the spatial mean as token 0, and only `if pos_embedding:` bicubically resizes `positional_embedding` to (HW+1, C) and adds it; then runs `F.multi_head_attention_forward` with q/k/v/out projections and returns token 0. With the default `pos_embedding=False` the add is skipped. — CM lines 338-375 ([clip_model.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clip_model.py)); `CLIPIQA.__init__(..., pos_embedding=False)` and the flag is passed in both branches of forward — ARCH lines 145-153, 222-231 ([clipiqa_arch.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clipiqa_arch.py))
- Official OpenAI RN50 trains with a 7x7 grid (224/32); the original positional embedding is (49+1) x 1024 — [CLIP code](https://raw.githubusercontent.com/openai/CLIP/main/clip/model.py) (as recorded in the earlier note). pyiqa's `load` derives the grid from `visual.attnpool.positional_embedding.shape` — CM lines ~1052-1057.
- Interpolation reason given: "We conjecture this is due to the inaccurate positional embedding caused by interpolation." — [PAPER](https://ar5iv.labs.arxiv.org/html/2207.12396)
- Why resolution matters, paper's exact claims: "the resizing and cropping operations may introduce additional distortions to the input image, altering the final score"; "the resizing operation leads to insensitivity to image resolution, and hence assessments related to resolution could be futile." The paper says the vanilla RN50 "requires an image with a size of 224x224". It does NOT discuss blur or noise specifically in this argument (the "blur/noise destroyed by resizing" framing is the usual reading, not the paper's wording). — [PAPER](https://ar5iv.labs.arxiv.org/html/2207.12396)
- No per-resolution ablation exists in the paper; Table 2 is the only evidence.
- QualiCLIP independently also drops the embedding "to relax CLIP's requirement of fixed-size inputs"; in its own training setup interpolation vs removal are comparable (LIVE/TID2013 SRCC 0.886/0.634 interpolated vs 0.893/0.632 removed). — [QC](https://arxiv.org/html/2403.11176v2)

### Inferences
- INFERENCE (follows from CM 338-375): with no positional term the pooling is a function of the multiset of conv feature vectors plus their mean (the query is the mean token; attention is permutation-invariant over key/value tokens). Spatial layout enters only implicitly via the conv trunk's receptive fields and zero-padding at borders. For a student: it must reproduce the conv-feature statistics, not an arrangement; any backbone + attention pool with no position term has the same invariance.
- INFERENCE: since training used 7x7 grids with positions and the IQA path runs 24x24-ish grids with no positions, the 1024-d embedding is off the CLIP-trained manifold; that is why "embed" semantics need local validation (also flagged in the earlier note).
- INFERENCE: SPAQ numbers were measured at short side 512; 224-trained filters see object scale changes at 768 (the project's choice), so the project's score is not guaranteed to equal paper-regime scores (see section 6).

### Gaps
- No paper evidence on larger-than-1024 or per-resolution behaviour.

## 3. Antonym prompt pair and softmax over cosines; logit scale

### Takeaway
A pair turns an ambiguous single-prompt cosine into a relative binary classification. Paper Eqs 1-3 show plain softmax of cosines with no temperature, but the code the project depends on (pyiqa, mirroring the official repo per its own comment) multiplies cosines by CLIP's exp(logit_scale), which for the released RN50 is believed to be 100.

### Cited Findings
- Rationale: single prompt "a rich image" is ambiguous (richness of content vs wealth); an antonym pair makes it "a binary classification" whose score is a relative similarity. The paper says the single-prompt version "shows poor correlation with human perception" but numbers sit only in Fig. 2(c), which the fetch did not give. — [PAPER](https://ar5iv.labs.arxiv.org/html/2207.12396)
- Prompt word ablation (Table 2, KonIQ SROCC/PLCC): Good/Bad 0.695/0.727; High quality/Low quality 0.537/0.570; High definition/Low definition 0.592/0.580. — [PAPER](https://ar5iv.labs.arxiv.org/html/2207.12396)
- Independent evidence for why a pair matters: using only the positive prompt of CLIP-IQA gives KonIQ SRCC 0.011, only the negative prompt 0.578; the negative prompt carries more quality information. — [QC](https://arxiv.org/html/2403.11176v2) (Table S5)
- The paper does not mention a temperature/logit scale; Eq. 3 is plain `e^s` softmax. — [PAPER](https://ar5iv.labs.arxiv.org/html/2207.12396). QualiCLIP's analogous equation uses temperature tau = 2 (not CLIP-IQA's value). — [QC](https://arxiv.org/html/2403.11176v2)
- pyiqa code: image and text features are L2-normalised (CM 967-968), `logit_scale = self.logit_scale.exp()`, `logits_per_image = logit_scale * image_features @ text_features.t()` (CM 971-972); `logit_scale` is initialised as `log(1/0.07)` (CM 850) but loaded from the checkpoint. Then `logits.reshape(N,-1,2).softmax(-1)` and `probs[...,0].mean(dim=1, keepdim=True)` (ARCH 234-238). For `clipiqa` the prompts are 5 pairs and the score is the mean of the 5 positive probabilities; for `clipiqa+` there is one pair.
- ARCH's own disclaimer: "This implementation follows exactly the official codes in: https://github.com/IceClear/CLIP-IQA. We have no idea why some tricks are implemented like this" (X-prefix tokens, extra "." and the middle class insertion). — ARCH lines 28-40.
- CLIP's trained max logit scale is 100 (temperature clip) per CLIP paper Table 18, as recorded in the earlier note.

### Inferences
- INFERENCE: the effective score for clipiqa+ is `sigmoid(s * (cos_good - cos_bad))` with s = exp(logit_scale) (algebra: softmax over two logits equals sigmoid of their difference). Taking s = 100 as the standard released value. I did NOT read logit_scale from `~/.cache/torch/hub/clip/RN50.pt` (no torch in this environment: `import torch` -> ModuleNotFoundError), so s = 100 is unverified for this checkpoint. A one-liner to confirm: `torch.jit.load(RN50.pt).state_dict()['logit_scale'].exp()`.
- INFERENCE: the 0-1 range is reached only because s is large; with s = 1 a cosine gap of 0.05 would give a score within 0.5 +/- 0.0125, nothing like pyiqa's observed spread.

### Gaps
- Exact stored logit_scale not read (see above). Fig. 2(c) single-prompt numbers not retrieved.

## 4. CLIP-IQA+: CoOp-style learned prompts

### Takeaway
Only a context tensor (2 prompts x 16 context-token embeddings) is trained on KonIQ-10k with MSE; the CLIP network is frozen. At inference the text encoder is run once and its two output vectors are constants.

### Cited Findings
- Paper: CoOp fine-tunes prompts initialised from ["Good photo.", "Bad photo."], "updated with standard backpropagation"; "The network weights are kept fixed"; SGD lr 0.002; 100,000 iterations, batch 64 (per earlier note; the fetch here confirmed SGD 0.002, MSE loss, KonIQ-10k, "needs to store only two prompts for each domain"). The paper does not state the context-token count. — [PAPER](https://ar5iv.labs.arxiv.org/html/2207.12396)
- CoOp defaults for reference: M = 16 context tokens, random init from zero-mean Gaussian std 0.02 (manual init "a photo of a" gives same average accuracy), SGD lr 0.002 with cosine decay, class token at end or middle (end default; middle gains more with longer contexts); unified context beats class-specific on average. — [COOP](https://ar5iv.labs.arxiv.org/html/2109.01134)
- pyiqa/official init differs from CoOp random init: `PromptLearner(n_ctx=16)`: prompts are `"X X ... X (16) Good photo.."` / `"... Bad photo.."`; token embeddings of those strings are taken, `ctx = init_embedding[:, 1:1+16]` is the learnable parameter (the embeddings of the 16 "X"s, shape (2,16,512) for RN50's text width), prefix (SOS) and suffix (class + EOS) are frozen buffers; `name_lens=[3,3]` hard-coded. — ARCH lines 42-73
- The prompt is assembled with the class tokens in the middle: ctx split into two halves of 8 around the class embeddings (`get_prompts_with_middle_class`). — ARCH lines 75-107
- Frozen: `for p in self.clip_model[0].parameters(): p.requires_grad = False` (ARCH ~190-191); the CLIP model is held in a list so it is not in the state dict. Only `prompt_learner.ctx` is trainable (also each `ctx` is separate per prompt: shape (2,16,D), i.e. class-specific, unlike CoOp's unified default).
- Collapse to fixed vectors: `PromptLearner.forward` adds CLIP's text `positional_embedding`, runs `clip_model.transformer`, `ln_final`, picks the EOT-token output (`tokenized_prompts.argmax`) and applies `text_projection` -> a (2, 1024) tensor (ARCH 109-132). It does not depend on the image, so it is a constant. The project's exporter does exactly this: `text = net.prompt_learner(clip).detach()  # 2 x 1024` and registers it as a buffer (export_clipiqa.py:24,31).
- Pretrained clipiqa+ for RN50 loads only the ctx tensor from `CLIP-IQA+_learned_prompts-603f3273.pth` (ARCH 193-198); file is present locally at `~/.cache/torch/hub/pyiqa/CLIP-IQA%2B_learned_prompts-603f3273.pth` (not inspected, no torch).
- Gaps vs the paper: pyiqa's other variants (`_rn50_512`, `_vitL14_512`) load full module weights fine-tuned, not just prompts (ARCH lines 199-203; earlier note).

### Inferences
- INFERENCE: trainable parameter count is 2 x 16 x 512 = 16,384 floats (text width 512 assumed for RN50, not checked in the pth).
- INFERENCE: the learned vectors only matter through two 1024-d unit vectors t_good, t_bad. The whole "head" of CLIP-IQA+ is one direction d = t_good - t_bad (norm ~ sqrt(2-2cos(t_good,t_bad))) plus a bias-free scale; the score is exactly `sigmoid(s * (e . d))` where e is the unit image embedding. A student that outputs the same e gets the same score for free; a student that outputs its own e' could instead learn a scalar head w on e', but then score and embedding must be tied by distillation of both.
- INFERENCE: because training minimised MSE of a sigmoid-of-cosine-difference to KonIQ MOS (rescaled), the learned d is shaped to the *KonIQ MOS* axis, not generic "quality".

### Gaps
- Number of epochs/batch statement in paper vs "100,000 iterations" was taken from the earlier note, not re-verified here. MOS rescaling to 0-1 for MSE not stated in what I read.
- The pth contents (values, shape) not inspected.

## 5. pyiqa preprocessing and input resolution

### Takeaway
pyiqa feeds the whole image, with no resize, crop, or pos-embedding. Input is float RGB 0-1, normalised in-model with OpenAI CLIP mean/std.

### Cited Findings
- `x = (x - self.default_mean.to(x)) / self.default_std.to(x)` with `default_mean/std = OPENAI_CLIP_MEAN/STD` as (1,3,1,1) tensors; there is no interpolate/resize call in `CLIPIQA.forward`. — ARCH lines 187-188, 217
- `pos_embedding=False` default, passed to CM. — ARCH 153, 183, 222-231
- Whether pyiqa's benchmark harness resizes datasets: pyiqa's CSV shows clipiqa+ koniq10k SRCC 0.8026 vs `koniq10k-1024` 0.8954 (earlier note, [NR csv](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/tests/NR_benchmark_results.csv)); the paper's 0.895 SRCC KonIQ matches the 1024-version, KonIQ's native size (1024x768) per the earlier note.
- The paper's SPAQ protocol: "resize the images such that the shorter side has a length of 512" (20% random test split). — [PAPER](https://ar5iv.labs.arxiv.org/html/2207.12396)

### Inferences
- INFERENCE: pyiqa's metric accepts whatever tensor the caller gives it; the interpolation used before it (e.g. when loading images) is outside `clipiqa_arch.py`. The metric score depends heavily on the caller's choice of size.

### Gaps
- Not checked: pyiqa's image-loading default resize, if any (`pyiqa/utils/img_util.py`), or its CSV protocol.

## 6. This project's export vs upstream

### Takeaway
The export matches pyiqa's clipiqa+ forward exactly (no pos embedding, baked prompts, same normalisation, same sigmoid/softmax), and adds an `embed` output. The deviation is in the C++ preprocessing: long side capped to 768 with area (box) averaging, no upscaling, no crop. A student must be trained and evaluated with this exact preprocessing, not the paper's.

### Cited Findings
- Export (read-only) `/Users/maanassaxena/Projects/personal/story-engine/backend/tools/export_clipiqa.py`:
  - L22-24: `pyiqa.create_metric("clipiqa+", device="cpu").net`, text vectors from `net.prompt_learner(clip)` baked as buffer.
  - L32-33: `mean`, `std` buffers from `net.default_mean/std`; forward does `(x-mean)/std` at L36, so input is RGB 0..1.
  - L37: `self.clip(x, None, text_features=self.text, pos_embedding=net.pos_embedding)` where `net.pos_embedding` = False by default (identical to ARCH 226-231).
  - L39: `logits.reshape(N,-1,2).softmax(-1)[...,0].mean(1)` = ARCH 234-238.
  - L44-46: ONNX opset 17, traced at 768x576, dynamic axes h, w. The trace has a fixed tensor shape for the sample; dynamic axes for H,W permit others. Header says ORT matched PyTorch within 0.000004 (author's claim, not re-run here).
  - L47-57: the "embed" output is the tensor `/clip/Div_output_0`, asserted to exist, renamed. This is the unit-norm image feature (earlier note's inference; node not inspected here because no onnx module). Text-side features are constants from the buffer (L31) and their normalising Div would likely be folded by the exporter, but a naming collision with the text Div is the exporter-renaming risk the assertion partially guards (assert checks only existence, not which Div).
- `/Users/maanassaxena/Projects/personal/story-engine/backend/src/judge/clip/clip.cpp`:
  - L30 `kSide = 768`; `to_model_input` (L88-133): if long side <= 768 keep size, else scale = 768/long_side, w,h = lround(dim*scale); no upscaling; no crop, no padding.
  - L109-129: each output pixel is the average of the block of input pixels it covers (integer block boundaries `y0 = y*H/h`, `y1 = max(y0+1, (y+1)*H/h)`): an area/box filter, then /255. Alpha ignored (4-byte pixels read R,G,B).
  - L53-54: input name "image", outputs "score","embed".
  - L69-76: embed = 1024 floats copied as is.
- Deviations from upstream: (a) pyiqa feeds the full-size tensor from the caller; the paper used native KonIQ (1024x768) and SPAQ at short side 512; this project's cap at 768 long side (e.g. 768x576 for 4:3) is smaller than KonIQ native and similar in magnitude to SPAQ's 512 short side only for 4:3 (768x576 short side 576). (b) Resampling: area average vs the paper's unknown (bilinear/bicubic resize on SPAQ); area average is alias-free but is not the same as bicubic. (c) Integer box boundaries when scale is non-integer cause slightly uneven blocks, not exact area weights.

### Inferences
- INFERENCE: matching the teacher requires the student to receive exactly the C++ pipeline's output (same downscale, same size cap) at both distillation time and deployment. Distilling on 768-cap area-downsampled images is the correct target for "the same score as this project's ONNX", which is not identical to pyiqa's CLIPIQA at original resolution.
- INFERENCE: the ONNX traced with Python control flow constants; with dynamic axes the grid-size-dependent ops (mean over tokens, attention softmax) stay generic, but I did not verify that different aspect ratios produce correct outputs in ORT vs PyTorch.

### Gaps
- Did not run the ONNX (no onnx/onnxruntime/torch in the environment) or compare with pyiqa output.

## 7. Sensitivity of the score to embedding error

### Takeaway
Everything below is INFERENCE derived from the closed form `score = sigmoid(s * e . d)`, s = 100 (unverified, see 3), d = t_good - t_bad, ||e|| = 1. Max slope is s/4 = 25 per unit cosine-gap at score 0.5, falling to near zero in the saturated tails. A 0.01-0.05 cosine error moves the score by a few hundredths to ~0.1 if the error is in a random direction, and by up to saturation (0 to 1) if it lies along d.

### Cited Findings
- (No external source; these are computed. Formula inputs from CM 967-972 and ARCH 234-238.)

### Inferences (all INFERENCE; arithmetic done by hand, not run)
- Definitions: student unit embedding e' with cos(e, e') = 1 - eps; error vector delta = e' - e has ||delta|| ~ sqrt(2*eps): eps 0.01 -> 0.141; eps 0.05 -> 0.316.
- ||d|| = sqrt(2 - 2 cos(t_good, t_bad)). I did not measure cos(t_good, t_bad). ASSUMPTION: about 0.9 -> ||d|| ~ 0.45 (CLIP text vectors of antonym prompts of the same template are typically highly similar). If the true value differs, scale the figures below proportionally.
- Gap error = delta . d, so |gap error| <= ||delta|| ||d||:
  - eps 0.01: worst case 0.141*0.45 = 0.064 -> logit error 6.4 (score can swing from 0.5 to ~1.0). Random direction in 1024-d (component along d is ~1/sqrt(1024) = 1/32 of the maximum): gap error ~0.002 -> logit error ~0.2 -> score change at most ~0.05 (0.25 x 0.2), typically less near saturation.
  - eps 0.05: worst case 0.316*0.45 = 0.142 -> logit error 14 (fully saturated); random direction: gap error ~0.0044 -> logit error ~0.44 -> up to ~0.11 score change near 0.5.
- Interpretation B: if student cosine to each *text vector* is off by 0.01 (independently, or by a systematic offset in cos_good - cos_bad of 0.02), the logit shifts by up to 2 -> score 0.5 -> ~0.88. A 0.05 offset in the gap gives logit 5 -> score 0.5 -> 0.993. The score is therefore extremely sensitive to errors that move the *gap*, and almost insensitive to errors orthogonal to d.
- Embedding similarity (what the 0.07 duplicate threshold needs) is far more tolerant of the same errors: the score needs ~0.005 accuracy in the d-direction; the duplicate threshold needs ~0.01-0.03 total.
- INFERENCE for design: the thing that matters for score fidelity is the 1-D projection e . d (and the 2 other 1-D projections that define cos_good, cos_bad if wanted), not the full 1024-d match. A student trained with a direct loss on logit/gap (plus a cosine loss for the embedding) targets this; cosine-only distillation does not control the projection. The score range in practice is bunched toward the extremes if actual gaps exceed ~0.05, because s=100 (earlier note).
- The real distribution of cos_good - cos_bad on KonIQ-like photos is unknown to me: if typical gaps are about +/-0.02, the useful logit range is +/-2 and the score spans ~0.12-0.88, and the 0.002-0.0044 random-direction errors above are 10-20% of the useful signal range.

### Gaps
- No measured cos(t_good,t_bad), no measured gap distribution; needs one local run with torch.

## 8. Weaknesses and benchmark numbers

### Takeaway
Zero-shot CLIP-IQA is semantics-dominated, weak on blur/noise degrees, and prompt-sensitive. CLIP-IQA+ closes most of the gap on in-domain KonIQ (0.895 paper) but pyiqa reproduces only 0.80 on KonIQ at default size.

### Cited Findings
- Paper Table 1 SROCC/PLCC: CLIP-IQA (zero-shot) KonIQ 0.695/0.727, LIVE-itW 0.612/0.594, SPAQ 0.738/0.735; CLIP-IQA+ (trained on KonIQ) 0.895/0.909, 0.805/0.832, 0.864/0.866. The LIVE-itW and SPAQ numbers are cross-dataset (KonIQ-trained). MUSIQ: 0.924/0.937, 0.793/0.832, 0.873/0.868. — [PAPER](https://ar5iv.labs.arxiv.org/html/2207.12396)
- Paper limitations (Sec 3.3): "CLIP-IQA is sensitive to the choices of prompts"; professional photographic terms ("Long exposure", "Rule of thirds", "Shallow DOF") are hard for CLIP; gaps to task-specific methods "due to the lack of task-specific architecture designs". — [PAPER](https://ar5iv.labs.arxiv.org/html/2207.12396)
- QualiCLIP: off-the-shelf CLIP "focus[es] more on high-level semantics than low-level image characteristics"; CLIP-IQA predicted quality shows "a low correlation" with the degree of distortion; zero-shot CLIP-IQA numbers KonIQ 0.699/0.733, CLIVE 0.611/0.593, SPAQ 0.733/0.728; CLIP-IQA+ trained on FLIVE: KonIQ 0.784/0.801, CLIVE 0.707/0.732, SPAQ 0.751/0.750; trained on CLIVE: KonIQ 0.780/0.814, SPAQ 0.855/0.861. — [QC](https://arxiv.org/html/2403.11176v2)
- pyiqa measured clipiqa+: koniq10k SRCC 0.8026, livec 0.8045, flive 0.5746; koniq10k-1024 0.8954 (earlier note, [NR csv](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/tests/NR_benchmark_results.csv)). SPAQ is not given for clipiqa+ in what I extracted.
- LIQE was not read (not retrieved within the call budget).

### Inferences
- INFERENCE: cross-dataset generalisation drops when training set changes (FLIVE-trained gives 0.784 on KonIQ vs 0.895 for KonIQ-trained), so the learned prompt direction d is dataset-specific; for story photos (unseen domain) expect closer to the 0.75-0.86 cross-dataset range, not 0.895.
- INFERENCE: the gap between paper (0.895) and pyiqa default (0.8026) on KonIQ, matching only at 1024 px, plus the removed positional embedding, means the score depends on absolute resolution. Hence the 768-cap in the project makes this a *different* operating point.

### Gaps
- LIQE comparison, SPAQ numbers for clipiqa+ in pyiqa, and specific failure studies (bokeh, night, intentional blur) were not found.
- Evidence on semantic-content bias (MA-CLIP) remains only at the search-snippet level (earlier note).

## What a copy must reproduce for the score to match (checklist, partly INFERENCE)
1. RN50 trunk weights (frozen, OpenAI), unchanged, including blur-pool anti-aliased stride.
2. Attention-pool: mean-token query, QKV + out projection + final image projection to 1024, NO positional embedding add; L2-normalise to get `embed`.
3. Two fixed text vectors (2 x 1024, from learned ctx through the frozen text encoder), L2-normalised.
4. Score = softmax over [s*cos_good, s*cos_bad][0] with s = exp(logit_scale) (100 if standard; verify from RN50.pt).
5. Input: RGB 0-1, (x - mean)/std with OpenAI CLIP mean/std, full image, long side capped at 768 with the C++ area-average resampler, no upscaling, no crop.
6. For fidelity, supervise the gap e . d (logit) as well as the embedding, per section 7 (INFERENCE).

## Could not determine / not done
- Did not run the ONNX or pyiqa (no torch/onnx installed); no numerical confirmation of logit_scale, cos(t_good,t_bad), or ONNX output.
- Did not read LIQE, the IceClear official repo, or inspect the learned-prompts .pth.
- The paper's single-prompt vs pair numbers (Fig 2c) were not retrievable.
