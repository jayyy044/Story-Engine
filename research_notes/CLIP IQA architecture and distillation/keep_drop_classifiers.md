# Open-source models for keep/drop and "why" calls on personal event photos (local Mac)

Scope note: the existing report (`reports/Tuning CLIP IQA for Story photos.md`) already covers CLIP-IQA+ heads, CoOp prompts, LoRA, thresholds, Bradley-Terry and label gates. Not repeated here. Research budget was ~15 tool calls; several PDF tables were unreadable by the fetch tool, so gaps are listed honestly.

"jev" readings (brief): (a) JEPA = Meta's I-JEPA/V-JEPA family, self-supervised encoders, no decision output, only features; (b) Gemini/Gemma = VLMs that can answer in words; (c) decision tree = a classifier on features. See Q5: reading (c) plus a VLM (b) as teacher is the most useful; (a) is least useful (no IQA evidence found).

## 1. Small classifiers on features we already have (trees vs linear heads)

### Takeaway
No published study found that compares tree ensembles with linear heads on CLIP embeddings for IQA/aesthetics at 50-500 labels. General small-data evidence favours regularised logistic regression on dense embeddings; trees fit best on the handful of low-dimensional pixel stats and are the interpretable, easy-to-ship option.

### Cited Findings
- Search found no direct XGBoost-vs-logistic-regression comparison on CLIP embeddings; related small-sample benchmarks (non-CLIP features) show plain logistic regression winning on log-loss with XGBoost last, with boosting improving relative to linear models as data grows — [TDS: XGBoost vs logistic regression on 358 matches](https://towardsdatascience.com/i-pitted-xgboost-against-logistic-regression-on-358-matches-the-boring-model-won/) (blog-grade source, non-CLIP data).
- Treelite compiles trained LightGBM/XGBoost models to C source; per the docs/design paper the target machine needs only a C compiler, not Treelite. Compiled libraries are platform-specific and must be regenerated on each retrain — [Treelite docs](https://treelite.readthedocs.io/en/latest/), [Treelite design paper](https://mlsys.org/Conferences/2019/doc/2018/196.pdf). The current package for the compiler appears to be named tl2cgen (not confirmed; check docs) — [PyPI listing via search](https://theneuralbase.com/lightgbm/learn/advanced/treelite-for-optimized-inference/) (low-quality source).
- lleaves is an LLVM-based LightGBM compiler (Python-oriented) — [lleaves](https://www.github.com/siboehm/lleaves).
- Existing report notes a linear head is the norm on frozen CLIP features (LAION aesthetic predictor was linear and beat ReLU MLPs) — [LAION blog](https://laion.ai/blog/laion-aesthetics/) (cited in existing report).

### Inferences
- INFERENCE: with ~1,030 inputs and 50-500 labels, trees on raw embedding dimensions will overfit/underuse; trees are better used on a small stacked feature set: [CLIP-IQA score, linear-head output, sharpness (Laplacian variance), exposure histogram stats, noise estimate, face count, eye-openness, duplicate-cluster rank]. Feature-importance / SHAP / the split path then gives "which feature drove the decision", a natural "why" (blurry, too dark).
- INFERENCE: C++ routes in order of effort: (1) LightGBM C API (`LGBM_BoosterPredictForMat`) loading the model text file, no compile step; (2) Treelite/tl2cgen emitted C; (3) a hand-rolled depth-3 tree/rules in C++ (the cheapest at this scale). A small sklearn decision tree is also printable as if/else rules. Not verified on this Mac.
- INFERENCE: a depth-limited tree or rule list trained on VLM teacher reasons is the most "decision-model-like" thing the owner asked for.

### Gaps
- No citation for trees on deep features for IQA/aesthetics (searched; nothing found). No numbers for 50-500 label regimes.
- LightGBM C API specifics and ONNX conversion via onnxmltools/hummingbird not researched.

## 2. Open-source VLMs as judges

### Takeaway
Open VLMs are mediocre at low-level quality perception zero-shot (Q-Bench: ~60-64% on yes/no/what questions vs 74% junior human and 38% chance), but IQA-fine-tuned VLMs (Q-Align) beat CLIP-IQA+ clearly in score correlation. They are heavy for scan-time use on a Mac and are best used offline as a teacher.

### Cited Findings
- Q-Bench has LLVisionQA (2,990 images with low-level questions), LLDescribe (499 expert descriptions), and a softmax-based quality-score task; authors conclude MLLMs have "preliminary low-level visual skills" that are unstable and imprecise — [Q-Bench abstract](https://arxiv.org/abs/2309.14181).
- Q-Bench test accuracies (overall / Distortion-global): InternLM-XComposer-VL 64.35 / 56.81; InstructBLIP-T5-XL 61.94 / 57.31; Qwen-VL 61.67 / 54.13; LLaVA-v1.5-13B 61.40 / 53.55; LLaVA-v1.5-7B 60.07 / 47.98; GPT-4V 73.36 / 70.58; junior human 74.31; senior human 81.74; random 37.94. Distortion questions (blur, noise, etc.) are consistently harder than other attributes for open models — [Q-Bench v3](https://arxiv.org/html/2309.14181v3). These are 2023-era models; no Qwen2.5-VL/Gemma 3/InternVL3 Q-Bench number was found.
- Q-Align (fine-tuned from mPLUG-Owl2, LLaMA2-based; score = softmax over five level tokens, excellent..bad, weighted to 1-5). SRCC/PLCC trained on KonIQ: KonIQ 0.940/0.941, SPAQ 0.887/0.886, LIVE-C 0.860/0.853, AGIQA-3K 0.735/0.772, KADID 0.684/0.674; CLIP-IQA+ same setting 0.895, 0.864, 0.805, 0.685, 0.654 SRCC. Trained on SPAQ: Q-Align KonIQ 0.848 vs CLIP-IQA+ 0.753. AVA aesthetics: Q-Align 0.822 SRCC vs CLIP-IQA+ 0.619. Speed on one RTX 3090: ~23 img/s best batch, 101 ms at batch 1 — [Q-Align HTML](https://arxiv.org/html/2312.17090). (Fetch-tool summary; table values should be spot-checked against the paper.)
- Q-Align code and weights are released on GitHub; repo has `LICENSE` and `S-Lab-LICENSE` files (terms not read); examples target CUDA; no Mac/CPU instructions — [Q-Align repo](https://github.com/Q-Future/Q-Align).
- DeQA-Score (score-distribution regression on MLLM): reported SRCC 0.944 KonIQ / 0.934 SPAQ vs Q-Align 0.938 / 0.931 (second-hand, from another paper's snapshot) — [arXiv 2509.25787 via search](https://arxiv.org/pdf/2509.25787); original [DeQA-Score arXiv 2501.11561](https://arxiv.org/pdf/2501.11561) (table unreadable by fetch tool).
- Co-Instruct targets multi-image quality comparison and was reported beating the models it compared against incl. GPT-4V — [arXiv 2402.16641 via search](https://arxiv.org/pdf/2402.16641). Q-Instruct is an instruction dataset for low-level QA; no SRCC found.
- Perturbation study: Qwen2.5-VL-7B attribute-question accuracy falls from 78.0% clean to 26.0% under blur — [VLM-UQBench via search](https://arxiv.org/pdf/2602.09214) (different task: robustness of scene QA, not blur detection).
- Mac speed/memory: a community MLX-VLM guide estimates 10-20 tok/s decode for Qwen2.5-VL-7B 4-bit on M2/M3, ~8 GB total (~6 LLM + ~2 vision), 16 GB+ unified memory advised; image costs 256-1024+ tokens, 2000+ at high resolution — [mlx-vlm playbook](https://svah-x.github.io/mac-playbooks/playbooks/mlx-vlm) (estimate, unsourced benchmark). Repeated-image caching cut latency 21.7 s to <1 s on M4 Max (Qwen3-VL/Gemma 3, not Qwen2.5-VL) — [vllm-mlx paper](https://arxiv.org/html/2601.19139). A 4-bit MLX Qwen2.5-VL-7B conversion exists — [HF moot20](https://huggingface.co/moot20/Qwen2.5-VL-7B-Instruct-MLX-4bits/tree/main). mlx-vlm patch releases moved prompt processing speed by 45% in one case, so pin versions — [Native MLLM inference paper via search](https://www.arxiv.org/pdf/2601.19139).
- Qwen2.5-VL model card says 3B, 7B and 72B sizes; licence for 3B not stated on the fetched page — [HF Qwen2.5-VL-3B](https://huggingface.co/Qwen/Qwen2.5-VL-3B-Instruct).

### Inferences
- INFERENCE: at ~10-20 tok/s decode plus 1-2k image tokens prefill, expect several seconds per image for a 7B 4-bit VLM on M-series (not measured here). A folder of 300 photos is minutes to an hour, fine offline, too slow for interactive scan.
- INFERENCE: zero-shot general VLMs likely answer "is this blurry / too dark" better than the 2023 Q-Bench numbers suggest (newer models), but unverified; deliberate bokeh, night shots would be confusable. "Eyes closed" reliability from VLMs: no published evidence found.
- INFERENCE: Q-Align-style models give a better quality score than CLIP-IQA+ (+0.045 SRCC KonIQ, +0.20 AVA) but need a CUDA-oriented 7B model; porting to MLX/Core ML is unverified effort.

### Gaps
- Q-Bench+ numbers, Co-Instruct/Q-Instruct tables, SmolVLM2, Moondream, Florence-2, PaliGemma 2, LLaVA-OneVision, InternVL, Gemma 3 low-level-quality results: not found.
- Licences for Qwen2.5-VL-7B, Gemma 3 (Gemma terms), InternVL, Q-Align weights: not confirmed from primary sources.
- No measured seconds-per-image on a Mac.

## 3. Self-supervised encoders as backbone (JEPA, DINOv2/v3)

### Takeaway
Best evidence: with a trained MLP head and LoRA, DINOv2 is slightly behind CLIP on KonIQ without the sigmoid tweak and ahead of it with it; no frozen-linear-probe comparison for DINOv2 vs CLIP or any I-JEPA/V-JEPA IQA evidence was found. Not a clear upgrade for quality; DINOv3 licence is custom and gated.

### Cited Findings
- Yadav et al. (WACV 2026) LoRA fine-tuning + MLP head, SRCC SPAQ / KonIQ: CLIP .916/.884; DINOv2 .905/.848; DINOv3 .914/.904; SigLIP2 .927/.932; ResNet152 .815/.287. With sigmoid first activation: CLIP .919/.911; DINOv2 .922/.924; DINOv3 .919/.900; SigLIP2 .921/.938. SigLIP2 frozen: .902/.874 — [Revisiting Vision-Language Foundations for NR-IQA](https://arxiv.org/html/2509.17374v2). Frozen results only for SigLIP2; these are fine-tuned, not linear probes, and CLIP variant not stated in my read.
- "On the rankability of visual embeddings" reports KonIQ-10k aesthetics results where DINOv2 ViT-B/14 trails CLIP variants; table unreadable here, treat as unverified — [arXiv 2507.03683](https://arxiv.org/pdf/2507.03683).
- V-JEPA 2: code mostly MIT (some Apache 2.0 files); weight licence not stated on the repo page; sizes ViT-L 300M, H 600M, g 1B; V-JEPA 2.1 adds ViT-B 80M; repo mentions frozen image classification eval but not IQA — [facebookresearch/vjepa2](https://github.com/facebookresearch/vjepa2).
- DINOv3 ViT-B/16: "DINOv3 License" (terms not on page), gated behind a Hugging Face agreement, ~86M params — [HF DINOv3](https://huggingface.co/facebook/dinov3-vitb16-pretrain-lvd1689m).
- Existing report: DINOv2 usually preferred over CLIP for near-duplicate grouping, no head-to-head found.

### Inferences
- INFERENCE: DINOv2/DINOv3 is worth considering for duplicate clustering and as a second embedding concatenated for a head, not as a replacement for the quality score. JEPA family: no evidence for IQA; skip.
- INFERENCE: swapping backbones invalidates stored embeddings (see existing report).

### Gaps
- I-JEPA IQA/aesthetics evidence, DINOv2 licence (believed Apache-2.0 for newer weights; not verified here), V-JEPA 2 weight licence, frozen-probe numbers.

## 4. Eyes closed and faces

### Takeaway
A landmark + eye-aspect-ratio (EAR) check is the established lightweight route, but published evidence is video/drowsiness work, not still photos. No source tests VLMs on closed eyes.

### Cited Findings
- Community MediaPipe Face Mesh EAR code uses six landmarks per eye, averaged EAR, threshold 0.25 — [Guru-25/driver ear_utils](https://huggingface.co/spaces/Guru-25/driver/raw/main/utils/ear_utils.py) (community code, not validated).
- EAR is viewpoint-dependent under head rotation; a 3D eyelid-angle metric is proposed as more stable — [arXiv 2511.19519](https://arxiv.org/pdf/2511.19519).
- A PMC study reports 95.8% drowsy-eye and 97% open-eye detection with custom data and several features (not photos) — [PMC10384496](https://pmc.ncbi.nlm.nih.gov/articles/PMC10384496).

### Inferences
- INFERENCE: for still photos, a face detector (e.g. YuNet) + landmark model + EAR threshold, or a small eye-state CNN on eye crops, is far cheaper than a VLM and gives a numeric feature the tree can use. Calibrate the threshold on the owner's own labelled faces; sunglasses, squints, profile faces are the failure cases. Not evaluated.

### Gaps
- No accuracy numbers for single-photo closed-eye detection; no YuNet+blink classifier source; no VLM closed-eye accuracy.

## 5. Making the call (all INFERENCE)

### Takeaway
INFERENCE: best accuracy per effort is a small tree/logistic stack on features already computed, plus a dedicated eye-openness feature, with a VLM used only offline (teacher) if the owner wants reasons or extra labels. Read "jev" as reading (c) decision tree, with (b) a VLM as the optional teacher.

### Inferences
- Stage A (hours): add pixel features (Laplacian variance, histogram clipping, noise estimate) and EAR/face count; train a shallow gradient-boosted or single tree on the owner's Keep/Leave-out clicks; log SHAP/split-path as the "why". Run in C++ via LightGBM C API or hand-coded rules.
- Stage B: combine with the residual logistic head from the existing report (embedding for taste, tree for technical reasons).
- Stage C (optional, offline): a local VLM (Qwen2.5-VL via MLX, or Q-Align if ported) labels each photo with reason tags and a score; distil into the tree/head. Teacher labels are noisy (Q-Bench shows ~60-65% for 2023 open VLMs on perception), so validate against the owner's clicks and use teacher labels only where they agree with clicks. Past posted Stories are positive-only implicit labels (existing report caveat).
- Skip JEPA, LoRA of VLMs and DINOv3 (gated licence) until a head has plateaued.
- Evaluate leave-one-event-out as in the existing report.

### Gaps
- Nothing here has been run; the accuracy gains of a tree over the existing head at 50-500 labels are unmeasured. VLM-as-teacher agreement with owner clicks unknown.
