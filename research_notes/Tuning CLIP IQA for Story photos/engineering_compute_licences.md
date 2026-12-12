# Engineering, compute and licences for tuning CLIP-IQA+ in a local C++ tool (Apple Silicon)

Research date: 2026-12-09. Licence findings are information, not legal advice. Search budget was hit; items listed under Gaps were not verified.

## 1. Training on Apple Silicon (PyTorch MPS vs MLX; time and memory per tuning level)

### Takeaway
PyTorch MPS is the pragmatic path because pyiqa, OpenAI CLIP (RN50) and torch.onnx.export are all PyTorch; the MLX CLIP examples I found are inference-only and cover ViT, not RN50. I found no published CLIP-on-Mac training benchmarks, so every time/memory figure below is INFERENCE.

### Cited Findings
- PyTorch's MPS backend runs training on the Mac GPU via Metal; float64/complex128 are unsupported (error, not downcast), and PYTORCH_ENABLE_MPS_FALLBACK does not help with double types. — [PyTorch MPS notes](https://docs.pytorch.org/docs/2.15/notes/mps.html)
- MLX's official CLIP example (ml-explore/mlx-examples/clip) supports inference and HF->MLX conversion, tested with openai/clip-vit-base-patch32 and clip-vit-large-patch14. README does not mention RN50 or fine-tuning; a `linear_probe.py` exists but its function was not described on the page. — [mlx-examples/clip](https://github.com/ml-explore/mlx-examples/tree/main/clip)
- Apple's corenet has an MLX CLIP port that is inference-only (ViT-Base/16 and Huge); M2 Ultra FP16, 100 iterations: Base PyTorch 2.73 s vs MLX 1.07 s, Huge 4.91 s vs 4.32 s. No training described, no licence stated on the page. — [corenet mlx_examples/clip](https://github.com/apple/corenet/tree/main/mlx_examples/clip)
- Community operator-level benchmarks claim MLX is faster than PyTorch-MPS on most ops (up to ~2x on some chips); this is op-level, not end-to-end training. A search found no direct CLIP fine-tuning comparison MPS vs MLX. — [Towards Data Science benchmark](https://towardsdatascience.com/how-fast-is-mlx-a-comprehensive-benchmark-on-8-apple-silicon-chips-and-4-cuda-gpus-378a0ae356a0/)
- CoOp prompt learning reference timings are all on datacentre GPUs and not for RN50/Mac: 7.5 h for 200 epochs 16-shot ImageNet on an A100; 341 min on a V100 (setup unclear); 10.88 min for 10 epochs on an A6000 (SUN397). — [arXiv 2407.19674 and related, via search](https://arxiv.org/pdf/2407.19674)
- No source found with LoRA-on-CLIP memory/time numbers on Apple Silicon; only LLM LoRA numbers (e.g. ~14 GB for 7B LoRA r=8). — [InsiderLLM MLX LoRA guide](https://insiderllm.com/guides/fine-tuning-mac-lora-mlx/)
- How pyiqa builds clipiqa+ (relevant to what is trainable): CLIP is loaded via `load(backbone,'cpu')`, default RN50, all CLIP params frozen; the only learned tensor for default `clipiqa+` is `prompt_learner.ctx` (n_ctx=16 token embeddings for a "Good photo." / "Bad photo." pair, loaded from `CLIP-IQA+_learned_prompts-603f3273.pth`). — [clipiqa_arch.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clipiqa_arch.py)

### Inferences
All INFERENCE (no benchmark found; verify with a short run on the target Mac):
- (a) Logistic/MLP head on cached 1024-d embeddings (thousands of rows): seconds on CPU, <100 MB. Cost is dominated by the one-off embedding pass: at the tool's ~0.11 s/photo, 5,000 photos is ~9 min and 20,000 is ~37 min (from the user's stated speed, ONNX path, no training needed).
- (b) Prompt vectors. Two distinct meanings: (i) tune the 2x1024 text-feature vectors directly on cached embeddings (a 2-row linear classifier with logit scale 100: seconds, same cost as (a)); (ii) CoOp-style, tune the 16 ctx token embeddings through the frozen text encoder: the text transformer is run on only 2 prompts per step, so cost is small, and image embeddings can still be cached because the image encoder is frozen. Minutes on MPS/CPU, a few GB. Option (i) is a strict superset in freedom but loses the "prompt lives in token space" prior; (ii) regularizes better with few labels.
- (c) LoRA on the image encoder: needs forward+backward through RN50 (~100M params total CLIP; image tower ~38M) at the tool's input size; RN50 is conv-based so standard LoRA (linear layers) only fits attnpool and projection layers; LoRA on a ViT is natural. Expect roughly 1-3 h per few epochs for ~10k images at 224 px on M-series MPS, 6-16 GB at batch 16-32. Wide uncertainty.
- (d) Full RN50 fine-tune: same order as (c) in time, higher memory (weights + Adam states ~ 4x params, plus activations), likely 8-24 GB; risk of forgetting with small data. MPS conv backward is supported but can be slower than CUDA by a large factor.
- MLX is not a practical route here: no RN50 CLIP port found, and the export chain (torch.onnx.export) is PyTorch-only.

### Gaps
- No measured CLIP/RN50 training throughput on M-series (MPS or MLX); no LoRA-CLIP memory numbers on Mac.
- Did not check the MLX `linear_probe.py` contents.

## 2. Training small things directly in C++

### Takeaway
Hand-written logistic regression/SGD on cached 1024-float embeddings is routine; no library is needed. I did not find or evaluate specific header-only libraries (not searched), so only the reasoning is given.

### Cited Findings
- CLIP's own score pipeline is just L2-normalized features dot product scaled by `logit_scale.exp()`: `logits_per_image = logit_scale * image_features @ text_features.t()`. A head on `embed` is the same shape of operation. — [openai/CLIP model.py](https://raw.githubusercontent.com/openai/CLIP/main/clip/model.py)

### Inferences
- INFERENCE: a 1024-d logistic regression (1025 params) over ~10k rows is ~10 M multiply-adds per epoch, i.e. milliseconds per epoch in plain C++20; L2 regularization, a fixed learning rate and a few hundred epochs, plus standardizing features, suffice. A small MLP (1024-64-1) is ~66k params and still sub-second per epoch. Backprop for these is ~30 lines.
- INFERENCE: for a 2-class "prompt" classifier the gradient is softmax cross-entropy through cosine*100; also hand-writable, but unit-norm constraint on the text vectors needs renormalizing after each step.
- INFERENCE: hand-writing is the standard approach at this scale; adding Eigen/mlpack/dlib is a dependency for something that is a few dozen lines.

### Gaps
- No evidence gathered on tiny header-only ML libs (e.g. tiny-dnn is unmaintained as far as I recall, unverified).

## 3. Getting results into the C++ runtime

### Takeaway
Everything except LoRA/full fine-tuning can skip ONNX re-export: score from `embed` in C++ is mathematically the same as pyiqa's computation provided text features are unit-normalized and logit scale matches. ORT on-device training is not a viable route with the Homebrew build. Core ML updatable models are limited to NN-format conv/fully-connected layers.

### Cited Findings
- pyiqa clipiqa+ score: input normalized with CLIP mean/std; learned text features come from `prompt_learner(clip_model)` and are passed as `text_features` into the CLIP forward; logits reshaped to (N,-1,2), softmax over the pair, score = `probs[...,0].mean(dim=1,keepdim=True)` (probability of "good", index 0). — [clipiqa_arch.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clipiqa_arch.py)
- OpenAI CLIP forward: both features L2-normalized, `logit_scale = self.logit_scale.exp()`, `logits = logit_scale * image_features @ text_features.t()`. `logit_scale` is a learned parameter initialized to ln(1/0.07), so the effective value comes from the checkpoint. — [openai/CLIP model.py](https://raw.githubusercontent.com/openai/CLIP/main/clip/model.py)
- Homebrew onnxruntime is version 1.32.0, MIT, with cmake args that include `-Donnxruntime_USE_COREML=ON` on macOS and no training flag (no `--enable_training_apis`). — [homebrew-core onnxruntime.rb](https://raw.githubusercontent.com/Homebrew/homebrew-core/master/Formula/o/onnxruntime.rb)
- ORT on-device training build requires the `--enable_training_apis` build flag (building from source, per macOS inference build instructions). — [ORT build for on-device training](https://onnxruntime.ai/docs/build/training.html) (via search result summary; page not fetched in full)
- PyPI `onnxruntime-training` latest is 1.19.2 (Sep 3, 2024) with only Linux x86-64 wheels listed; no macOS wheel. — [PyPI onnxruntime-training](https://pypi.org/project/onnxruntime-training/)
- ORT training docs (get-started page) show no deprecation notice and list Android/iOS tutorials; no platform list there. — [ORT on-device training](https://onnxruntime.ai/docs/get-started/training-on-device.html)
- coremltools updatable models: only convolutional and fully-connected layers can be updated; losses: MSE and categorical cross-entropy; optimizers: SGD and Adam; epochs set explicitly. — [coremltools updatable NN classifier guide](https://apple.github.io/coremltools/docs-guides/source/updatable-neural-network-classifier-on-mnist-dataset.html)

### Inferences
- INFERENCE (equivalence): `score = softmax(100 * [e.t_good, e.t_bad])[0]` = `sigmoid(100*(e.t_good - e.t_bad))`, identical to pyiqa's output when (1) `embed` is the unit-normalized image feature (the export already gives this), (2) t_good/t_bad are the exact normalized text features, (3) the scale equals the checkpoint's `logit_scale.exp()` (the commonly cited value is 100 for OpenAI RN50; I did not verify it from the checkpoint here — read `clip_model.logit_scale.exp().item()` once in Python), and (4) pyiqa's patched CLIP forward normalizes `text_features` (not seen because the CLIP forward patch was not fetched). Check with a numeric parity test on ~50 photos against the current ONNX `score` output (should agree to ~1e-5).
- INFERENCE: the two baked "prompt vectors" are 2 text features (one per class), not the 16 ctx tokens. New prompts in feature space: export 2x1024 floats from Python (or learn them in C++), then drop the `score` output from the ONNX graph at leisure. Only changing the ctx tokens needs the text encoder, so recompute `prompt_learner(clip)` once in Python and write out 2x1024 floats; no re-export of the image graph required.
- INFERENCE: head = `w.embed + b` (and sigmoid) in C++; no re-export. Threshold-only = one comparison constant.
- LoRA/adapters: merge deltas into base weights in PyTorch (`W += BA*scale`), then `torch.onnx.export` again (opset 17); same size/speed as now. If adapters are not merged the runtime pays for extra ops. Full fine-tune: re-export, same size. RN50 has few linear layers, so merge matters only for attnpool/projection; conv-LoRA needs a merge of conv kernels (works, since linear in weights).
- INFERENCE: ORT training is effectively unavailable for this project: Homebrew 1.32 is built without the training flag, the PyPI training wheel is Linux-only and stale (1.19.2), and the ORT training API would still need offline artifact generation in Python. Building ORT from source with `--enable_training_apis` on macOS may work per the docs, but I did not verify it, and it contradicts the "Homebrew ORT" constraint. Not worth it for a head that is hand-writable.
- INFERENCE: Core ML updatable models would force converting the image tower to Core ML (a second runtime next to ORT) and only the final fully-connected layers would be updatable; ORT's CoreML EP (enabled in the Homebrew build) is for inference only. Not recommended beyond a fully-connected head, which is already trivial in C++.

### Gaps
- Did not confirm whether the 1.32 ORT release has training APIs in the shared lib or whether training was formally deprecated; no deprecation notice found, nor a positive macOS statement.
- Did not fetch pyiqa's patched `clip/model.py` to confirm text feature normalization and the exact logit_scale value.
- Did not verify coremltools support for ML Program (non-NN) updatable models.

## 4. Licences

### Takeaway
Code: OpenAI CLIP is MIT; pyiqa is PolyForm Noncommercial 1.0.0 (plus S-Lab components); CLIP-IQA is S-Lab License 1.0 (non-commercial). No explicit licence was found for the learned CLIP-IQA+ prompt weights as files, so they most safely inherit the non-commercial terms of CLIP-IQA/pyiqa (INFERENCE). Vanilla CLIP plus own data and own prompts is the clean route.

### Cited Findings
- OpenAI CLIP is MIT, Copyright (c) 2021 OpenAI. — [openai/CLIP LICENSE](https://raw.githubusercontent.com/openai/CLIP/main/LICENSE). The model weights are distributed from the same repo's download links; this check did not include a separate statement on weights, but pyiqa vendors the licence as `LICENSE-OpenAI-CLIP` (MIT). — [IQA-PyTorch LICENSE-OpenAI-CLIP](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/LICENSE-OpenAI-CLIP)
- pyiqa LICENSE is PolyForm Noncommercial License 1.0.0, Copyright 2022 Chaofeng Chen: "Any noncommercial purpose is a permitted purpose"; personal use for research, study or hobby projects with no anticipated commercial application is permitted. — [IQA-PyTorch LICENSE](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/LICENSE)
- The pyiqa README: licensed under PolyForm Noncommercial 1.0.0 "and the NTU S-Lab License for applicable components"; weights have no stated licence in the README; datasets are collected "for academic, research, and educational purposes" and users should follow original creators' terms. Repo contains LICENSE-OpenAI-CLIP, LICENSE-S-Lab, THIRD_PARTY_NOTICES.md. The GitHub UI showed "MIT license" next to the file list, which conflicts with the README statement (probably the vendored CLIP licence; unconfirmed). — [IQA-PyTorch README](https://github.com/chaofengc/IQA-PyTorch)
- CLIP-IQA (IceClear) is S-Lab License 1.0: "Redistribution and use for non-commercial purpose ... are permitted"; for commercial use "contact the contributor(s)". README: "licensed under NTU S-Lab License 1.0"; it hosts a CLIP-IQA+ KonIQ checkpoint (`iter_80000.pth`). — [S-Lab LICENSE](https://raw.githubusercontent.com/IceClear/CLIP-IQA/main/LICENSE); [CLIP-IQA README](https://github.com/IceClear/CLIP-IQA)
- pyiqa's learned prompts file is `CLIP-IQA+_learned_prompts-603f3273.pth` (plus full-network `CLIPIQA+_RN50_512`/`ViTL14_512` checkpoints). — [clipiqa_arch.py](https://raw.githubusercontent.com/chaofengc/IQA-PyTorch/main/pyiqa/archs/clipiqa_arch.py)
- KonIQ-10k: dataset record states CC-BY 4.0 "with the following exceptions": "The images in this dataset are individually licensed under one of the various Creative Common licenses", per-image info in the YFCC100M metadata; credit via citation. — [DaRUS KonIQ-10k](https://darus.uni-stuttgart.de/dataset.xhtml?persistentId=doi:10.18419/darus-2435). The Konstanz site says only that it is "freely available to the research community". — [KonIQ-10k page](https://database.mmsp-kn.de/koniq-10k-database.html). The paper says images were filtered to Creative Commons licences allowing editing and redistribution. — [arXiv 1803.08489](https://arxiv.org/abs/1803.08489)
- Homebrew's onnxruntime formula is MIT. — [onnxruntime.rb](https://raw.githubusercontent.com/Homebrew/homebrew-core/master/Formula/o/onnxruntime.rb)

### Inferences
- INFERENCE: the learned CLIP-IQA+ prompts (and any model derived by fine-tuning starting from them) are a derivative of the IceClear work trained on KonIQ and shipped by pyiqa; the closest applicable terms are S-Lab 1.0 / PolyForm Noncommercial. No file-level weights licence was found. The shipped ONNX (153 MB) embeds those prompts, so it carries that uncertainty. The owner's stated verbal permission from an author is not evidence I could verify, and it would be wise to get it in writing (the owner's own record; not legal advice).
- INFERENCE: training your own head/prompts on your own photos starting from vanilla OpenAI CLIP weights (MIT) does not inherit pyiqa/CLIP-IQA terms, as long as you do not use their prompts, checkpoints or code to init/distill from, and as long as you do not train on KonIQ images/labels without checking the per-image CC licences (some CC variants are NC). Labels about your own photos are your own data.
- INFERENCE: Dropping pyiqa/CLIP-IQA entirely needs: (1) OpenAI CLIP RN50 weights exported to ONNX (image half; MIT); (2) a text side: either two hand-written prompts through the CLIP text encoder once in Python (e.g. "Good photo." / "Bad photo."), or ones learned from your own labels; (3) the C++ score = softmax(scale * cos) with scale taken from the CLIP checkpoint; (4) your own export script instead of pyiqa's. Keep the MIT notice and copyright with any distributed model. Note that this path changes the model's behaviour (zero-shot prompts without CLIP-IQA+ tuning typically score worse; no measurement collected).
- INFERENCE: a personal-use, non-distributed tool most plausibly fits PolyForm Noncommercial "personal use ... hobby" permitted purposes, but if the tool is ever distributed commercially, the baked-in pyiqa/CLIP-IQA+ prompts are the problem to fix.

### Gaps
- No explicit weights licence found for the CLIP-IQA+ prompt files (pyiqa HF model cards not checked; IceClear's release page not checked).
- Did not read the S-Lab/PolyForm texts in full (distribution, derivative-work wording only summarized from fetched summaries).
- OpenAI's CLIP model-card "intended use" restrictions (research-focused, not recommended for deployed commercial use) not fetched; the repo's MIT licence covers code and weights as distributed, but the model card is a separate statement.
- Per-image KonIQ CC licences (YFCC100M metadata) not examined; fraction with NC clauses unknown.
