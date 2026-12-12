# Why does a photo look bad? Options for a local reason label

Date: 2026-12-09. Sources are cited inline; anything I reasoned out myself is marked INFERENCE.

## 1. Recommendation

Do B and A together, then gate on the score. When the CLIP-IQA+ score is low, take the already-computed 1024-float `embed` and compare it with precomputed CLIP RN50 text embeddings for antonym pairs (Sharp/Blurry, Bright/Dark, Clean/Noisy). Cross-check the winning reason with one cheap classic measure (Laplacian variance for blur, histogram mean and clipping for dark or overexposed). Show a specific label only when both agree, otherwise show "looks low quality". The reason is then a few dot products plus one pass over a downscaled grayscale image. The new C++ is small and there is no new model. C (a learned classifier) should wait until the user has collected keep/drop clicks plus reasons. D (a vision-language model) is too heavy for this tool. The main uncertainty is that nobody published per-attribute accuracy for CLIP-IQA's attribute prompts, so a 30-60 photo hand-labelled test on the user's own photos is needed before trusting the labels.

## 2. Comparison table

| | A. Classic measures | B. CLIP attribute prompts (reuse `embed`) | C. Small learned classifier | D. Explainable IQA VLM |
|---|---|---|---|---|
| Evidence | Weak published evidence on real photos; failure modes well known | Qualitative only in original paper; no per-attribute numbers | Depends on labels; synthetic-to-real gap documented | Papers report strong results on some benchmarks, large drops on others |
| Extra compute | Negligible (ms) | Negligible (a few dot products) | Negligible at runtime | Seconds per photo, several GB (INFERENCE) |
| Extra memory | None | A few KB of text embeddings | KB | Roughly 4-15 GB for 7B models (INFERENCE) |
| C++ complexity | Low (about 60 lines, no dependency) | Low, plus one-time Python export of text embeddings | Medium (training pipeline outside the tool, small inference) | High (new runtime, tokenizer, vision tower) |
| Licence | Own code, none | CLIP weights MIT (see note in section 4B); pyiqa PolyForm NC and CLIP-IQA S-Lab only matter for the code and weights you already use | Own code; datasets vary | Q-Instruct and Co-Instruct: free for research, commercial needs permission (S-Lab) |
| Main failure | Bokeh, low-texture, scale | Antonym prompts are coarse; "bad" photos can match several words | Needs labels | Cost, hallucinated reasons |

## 3. Sections

