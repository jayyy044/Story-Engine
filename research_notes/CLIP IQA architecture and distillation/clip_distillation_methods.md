# Distilling a CLIP image encoder into a smaller student: methods, fidelity, data, cost

Scope note: I fetched arXiv HTML/abstract pages and GitHub/HF cards. Most PDFs came back unreadable, so a few numbers rest on a small-model summary of the page (flagged where a source contradicted itself). FitNets, "distilling CLIP into a small model with unlabeled data" (as an exact title), CLIP-TD, and any Apple-Silicon/MPS report were not found; see Gaps.

## 1. Methods: what each does and found (TinyCLIP, MobileCLIP/2, CLIP-KD, DIME-FM, feature-distillation family)

### Takeaway
Published CLIP distillation is almost all image-TEXT: two-tower, contrastive/affinity KL losses, 10M-1B+ pairs, 8-256 GPUs. The one image-embedding-only loss that was ablated (CLIP-KD's feature MSE on L2-normalized embeddings) was the best single loss, which is the closest published match to the target use case.

### Cited Findings
- TinyCLIP: affinity mimicking = L_I2T + L_T2I cross-entropy between student and teacher image-text affinity matrices (softmax over cosine sims, tau=1/50). Weight inheritance is manual (keep first k channels / uniform layers) or automatic (learned binary masks over heads, FFN neurons, embed dims with sparsity loss). Multi-stage, ~25% compression per stage (LAION-400M: 100->75->50->25%). 32 V100/A100 GPUs. Weight inheritance speeds training 1.4x-7.8x vs scratch. — [arXiv HTML 2309.12314](https://arxiv.org/html/2309.12314), [abs](https://arxiv.org/abs/2309.12314)
- TinyCLIP ViT-8M/16 (YFCC-15M) 41.1% ImageNet-1K, claimed 3.5 pts above CLIP ViT-B/16 using 8.9% of its params. — [abs](https://arxiv.org/abs/2309.12314)
- TinyCLIP zoo includes ResNet students trained on LAION-400M: ResNet-30M/Text-29M 59.1% IN-1K, 6.9 GMACs, 1,811 pairs/s; ResNet-19M/Text-19M 56.4%, 4.4 GMACs, 3,024 pairs/s. Teacher and GPU details not stated on the README. — [wkcn/TinyCLIP](https://github.com/wkcn/TinyCLIP)
- CLIP-KD (ViT-T/16 student, teacher ViT-B/16, CC3M+12M, ImageNet zero-shot): baseline 30.6; FD (feature MSE) 34.2; ICL (interactive contrastive) 33.1; CRD (contrastive relational) 31.9; GD (gradient) 31.5; AFD 31.4; FD+ICL 34.6; FD+ICL+CRD (default) 34.9. Paper: "a simple feature mimicry with Mean Squared Error loss works surprisingly well." Masked FD matched FD. — [CLIP-KD](https://arxiv.org/html/2307.12732v2)
- CLIP-KD setup: 32 epochs, AdamW lr 1e-3, wd 0.1, batch 1024, 8 A800 GPUs; weights lambda_FD=2000 (MSE on normalized embeddings is tiny in scale), CRD=1, ICL=1. With LAION-400M ViT-L/14 teacher, distilled ViT-B/16 hit 57.5% IN zero-shot vs 37.0% CC3M+12M baseline. — [CLIP-KD](https://arxiv.org/html/2307.12732v2)
- MobileCLIP: loss = (1-lambda)*CLIP + lambda*distill; distill = KL between teacher and student image-text similarity matrices, both directions, averaged over teachers; lambda 0.75 (B) / 1.0 (small). Teachers: ensemble of two ViT-L-14 (DataComp-XL, OpenAI), 1536-d concatenated embeddings stored in BF16. — [MobileCLIP HTML](https://arxiv.org/html/2311.17049)
- Dataset reinforcement (DataCompDR): store teacher embeddings of augmented images plus 5 synthetic captions (CoCa ViT-L-14); only augmentation PARAMETERS stored, 30 augs/img for DataCompDR-12M, 10 for 1B; ~1.9 TB (12M), ~140 TB (1B). Ablation (ImageNet zero-shot): 1 aug 60.63, 5 aug 64.81, 10 64.74, 30 64.74 (saturates ~5); 0 synthetic captions 60.67, 1 64.88, 2 65.19, 5 64.74. — [MobileCLIP HTML](https://arxiv.org/html/2311.17049)
- MobileCLIP results (DataCompDR-1B; iPhone 12 Pro Max latency; image+text params): S0 67.8% IN, 1.5+1.6 ms, 11.4+42.4M; S2 74.4%; B 76.8%, 10.4 ms, 86.3M image. Claimed 10x-1000x learning efficiency (about 1000x is data efficiency on Flickr30k only). — [MobileCLIP HTML](https://arxiv.org/html/2311.17049)
- MobileCLIP2: better DFN-trained teacher ensemble (DFN2B-ViT-L-14-s39b + DFN2B-ViT-L-14) and fine-tuned CoCa captioners; per-teacher optimal distillation temperature/logit scale 50-90 (within ~5 is similar). Table 8: S0 71.5% IN, 11.4M image params, 1.5 ms; S2 77.2; B 79.4 (abstract says +2.2 over MobileCLIP-B, table diff is 2.6); S4 81.9. Main runs 13B samples, 200k iters, batch 65,536, 32x8 A100-40GB or 16x8 H100. Paper does not distill intermediate features and is not image-only. Aug count inconsistency (30 in text vs 2 in Table 15 for DFNDR-2B). — [MobileCLIP2 HTML](https://arxiv.org/html/2508.20691v1)
- DIME-FM (teacher CLIP ViT-L/14 -> ViT-B/32): three KL terms on cosine-similarity matrices: VL score distillation, pseudo-VL (image embeddings used as pseudo-text via pseudo-inverse of teacher text projection), and an image-image similarity regularizer. Uses ~40M public images (ImageNet-21K, GCC-15M, YFCC-14M) + ~28.4M unpaired sentences (28.6M elsewhere in paper). Student beats CLIP-ViT-B/32 on avg ELEVATER zero-shot 61.4 vs 60.3, linear probe 79.2 vs 78.2. 100 epochs, batch 12,288; only random crop/flip as augmentation, stronger RandAugment-style hurt. No retrieval results; GPU count not stated. — [DIME-FM ar5iv](https://ar5iv.labs.arxiv.org/html/2303.18232), [abs](https://www.arxiv.org/abs/2303.18232v2)
- DIME-FM authors chose logit distillation over feature distillation to avoid dimension mismatch (via search-result summary, not verified in paper text). — [search summary](https://arxiv.org/pdf/2303.18232)
- Relational KD (RKD): distance-wise and angle-wise losses transfer relations among examples rather than per-example outputs; students can beat teachers in metric learning. No numbers on the abstract. — [RKD abs](https://arxiv.org/abs/1904.05068)
- Feature distillation improves fine-tuning (Wei et al.): FD as post-processing of existing representations (incl. CLIP) gives MIM-like "optimization friendliness"; CLIP ViT-L reaches 89.0% IN-1K after fine-tuning. This is about improving a model's own features for fine-tuning, not shrinking a model; the loss was not stated on the fetched page. — [abs](https://arxiv.org/abs/2205.14141)
- EfficientViT-SAM (analogous image-encoder-only recipe): stage 1 distills SAM-ViT-H image embeddings into EfficientViT with L2 loss, stage 2 end-to-end fine-tune on SA-1B; 48.9x TensorRT A100 throughput vs SAM-ViT-H; COCO zero-shot mAP 46.6 (L2) vs 46.5. GPU count not found. — [EfficientViT-SAM](https://arxiv.org/html/2402.05008v2)

### Inferences
- INFERENCE: for a single-tower, embedding-only target, the TinyCLIP/MobileCLIP/DIME-FM text-side machinery is unnecessary; the relevant evidence is CLIP-KD's FD result, the 2404.16637 image-only result (section 2), and the EfficientViT-SAM image-embedding L2 recipe.
- INFERENCE: relational/similarity-KL losses (RKD, DIME-FM udist, affinity) could be added as a regularizer but CLIP-KD found CRD/GD/AFD all worse than plain FD alone.
- INFERENCE: CLIP-KD FD with lambda=2000 suggests scale the MSE on unit-normalized vectors heavily, or equivalently use 1-cosine.

### Gaps
- FitNets (hint-layer intermediate matching) not fetched. Exact title "Distilling CLIP into a small model with unlabeled data" not located; nearest found: DIME-FM, PromptKD (2403.02781), SynCDR baseline (2401.00420, unlabeled-image similarity-matching CLIP ViT-L -> ResNet-50; only seen in a search summary).
- CLIP-TD, TinyCLIP loss-ablation numbers (PDF/HTML summary gave no tables), MobileCLIP2 total GPU-hours: not found.
- MobileCLIP v1 paper reports no total GPU-hours, only per-epoch wall clock on DataCompDR-12M with 8xA100-80GB: 1.3 h/epoch (all reinforcements stored), 4.1 h (captions only), 21.1 h (online distillation).

## 2. Image-only distillation: fidelity, in-domain vs out-of-domain

### Takeaway
Image-only embedding distillation works and is published (2404.16637), using L2 on normalized embeddings with a linear projection. Students keep most but not all of the teacher's zero-shot accuracy (about 75-98% across datasets with a ~11M student). Direct cosine-to-teacher numbers for a ResNet50->small case are not published in what I found.

### Cited Findings
- 2404.16637: L2 loss between normalized student and teacher image embeddings, no text encoder involved; teacher ViT-B/32 CLIP (DataComp-XL), students EfficientNet/TinyViT 5M/10M/20M with linear projection to 512-d; text tower frozen at test time. Pure feature-distilled TinyViT-11M zero-shot: Pets ~87.5, Flowers ~68.3, Cars ~81.9, Food ~71.9 vs teacher ~89.7, 72.9, 85.4, 82.9. Trained on synthetic SDXL images (265 per class on Pets/Flowers/Cars, 1,011 on Food/ImageNet-100) after 1 epoch pretraining on DataComp-medium; only random square crops; batch 256, AdamW lr 5e-4, 96 epochs fine-tune. On heterogeneous ImageNet-100, gain over pretraining was small. Feature-distilled student degraded less under photo->sketch shift than contrastive students. Param reduction reported inconsistently (92%/93%/88%). — [arXiv HTML 2404.16637](https://arxiv.org/html/2404.16637v1)
- Beyer et al. (function matching, image-only classification KD, relevant methodologically): distilling small datasets (Flowers102 1,020 train images; Pets 3,312; Food101 ~68k; SUN397 ~76k). Out-of-domain images (Pets/SUN397 distilled on Food101 or ImageNet images) still worked "to some extent" but in-domain was best; related images came close to in-domain with longer schedules. ResNet-50 students matched teacher: Pets 91.06 vs 91.03, Food101 87.20 vs 86.24, SUN397 74.26 vs 74.22, Flowers 96.93 vs 97.82 (from scratch 66.38). — [ar5iv 2106.05237](https://ar5iv.labs.arxiv.org/html/2106.05237)
- Community card (non-peer-reviewed, single author): 8.66M ViT student (160px, 512-d) distilled from CLIP B/16 consensus on CC12M (10.97M images, ~2 epochs) hit mean teacher cosine ~0.73-0.77 (feature MSE 0.735/0.738, pure-MSE consensus 0.765/0.763; InfoNCE student 0.54-0.63). Zero-shot reached only ~45-48% of teacher on CIFAR; COCO I2T R@1 0.174 vs teacher 0.487. Feature-MSE won coarse zero-shot and teacher agreement; InfoNCE won fine-grained zero-shot/retrieval. Caveat: target was a rotated multi-teacher consensus, 8.7M tiny model, very different from a RN50 teacher. — [HF card](https://huggingface.co/AbstractPhil/clip-vitb-mini-distilled)
- CLIP-KD: with L2-normalized embeddings the MSE and cosine losses are closely related; no head-to-head cosine vs MSE was found. — [search summary of CLIP-KD](https://arxiv.org/html/2307.12732v2)

### Inferences
- INFERENCE: cosine ~0.73 from a tiny ViT trained on 11M images (the HF card) is a pessimistic reference point; a larger student (e.g., ResNet-18/34 or MobileNet-class with projection to 1024-d) on in-domain images should do better, but no published cosine for this exact case was found.
- INFERENCE: score fidelity depends on downstream score using a small direction in embedding space (text-prompt contrast); matching the embedding in cosine terms, then checking score rank correlation directly, is the right metric. Not from a paper.
- INFERENCE: narrow in-domain data should help a lot per Beyer et al. (in-domain best), but test distribution (event photos) on the same library is not a published setting.

### Gaps
- No found paper reporting student-vs-teacher cosine on in-domain versus out-of-domain unlabeled images for CLIP image-only distillation.
- No ResNet-50 CLIP (RN50) teacher distillation papers found; CLIP-IQA+ specifics were out of scope.

## 3. Data needed and scaling

### Takeaway
Published CLIP-student recipes use millions to billions of samples. The smallest image-only datasets seen: ~1k-76k images (Beyer, classification) and ~265-1,011 synthetic images per class plus a 1-epoch DataComp-medium pretrain (2404.16637). Fidelity vs dataset size for CLIP embeddings specifically was not found as a curve.

### Cited Findings
- DIME-FM: transferability improves with larger image and text corpora and is more sensitive to image corpus size; robustness correlates with image corpus size. Adding public images from broad sources (ImageNet-21K, GCC, YFCC) is the paper's whole approach. — [DIME-FM](https://ar5iv.labs.arxiv.org/html/2303.18232)
- MobileCLIP: reinforced data gave ~100x data efficiency (ImageNet) and ~1000x (Flickr30k) vs non-reinforced; augmentation count saturates ~5. — [MobileCLIP](https://arxiv.org/html/2311.17049)
- Beyer et al.: very long schedules on tiny data (Flowers102 1,020 images, up to 1M epochs) keep improving without overfitting when teacher is recomputed on each augmented view; fixed precomputed teacher targets overfit. — [ar5iv 2106.05237](https://ar5iv.labs.arxiv.org/html/2106.05237)
- 2404.16637: students first pretrained 1 epoch on real DataComp-medium, then fine-tuned on a few hundred to ~1k synthetic images per class; narrow-domain gains strong, heterogeneous domain gains small. — [2404.16637](https://arxiv.org/html/2404.16637v1)

### Inferences
- INFERENCE: with thousands to tens of thousands of in-domain photos, adding public unlabeled images (broad) is likely helpful for generalization (DIME-FM; 2404.16637 pretraining), with the library data as the in-domain fine-tune; neither paper tested this mix with a held-out in-domain eval.
- INFERENCE: no published scaling law for cosine fidelity vs N for small N; recommend measuring held-out cosine at e.g. 1k/5k/20k images yourself.

### Gaps
- No fidelity-vs-dataset-size curves for CLIP image-only KD found.

## 4. Augmentation

### Takeaway
Teacher outputs must be recomputed (or precomputed per augmented view) on the same augmented image; recipes range from crop/flip only to heavy mixup.

### Cited Findings
- Beyer et al.: consistent teacher/student inputs plus aggressive mixup (alpha uniform [0,1]) best; fixed-teacher precompute on a single view fails. — [ar5iv 2106.05237](https://ar5iv.labs.arxiv.org/html/2106.05237)
- MobileCLIP: teacher embeddings stored per augmented view; 5-10 augmentations adequate. — [MobileCLIP](https://arxiv.org/html/2311.17049)
- DIME-FM: random crop, flip only; RandAugment-style hurt. — [DIME-FM](https://ar5iv.labs.arxiv.org/html/2303.18232)
- 2404.16637: random square crop only. — [2404.16637](https://arxiv.org/html/2404.16637v1)
- CLIP-KD: no augmentation described in extracted text. — [CLIP-KD](https://arxiv.org/html/2307.12732v2)

### Inferences
- INFERENCE: sources conflict on strength (mixup helps classification KD; strong aug hurt DIME-FM). Start with crop/flip/mild color jitter; keep the teacher on the exact augmented pixels (teacher is frozen so the user's legality note holds).

### Gaps
- No augmentation ablation specific to CLIP image-only feature KD.

## 5. Training cost, consumer hardware

### Takeaway
Published runs use 8-256 GPUs; no source for training on one consumer GPU or MPS was found.

### Cited Findings
- TinyCLIP 32 V100/A100 — [arXiv HTML](https://arxiv.org/html/2309.12314); CLIP-KD 8 A800, 32 epochs batch 1024 — [CLIP-KD](https://arxiv.org/html/2307.12732v2); MobileCLIP2 32x8 A100-40GB or 16x8 H100, 13B samples — [MobileCLIP2](https://arxiv.org/html/2508.20691v1); MobileCLIP per-epoch times above.
- Community HF student: one 24GB GPU (peak 4.83GB), ~8 h on an A40 for 88k steps at batch 256, CPU image-decode-bound. — [HF card](https://huggingface.co/AbstractPhil/clip-vitb-mini-distilled)
- CLIP-Embed-KD (CIFAR-100 only, preliminary): precomputed class-mean embeddings claim 9x less memory, 8x less time, ~2 pts lower accuracy than running the teacher. — [2404.06170](https://arxiv.org/html/2404.06170v1)
- Size/speed gains: TinyCLIP ViT-8M/16 8.9% of params; MobileCLIP S0 11.4M image params, 1.5 ms iPhone latency; EfficientViT-SAM 48.9x A100 throughput.

### Inferences
- INFERENCE: for tens of thousands of images, precomputing and caching teacher embeddings for K pre-chosen augmented views (MobileCLIP-style) removes the teacher from the training loop; this is feasible on one Mac/consumer GPU, but no source reports such a run.

### Gaps
- Nothing found on MPS or Apple Silicon distillation timings.

## 6. Evaluation: how papers measure "mimics the teacher"

### Cited Findings
- Downstream proxies, not direct embedding fidelity: ImageNet zero-shot (CLIP-KD, TinyCLIP, MobileCLIP, DIME-FM), linear probe and ELEVATER (DIME-FM), image-text retrieval on MSCOCO/Flickr (CLIP-KD, MobileCLIP), distribution-shift sets (DIME-FM, CLIP-KD variants). Direct teacher agreement (mean cosine) appears only in the community HF card. Per-domain zero-shot vs teacher in 2404.16637. — sources as above.

### Inferences
- INFERENCE: for the target, the apt metrics are held-out mean cosine to teacher, score correlation (Spearman/Pearson) and rank agreement on held-out library photos, plus cosine on a shifted set; none of the surveyed papers prescribe this.

### Gaps
- No standard published metric for direct embedding match.
