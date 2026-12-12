# Ladder of CLIP-IQA+ adaptation methods (frozen RN50 image encoder, one person's taste)

Note: ranked by invasiveness, 1 (nothing learned) to 6 (everything learned). Numbers are from papers on other tasks unless stated; none is for a single-person taste with tens to thousands of labels.

## Q1. Methods 1-2: no learning and prompt engineering (threshold calibration, antonym prompts, ensembles)

### Takeaway
Zero-shot CLIP-IQA (hand-written "Good photo."/"Bad photo." pair) gets SROCC about 0.6-0.74 on in-the-wild IQA sets, and training-free tweaks add a few points. Calibrating a threshold from clicks is a one-number fit that I found no paper on; it is plain statistics.

### Cited Findings
- Zero-shot CLIP-IQA (RN50) SROCC / PLCC: KonIQ-10k 0.695/0.727, LIVE-itW 0.612/0.594, SPAQ 0.738/0.735. — [CLIP-IQA paper, ar5iv](https://ar5iv.labs.arxiv.org/html/2207.12396)
- The score is a softmax over cosine similarities of the image embedding to a positive and negative quality prompt; RN50-based CLIP was used in all experiments. — [CLIP-IQA ar5iv](https://ar5iv.labs.arxiv.org/html/2207.12396); [MA-CLIP](https://arxiv.org/html/2511.09948)
- Training-free "magnitude-aware" extension (MA-CLIP, 2025) on RN50: average SRCC 0.6296 -> 0.6902 (+9.6%) across six IQA sets; KonIQ 0.6846 -> 0.7645, SPAQ 0.7144 -> 0.7725. It adds a feature-magnitude cue to the cosine score, no labels and no training. — [MA-CLIP arXiv 2511.09948](https://arxiv.org/html/2511.09948)
- Pre-trained CLIP (ViT-B/16) with no prompt tuning: LIVEC SRCC 0.598, KonIQ 0.573. — [GRMP-IQA](https://arxiv.org/html/2409.05381v2)
- CoOp paper's baseline for the whole "prompt engineering" idea: zero-shot CLIP uses hand-crafted prompts, and prompt wording is sensitive (motivation for learning prompts). — [CoOp](https://ar5iv.labs.arxiv.org/html/2109.01134)

### Inferences
- INFERENCE: threshold calibration needs roughly 20-50 Keep/Drop clicks near the boundary to place one cut point, and a few hundred to estimate it stably. It changes no model numbers, so embed and score ranking stay identical.
- INFERENCE: prompt ensembles change only the text side, so they can be baked into one 1024-float direction and applied as a dot product at runtime, with no ONNX change.
- INFERENCE: ranking quality stays at the zero-shot level (SROCC around 0.6-0.7); only the cut point moves. This is the floor every later method must beat.

### Gaps
- No primary source quantifying how much threshold calibration alone helps a specific user's taste; not found.
- No source found quantifying gains from hand-written prompt ensembles specifically for IQA (only the MA-CLIP training-free variant).

## Q2. Method 3: prompt learning (CoOp, CoCoOp, MaPLe) and how CLIP-IQA+ used it

### Takeaway
CLIP-IQA+ learned CoOp-style prompt vectors on KonIQ-10k with full training, raising KonIQ SROCC 0.695 -> 0.895 and out-of-domain LIVE-itW 0.612 -> 0.805. In classification, CoOp needs about 2 shots per class to beat zero-shot, but can overfit the training classes.

### Cited Findings
- CLIP-IQA+ initialises prompts from "Good photo."/"Bad photo.", learns only the prompt vectors with CoOp, network weights fixed; trained on KonIQ-10k with MSE, SGD lr 0.002, 100,000 iterations, batch size 64, RN50. — [CLIP-IQA ar5iv](https://ar5iv.labs.arxiv.org/html/2207.12396)
- CLIP-IQA+ SROCC/PLCC: KonIQ 0.895/0.909 (in-domain), LIVE-itW 0.805/0.832, SPAQ 0.864/0.866 (both out-of-domain). — [CLIP-IQA ar5iv](https://ar5iv.labs.arxiv.org/html/2207.12396)
- The paper states no epoch count and I did not retrieve the exact KonIQ train-image count from it. KonIQ is a roughly 10k-image dataset; GRMP-IQA calls the 80% split its full-data setting. — [GRMP-IQA](https://arxiv.org/html/2409.05381v2)
- CoOp: only context vectors are learned (each 512-D, default 16 tokens, init Gaussian std 0.02); all CLIP weights frozen. — [CoOp](https://ar5iv.labs.arxiv.org/html/2109.01134)
- CoOp few-shot: needs "only two shots on average" for a decent margin over zero-shot; about +15% average at 16 shots across 11 datasets; EuroSAT +45%. ImageNet 16-shot RN50: CLIP 58.18, linear probe 55.87, CoOp 62.95. — [CoOp](https://ar5iv.labs.arxiv.org/html/2109.01134)
- CoOp ImageNet RN50 by shots (1/2/4/8/16): 57.15/57.81/59.99/61.56/62.95, against zero-shot 60.33, so on ImageNet CoOp passes zero-shot only at 8 shots. — [Tip-Adapter Table 2](https://ar5iv.labs.arxiv.org/html/2207.09519)
- CoOp training cost, 16-shot ImageNet: 200 epochs, 14h 40min. — [Tip-Adapter Table 1](https://ar5iv.labs.arxiv.org/html/2207.09519)
- CoOp overfitting: gains stall on Food101 and OxfordPets as shots grow; fewer context tokens give better robustness to shift; learning on a specific distribution risks spurious correlations. — [CoOp](https://ar5iv.labs.arxiv.org/html/2109.01134)
- CoCoOp: base-to-new average (11 datasets) CLIP 69.34/74.22 (base/new), CoOp 82.69/63.22, CoCoOp 80.47/71.69. CoCoOp adds a Meta-Net (Linear-ReLU-Linear) producing a per-image token; trained batch size 1, 10 epochs, slower and heavier on GPU memory than CoOp. — [CoCoOp](https://arxiv.org/html/2203.05557)
- Few-shot IQA with CLIP, GRMP-IQA (ICCV 2025, ViT-B/16, not RN50), SRCC at 50/100/200 labels on KonIQ: CoOp 0.692/0.743/0.762; linear probe 0.736/0.770/0.782; LIQE 0.759/0.801/0.832; GRMP-IQA 0.853/0.872/0.883. On LIVEC: CoOp 0.695/0.738/0.746; linear probe 0.664/0.721/0.733; GRMP-IQA 0.836/0.857/0.875. — [GRMP-IQA](https://arxiv.org/html/2409.05381v2)
- GRMP-IQA reports prompt tuning is sensitive to random init when data is scarce; its fix is meta-learned prompt init plus gradient regularisation. — [search summary, arXiv 2409.05381](https://arxiv.org/html/2409.05381v1)
- MaPLe: I did not fetch its numbers (see Gaps).

### Inferences
- INFERENCE: the "2 learned prompt vectors" in your CLIP-IQA+ are the CoOp outcome; the image encoder is untouched, so embed is unchanged. Re-learning those 2 vectors on a personal label set is feasible but text-encoder-side training would need the CLIP text tower and PyTorch, not the exported image-only ONNX.
- INFERENCE: CLIP-IQA+ was trained on thousands of images over 100k iterations at batch 64 (6.4M samples seen, arithmetic only), so it is a many-label method. On tens of labels the GRMP-IQA table shows CoOp (0.69-0.70 SRCC at 50 labels) is no better than zero-shot-level and worse than a linear probe on KonIQ; this is ViT-B/16 data, so transfer to RN50 is uncertain.
- INFERENCE: CoCoOp/MaPLe add classification-generalisation benefits that matter little for one binary-ish keep/drop axis.

### Gaps
- Exact KonIQ-10k training image count as used by CLIP-IQA+ was not stated in the retrieved text.
- MaPLe numbers, per-shot CoOp 11-dataset average values (only in a figure), and any RN50-specific prompt-learning few-shot IQA curve were not found.

## Q3. Method 4: small head on frozen embeddings (linear probe, MLP, Tip-Adapter, CLIP-Adapter, LAION aesthetic predictor)

### Takeaway
Heads on frozen features are the only rung that can be applied at runtime as a few multiply-adds on the existing embed. For IQA, a linear probe beats CoOp at 50-200 labels (KonIQ), while in classification a linear probe needs more than 4 shots per class to match zero-shot; Tip-Adapter-F gives the best classification few-shot curve in this tier.

### Cited Findings
- Linear probe needs "more than 4 shots on average to match the zero-shot's performance" (11 datasets). — [CoOp](https://ar5iv.labs.arxiv.org/html/2109.01134)
- ImageNet RN50, shots 1/2/4/8/16: linear probe 22.17/31.90/41.20/49.52/56.13; CLIP-Adapter 61.20/61.52/61.84/62.68/63.59; Tip-Adapter (training-free) 60.70/60.96/60.98/61.45/62.03; Tip-Adapter-F 61.32/61.69/62.52/64.00/65.51; zero-shot 60.33. — [Tip-Adapter Table 2](https://ar5iv.labs.arxiv.org/html/2207.09519)
- Cost, 16-shot ImageNet: linear probe 13 min; CLIP-Adapter 200 epochs, 50 min; Tip-Adapter no training; Tip-Adapter-F 20 epochs, 5 min. Tip-Adapter-F learns only the cache keys (the few-shot features); encoders and one-hot values stay frozen. — [Tip-Adapter](https://ar5iv.labs.arxiv.org/html/2207.09519)
- CLIP-Adapter adds a bottleneck layer on the features, blended residually with the original features; claims to beat CoOp (no numbers on the abstract page). — [CLIP-Adapter](https://arxiv.org/abs/2110.04544)
- ViT-B/16, 11-dataset average by shots 1/2/4/8/16: Tip-Adapter-F 70.9/73.7/75.6/78.3/80.7; CLIP-Adapter 65.7/66.8/67.7/71.5/75.5; CoOp(16 ctx) 67.6/70.8/74.0/76.8/80.0. — [CLIP-LoRA paper](https://arxiv.org/html/2405.18541v2)
- Few-shot IQA, linear probe on CLIP (ViT-B/16) at 50/100/200 labels: KonIQ SRCC 0.736/0.770/0.782 vs zero-shot 0.573; LIVEC 0.664/0.721/0.733 vs zero-shot 0.598. — [GRMP-IQA](https://arxiv.org/html/2409.05381v2)
- LAION aesthetic predictor V1: linear model on 5,000 SAC image-rating pairs using CLIP ViT-L/14 embeddings. V2: trained on SAC (176,000 image-rating pairs), LAION-Logos (15,000 logo pairs rated 1-10) and AVA (250,000 photos); a simple linear model gave the subjectively best rankings, ReLU MLPs gave slightly lower MSE/MAE. — [LAION blog](https://laion.ai/blog/laion-aesthetics/)
- Repo training script: MLP on 768-d ViT-L/14 embeddings, layers 768-1024-128-64-16-1 with dropout, ReLUs commented out (so effectively linear), MSE loss, Adam lr 1e-3, 50 epochs, 5% validation, data loaded from AVA npy files. — [train_predictor.py](https://raw.githubusercontent.com/christophschuhmann/improved-aesthetic-predictor/main/train_predictor.py)
- LIQE (CLIP ViT-B/32 fine-tuned multitask) reports no few-shot results; trained on six IQA datasets, 70/10/20 split. — [LIQE](https://arxiv.org/html/2303.14968)

### Inferences
- INFERENCE: the LAION predictor shows what a head on frozen CLIP embeddings does at scale (hundreds of thousands of ratings); at 1e2-1e3 labels expect a ridge/logistic regression, not an MLP.
- INFERENCE: a linear head `w . embed + b` on the 1024-float unit-length embed is 1024 multiply-adds in C++ with no ONNX change; a 1024-64-1 MLP is about 66k multiply-adds, still trivial. Embed stays untouched, so near-duplicate cosine grouping and prompt comparisons keep working.
- INFERENCE: smallest set where a linear/logistic head reliably beats threshold calibration: GRMP-IQA shows probe SRCC 0.66-0.74 at 50 labels vs zero-shot 0.57-0.60 on ViT-B/16, so order of 50-100 labels; for a single-person taste, noise in labels may push this higher. Tip-Adapter-style kNN cache over your own labelled embeds is the most label-efficient classification variant at 1-4 shots.
- INFERENCE: a residual design (final score = zero-shot score + small learned correction, strong L2 penalty) guards against the linear probe's weak low-shot start seen in the ImageNet 1-4 shot rows (22-41% vs 60% zero-shot).

### Gaps
- No RN50-specific few-shot IQA linear-probe curve found. The 1024-d RN50 embed has a different geometry than ViT embeds.
- How many of the LAION-Aesthetics predictor training images were used in the final V2 mix is not stated in a single authoritative source.

## Q4. Method 5: parameter-efficient fine-tuning of the encoder (LoRA, adapters, BitFit)

### Takeaway
LoRA is the strongest few-shot method in the CLIP literature (+2-5 points over prompt/adapter methods on ViT-B/16) but I found no RN50 PEFT work; it changes encoder weights and therefore the embed, and needs a new ONNX export.

### Cited Findings
- CLIP-LoRA (ViT-B/16, 11-dataset average, shots 1/2/4/8/16): 72.5/75.5/77.4/80.3/83.0 vs CoOp(16) 67.6/70.8/74.0/76.8/80.0, Tip-Adapter-F 70.9/73.7/75.6/78.3/80.7, MaPLe 66.4/70.5/73.5/76.4/78.6, CLIP-Adapter 65.7/66.8/67.7/71.5/75.5. — [CLIP-LoRA](https://arxiv.org/html/2405.18541v2)
- CLIP-LoRA setup: rank 2 on query/key/value, dropout 0.25, same hyper-parameters for all datasets; about 50 min for 16-shot ImageNet on an A100 80GB; LoRA matrices can be merged into frozen weights so inference cost is unchanged. — [CLIP-LoRA](https://arxiv.org/html/2405.18541v2); [search summary](https://arxiv.org/abs/2405.18541v2)
- Block-LoRA: fine-tuning on ImageNet few-shot with a single 24GB GPU. — [search result summary, arXiv 2501.16720](https://arxiv.org/pdf/2501.16720)
- GRMP-IQA modifies CLIP via meta-learned text and visual prompts, not LoRA; best few-shot IQA numbers found (see Q2 table). — [GRMP-IQA](https://arxiv.org/html/2409.05381v2)
- Searches for LoRA/BitFit/adapter work on CLIP ResNet-50 specifically returned only ViT-based work. — [search results](https://arxiv.org/html/2405.18541v2)

### Inferences
- INFERENCE: LoRA targets attention q/k/v, which RN50 (convolutions plus one attention-pooling layer) lacks; for RN50 the analogues are tuning BatchNorm affine params, last conv block, or the attention-pool layer, none of which I found benchmarked.
- INFERENCE: any encoder tuning alters the 1024-float embed, so existing grouping caches, any head and any prompt vectors must be recomputed against the new embed. Cannot be applied by multiply-adds on the old embed.
- INFERENCE: at one person's tens-to-hundreds of labels, the rank-2 LoRA benefit measured on 16 shots x many classes is not transferable evidence; risk of fitting label noise is high.

### Gaps
- No RN50 LoRA, adapter or BitFit results for CLIP found. No LoRA-on-CLIP-for-IQA few-shot paper retrieved in this pass.
- BitFit-on-CLIP numbers not found.

## Q5. Method 6: full fine-tuning and forgetting

### Takeaway
Full fine-tuning gains in-distribution accuracy but loses robustness and distorts pretrained features; linear-probe-then-fine-tune and weight interpolation (WiSE-FT) are the standard mitigations. It would break embed stability used for dedup and prompt comparisons.

### Cited Findings
- WiSE-FT (ViT-L/14@336): zero-shot ImageNet 76.2%; end-to-end fine-tuned 86.2%; average over five ImageNet shifts falls from 73.3% (zero-shot) to 68.6% (fine-tuned). Weight averaging at alpha 0.5 gives 86.8% ImageNet and 76.9% shifted, with no extra compute. The paper does not directly measure forgetting of zero-shot tasks. — [WiSE-FT](https://ar5iv.labs.arxiv.org/html/2109.01903)
- Fine-tuning vs linear probing (10 shift datasets): ID 85.1 vs 82.9, OOD 59.3 vs 66.2; LP-FT: 85.7 ID, 68.9 OOD; feature change in LP-FT about 20x smaller than FT. — [LP-FT](https://arxiv.org/html/2202.10054)
- Fine-tuning IQA: LIQE fine-tunes CLIP ViT-B/32 on six IQA datasets (70/10/20 splits) and reaches KonIQ-scale SRCC 0.832 only with 200 labels in the GRMP-IQA reproduction. — [LIQE](https://arxiv.org/html/2303.14968); [GRMP-IQA](https://arxiv.org/html/2409.05381v2)
- Full-data IQA ceilings for context: CLIP-IQA+ 80% data KonIQ SRCC 0.895; GRMP-IQA 0.934; LIQE 0.919. — [GRMP-IQA Table 2](https://arxiv.org/html/2409.05381v2)

### Inferences
- INFERENCE: for RN50 (about 38M image-tower parameters in the original CLIP, from background knowledge, not cited) full fine-tuning on tens-to-thousands of labels is the overfitting end of the ladder; labels from one person are small and noisy.
- INFERENCE: forgetting here means the embed no longer sits in the shared image-text space, so prompt-pair reasoning (labels, scenery-vs-people) degrades unless the text side is also retrained, and near-duplicate distances shift so all stored embeds go stale.
- INFERENCE: if ever done, use LP-FT order and WiSE-FT-style interpolation back toward the original weights.

### Gaps
- No measurement found of near-duplicate retrieval degradation after IQA fine-tuning of CLIP.
- No RN50-specific full-finetuning cost figures retrieved.

## Q6. Smallest labelled set at which each rung reliably beats the one before; which keep embed unchanged; what can be applied at runtime

### Takeaway
INFERENCE-heavy: threshold calibration (tens of clicks) -> prompts/ensembles (0 labels, training-free) -> linear or kNN head on embed (about 50-200 labels, from GRMP-IQA probe vs zero-shot) -> prompt learning (many labels, thousands in CLIP-IQA+) -> LoRA/full (hundreds-thousands and a new export). Only the first four leave the embed unchanged.

### Cited Findings
- Classification few-shot crossing points: CoOp beats zero-shot at about 2 shots/class on average (but at 8 shots on ImageNet RN50); linear probe needs more than 4 shots/class; Tip-Adapter (training-free) beats zero-shot from 1 shot on ImageNet; Tip-Adapter-F and CLIP-LoRA lead at every shot count. — [CoOp](https://ar5iv.labs.arxiv.org/html/2109.01134); [Tip-Adapter](https://ar5iv.labs.arxiv.org/html/2207.09519); [CLIP-LoRA](https://arxiv.org/html/2405.18541v2)
- IQA at 50/100/200 labels (ViT-B/16, KonIQ SRCC): zero-shot 0.573, CoOp 0.692-0.762, linear probe 0.736-0.782, LIQE 0.759-0.832, GRMP-IQA 0.853-0.883. — [GRMP-IQA](https://arxiv.org/html/2409.05381v2)
- Methods whose learned numbers sit on the text side or on top of features (prompts, CoOp, linear/MLP head, Tip-Adapter cache) leave the image encoder frozen; LoRA and full fine-tuning change encoder weights. — [CoOp](https://ar5iv.labs.arxiv.org/html/2109.01134); [Tip-Adapter](https://ar5iv.labs.arxiv.org/html/2207.09519); [CLIP-LoRA](https://arxiv.org/html/2405.18541v2)

### Inferences
- INFERENCE, ranked summary (what changes / labels / reported gain / risk / compute / embed / runtime-in-C++):
  1. Threshold calibration: 1 number / about 20-100 clicks / no ranking gain / negligible / none / unchanged / yes (compare).
  2. Prompt ensembles: text direction, fixed / 0 / small training-free gain (MA-CLIP +9.6% SRCC is a different training-free trick) / low / none / unchanged / yes (bake to 1024-vector dot).
  3. Prompt learning (CLIP-IQA+): 2 prompt vectors via text tower / thousands (KonIQ scale) / SROCC 0.695 -> 0.895 / moderate, spurious correlation, init-sensitive at low data / hours GPU / unchanged / yes, after export of the resulting text direction.
  4. Linear/ridge/logistic head or kNN cache: 1024+1 weights or cache of labelled embeds / about 50-200 / SRCC +0.1-0.2 over zero-shot at 50-200 labels on ViT / low with L2 and cross-validation / seconds on CPU / unchanged / yes, 1024 multiply-adds.
  5. LoRA/adapter/BitFit: encoder deltas / hundreds-thousands / +2-5 points over prompt methods in classification, ViT only / medium-high / minutes-hours on GPU / changed / no, new ONNX.
  6. Full fine-tune: all encoder weights / thousands+ / best in-distribution, worst OOD / highest forgetting / hours-GPU / changed / no.
- INFERENCE: practical path for one owner is rungs 1 then 4 (ridge on embed, residual on zero-shot score), with k-fold CV and a calibration check before shipping; reserve 5-6 for if embed regrouping is acceptable.
- INFERENCE: user-click labels on only low-scoring photos create selection bias (no labels on high-scoring photos); a head trained on them will not generalise to the high end unless some high-score photos are also sampled.

### Gaps
- No paper studies single-annotator personalised IQA with CLIP at under 100 labels; closest evidence is GRMP-IQA with 50-200 crowd-averaged MOS labels.
- Learning from pairwise "pick between layout variations" choices (Bradley-Terry loss on embed differences) was not researched here.