### A. Classic measures
- What the sources say: a Laplacian-variance response is low on smooth regions, so a deliberately defocused background can be read as blur. A GBSD paper links low Laplacian response to bokeh style (https://arxiv.org/pdf/2306.08251). A DXOMark document says standard metrics for out-of-focus blur do not exist as a settled thing (https://www.dxomark.com/wp-content/uploads/2018/02/image-quality-benchmark.pdf). I found no benchmark that measures Laplacian-variance accuracy on real photos, so "how reliable" is not answered by a source.
- INFERENCE: the score depends on resolution and content, so thresholds must be set at the fixed 768 px scale the tool already uses and ideally compared against the photo's own content (for example the sharpest tile, not the whole-image mean). Histogram mean and clipped-pixel fraction are the most dependable of the three because exposure is a global property. Noise estimation on sky, night and JPEG-smoothed phone output is the least reliable.
- Cost: milliseconds, no memory. Complexity: low. Licence: none.

### B. CLIP attribute prompts
Answers to the questions asked:
- Encoder frozen? Yes. The CLIP-IQA+ paper states the network weights are fixed and only the prompts are tuned, with CoOp, starting from "Good photo." / "Bad photo.", trained on KonIQ-10k (SGD, lr 0.002, 100k iterations, batch 64) (https://arxiv.org/html/2207.12396). pyiqa matches: `requires_grad = False` on all CLIP parameters, and only `ctx` (16 tokens) is trainable in the `clipiqa+` RN50 path (https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clipiqa_arch.py). So the image embedding lives in the vanilla CLIP RN50 space and vanilla text embeddings are valid partners.
- Reuse the embedding? INFERENCE: yes, in principle, because pyiqa itself computes the score as softmax over image-text logits of a frozen encoder. For vanilla antonym prompts, the per-attribute score is softmax over `100 * cos(image, text)` for the pair; this is the same recipe as the score. The scale of 100 is CLIP's usual logit scale; I did not see it in the pyiqa file (it lives in the CLIP model code), so verify it numerically.
- What pyiqa and the paper change: the paper removes the positional embedding of the RN50 attention pool so any resolution works. Table 2: no-pos-embed gives KonIQ SROCC/PLCC 0.695/0.727, vanilla pos-embed 0.383/0.429, interpolated 0.682/0.690 (https://arxiv.org/html/2207.12396). Inputs are normalised with OpenAI CLIP mean/std (pyiqa file above). INFERENCE: this means the image embedding is slightly off the distribution vanilla CLIP text embeddings were trained against, but the paper's own attribute prompts run on exactly this modified encoder and the paper reports them working, so the same embedding is what the paper used. The text side is unmodified.
- Which prompts: the attribute pairs include "Bright photo." vs "Dark photo.", "Clean photo." vs "Noisy photo.", "Sharp photo." vs "Blurry photo." (https://arxiv.org/html/2207.12396 and the AAAI version https://ojs.aaai.org/index.php/AAAI/article/view/25353/25125). Use vanilla prompts, not the learned CLIP-IQA+ context, because the learned context is tuned for overall quality, not for individual attributes (INFERENCE).
- Accuracy per attribute: the paper reports only qualitative results. On 200 KonIQ test images with attributes edited via PIL, CLIP-IQA "clearly demonstrates positive correlations" (https://arxiv.org/html/2207.12396). No numbers. A follow-up uses several antonym pairs for interpretable zero-shot IQA (https://arxiv.org/abs/2308.13094). I did not find a per-attribute SRCC on SPAQ in any source I could read. For context, the overall-quality numbers are: CLIP-IQA+ on KonIQ 0.895/0.909, LIVE-itW 0.805/0.832, SPAQ 0.864/0.866 (SROCC/PLCC, own random SPAQ split) (https://arxiv.org/html/2207.12396).
- Test data available: SPAQ has brightness, colorfulness, contrast, noisiness and sharpness scores (0-100) for 11,125 smartphone photos (https://github.com/h4nwei/spaq, https://ece.uwaterloo.ca/~z70wang/publications/cvpr20_smartphone.pdf). Its licence terms are not stated on the repo page. This is the place to measure per-attribute accuracy offline.
- Cost: a few dot products per photo, few KB. C++ cost: low. One-time Python export of text embeddings from the RN50 text encoder. Caveat: the `/clip/Div_output_0` tensor being the normalised image feature is the user's belief; confirm numerically that `100 * embed . text` softmax reproduces pyiqa's pair probability before relying on it.
- Licence: the OpenAI CLIP weights are MIT (INFERENCE from memory; verify at https://github.com/openai/CLIP). The tool already depends on CLIP-IQA (S-Lab) and pyiqa (PolyForm NC) for the model, so the project stays non-commercial in any case.
- Failure modes (INFERENCE): CLIP is known to be weak at fine blur versus low resolution; "dark photo" can match night-event photos that are intentionally dark and fine; antonym pair scores are relative, not absolute, so a threshold must be calibrated.

### C. Small learned classifier
- Public data: KADID-10k and TID2013 label distortion type but synthetically. Syn-to-real transfer is poor: DGQA reports that more synthetic distortion types can even hurt, and that KADID-10k generalises worse to LIVEC than smaller LIVE does; a greedy-selected KADID subset reaches 0.7255/0.7275 SRCC/PLCC on KonIQ-10k, below what CLIP-IQA+ reaches (https://arxiv.org/pdf/2405.04167). SynDR-IQA blames limited content diversity and redundancy in the synthetic data (https://arxiv.org/html/2601.00225). Real-photo attribute labels: SPAQ (above), which has continuous attribute scores rather than class labels.
- The user's own clicks: INFERENCE. A keep/drop click alone gives no reason; a reason pick makes a label. A few hundred labelled photos might train logistic regression on [score, 3 classic measures, 3 CLIP attribute margins] (about 7 features), which is a very small model and does not need the 1024-d embedding. I found no source giving the sample size needed, so this number is a guess.
- Cost: negligible at runtime. Complexity: medium, because of the logging and training loop. Licence: your own code.

### D. Explainable IQA vision-language models
- Q-Instruct: instruction tuning on LLaVA-v1.5, mPLUG-Owl2 and InternLM-XComposer; checkpoints named for 7B models; free for researchers, commercial use needs permission by email; GPU example (https://github.com/Q-Future/Q-Instruct).
- Co-Instruct: built on mPLUG-Owl2 Llama-2 7B base, fp16 on cuda in the example, 562K-item training set; answers questions such as whether an image has motion blur, over- or under-exposure (https://github.com/Q-Future/Co-Instruct). DepictQA-Wild's paper says Co-Instruct reaches 85.0% on TID2013 but drops to 50.7% on BAPPS, and DepictQA-Wild reaches 95.9% on TID2013 (https://arxiv.org/html/2312.08962v3; the numbers were relayed by a search summary, not read in full).
- Q-Align / OneAlign: outputs a score via the words excellent..bad, not a reason; newer Q-ReAlign claims same performance at half the parameters on a modern VLM; Q-SiT does scoring and interpreting (https://github.com/Q-Future/Q-Align). Newer reasoning variants: Q-Ponder (https://arxiv.org/html/2506.05384v2), iDETEX (https://arxiv.org/html/2510.17332v1).
- Apple Silicon: I found no source measuring any of these on a Mac. General MLX and llama.cpp text benchmarks exist (https://arxiv.org/pdf/2511.05502, https://machinelearning.apple.com/research/exploring-llms-mlx-m5), but a 7B VLM needs a vision encoder pass plus token generation. INFERENCE: seconds per photo and several GB resident, against 0.11 s and 557 MB now, plus a new runtime and no official C++ port. Reject for this tool, and keep it as an offline "second opinion" only if you ever want one.
- Licence: S-Lab, non-commercial, same family as CLIP-IQA.

### "jev ro something"
I could not identify it. INFERENCE: closest known names in this field are DeQA-Score and Q-Align (scoring VLMs), or the user may have meant a decision tree or "gradient boosting" from option C. I did not spend more time.

## 4. Sources
- CLIP-IQA paper, html: https://arxiv.org/html/2207.12396 ; AAAI: https://ojs.aaai.org/index.php/AAAI/article/view/25353/25125
- pyiqa CLIP-IQA arch: https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clipiqa_arch.py
- Interpretable antonym-prompt IQA: https://arxiv.org/abs/2308.13094
- SPAQ: https://github.com/h4nwei/spaq ; https://ece.uwaterloo.ca/~z70wang/publications/cvpr20_smartphone.pdf
- DGQA (syn-to-authentic gap): https://arxiv.org/pdf/2405.04167 ; SynDR-IQA: https://arxiv.org/html/2601.00225
- Bokeh and Laplacian: https://arxiv.org/pdf/2306.08251 ; https://www.dxomark.com/wp-content/uploads/2018/02/image-quality-benchmark.pdf
- Q-Instruct: https://github.com/Q-Future/Q-Instruct ; Co-Instruct: https://github.com/Q-Future/Co-Instruct ; Q-Align: https://github.com/Q-Future/Q-Align
- DepictQA / DepictQA-Wild: https://arxiv.org/html/2312.08962v3 ; https://arxiv.org/html/2405.18842v3
- Q-Ponder: https://arxiv.org/html/2506.05384v2 ; iDETEX: https://arxiv.org/html/2510.17332v1
- Apple Silicon LLM inference: https://arxiv.org/pdf/2511.05502 ; https://machinelearning.apple.com/research/exploring-llms-mlx-m5

## 5. Could not determine
- Per-attribute accuracy (brightness, noisiness, sharpness) of CLIP-IQA antonym prompts: the paper gives only qualitative plots; the full PDF was too large to fetch, so appendix tables were not read.
- Whether `/clip/Div_output_0` is exactly the normalised image feature and whether the logit scale is 100 in the exported graph; verify numerically.
- Any measured accuracy of Laplacian-variance, exposure or noise heuristics on real photos.
- The licence of SPAQ, the CLIP weights (stated from memory), and the licence text of the S-Lab files (not shown on pages).
- Speed and memory of any explainable IQA VLM on Apple Silicon; no source measured it. DepictQA GitHub URL I guessed returned 404, so its model size and licence are unchecked.
- What "jev ro" refers to.
- Newer late-2026 explainable IQA models beyond those surfaced by one search.
