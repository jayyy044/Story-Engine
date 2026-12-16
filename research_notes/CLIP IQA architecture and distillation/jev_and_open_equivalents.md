# TypeSafe Jev and open-source equivalents for typed, calibrated photo questions

Scope note: complements `keep_drop_classifiers.md` (trees, Q-Align/Q-Bench numbers, MLX speeds, eye-closed EAR), which is not repeated. About 21 tool calls were used. Jev material is from September-December 2026 and very recent; two key PDFs (TypedBench, Bonn evaluation) could not be read in full (binary PDF, no pdftotext), so only their abstracts are cited.

## 1. What Jev is

### Takeaway
Jev is a hosted, closed, text-first decision model: you send a state plus named typed questions (yes/no "noul", choice, score, and per docs a box type) and get back probabilities in one parallel pass, with no generated text. Image input exists only as a beta `assets` field, with no published image accuracy. Independent evaluations say its probabilities are decent out of the box but not reliably calibrated, and need refitting on your own labels.

### Cited Findings
**Inputs and question types**
- Cloudflare lists `state` (text or structured object), `questions` (map of named questions with type, instructions, optional criteria) and `assets` (optional, **beta**, image inputs such as base64 JPEGs referenceable from state or criteria). Question types: `noul` (yes/no as probability), `choice` (label, confidence, per-option probabilities), `score` (ordered scale; number, confidence, legend, probabilities). — [Cloudflare Jev page](https://developers.cloudflare.com/ai/models/typesafe/jev/)
- TypeSafe's own docs say state can be text, JSON, or images, and add a fourth `Box` type ("Where is it in this image?" returns box coordinates and confidence). Questions are evaluated in parallel and in isolation against the same state; docs recommend splitting judgments into atomic questions and combining in your code. — [docs.typesafe.ai](https://docs.typesafe.ai) (vendor)
- CONFLICT on images: the launch blog says images are "not currently available" ("not on images (yet…)") — [TypeSafe launch post](https://typesafe.ai/blog/introducing-system-one-models-and-jev) (vendor). The docs and Cloudflare (later or more specific) show image support in beta. Treat image support as beta, with no published image accuracy found.
- Vercel lists it as an "evaluation model", max output tokens 0, 32,000-token context, and does not state modalities. — [Vercel AI Gateway](https://vercel.com/ai-gateway/models/typesafe-ai/jev.md)
- An independent review of Jev reports it as answering typed questions about text and did not cover images. — [AWS Builder review](https://builder.aws.com/content/3JmH7ON9tBtYKBo0r4TIQbEgzQr/jev-after-eight-days-of-independent-tests-level-with-mid-price-llms-behind-the-frontier)

**Architecture ("non-generative")** (all vendor, and thin)
- "New model architecture and a parallel sampler"; outputs are typed values with predefined possible outputs, produced "in a single parallel query instead of token by token"; "never makes type errors". Choices above 255 options use a two-stage process. No parameter count or encoder/decoder detail disclosed. — [TypeSafe launch post](https://typesafe.ai/blog/introducing-system-one-models-and-jev)
- The vendor says it is trained with "Reinforcement Learning for Calibrated Decisions (RLCD)", with internals not described. — same post
- TypedBench's abstract mentions open "decoders (0.8B-9B parameters)" and an "open encoder" as other System One-style models (not Jev itself). — [TypedBench abstract](https://arxiv.org/abs/2610.11392)
- Whether Jev is "an encoder with heads" or a "constrained decoder" is not disclosed. The 255-option two-stage detail and "parallel query" hint at a classification-style head over option sets (INFERENCE, see below).

**Latency, price, licence, terms**
- 70-500 ms end to end vs 3-329 s for frontier LLMs (vendor claim). Pricing $0.042 per 1M input tokens, output free. The authors say they cannot prove pricing is not subsidised. — [TypeSafe launch post](https://typesafe.ai/blog/introducing-system-one-models-and-jev); price confirmed on [Cloudflare](https://developers.cloudflare.com/ai/models/typesafe/jev/) and [Vercel](https://vercel.com/ai-gateway/models/typesafe-ai/jev.md)
- Closed, third-party terms (Master Customer Agreement); Cloudflare shows zero data retention "yes". The legal index says a "commitment not to train models on user data" and that ZDR is offered to enterprise customers. No open weights statement. Terms on using outputs (e.g. training your own model on its outputs) were NOT stated in anything I could read; the MCA (https://typesafe.ai/legal/mca) was not fetched. — [Cloudflare](https://developers.cloudflare.com/ai/models/typesafe/jev/), [legal index](https://docs.typesafe.ai/legal.md)

**Calibration: vendor vs independent**
- Vendor: "Calibrated: higher confidence means higher accuracy". Only quoted figure: 90% correct at confidence of 0.9 or more, 40% below (as relayed by the AWS review). No public ECE/Brier/log loss. The launch evals use two LLMs as reference labels, which the authors admit favours OpenAI and Anthropic. — [launch post](https://typesafe.ai/blog/introducing-system-one-models-and-jev), [AWS review](https://builder.aws.com/content/3JmH7ON9tBtYKBo0r4TIQbEgzQr/jev-after-eight-days-of-independent-tests-level-with-mid-price-llms-behind-the-frontier)
- Docs: "confidence" is a derived number from the probabilities (for choice, (p_max - 1/n)/(1 - 1/n)); it is not the probability of being correct. Noul returns only the probability; suggested starting thresholds 0.7 / 0.3 with a middle band; "test with your own data". — [Confidence page](https://docs.typesafe.ai/confidence.md) (vendor)
- Bonn preprint (37 datasets, zero-shot, text): choice probabilities "well calibrated" and support selective prediction; binary probabilities need tuned thresholds (UNFAIR-ToS micro-F1 0.50 to 0.75); weaker on rubric-based judgments and noisy labels. — [arXiv 2609.37647 abstract](https://arxiv.org/abs/2609.37647)
- AWS review (independent, grades its own evidence): Jev ECE 0.161 on a 200-item six-model test vs 0.064 for the best LLM; median ECE 0.157 on social-science tasks, beating 16 of 19 LLMs raw, but after one fitted temperature 15 LLMs beat it; Bespoke 13-subset median ECE 0.071. Direction varies: overconfident on GoEmotions (labels scored 0.80-0.95 matched the human label 15%), underconfident on crash narratives. Probabilities round to 0.01; in a sample 70.4% of choice probabilities were exactly 0; noul clamped to 0.01-0.98. Wording sensitivity: "refund" 0.72 vs "not a refund" 0.47 on the same ticket; renaming rubric labels changed 32.5% of answers in one unreplicated study. Fixing: one temperature on 50 to a few hundred labels cut ECE (Civil_comments from 0.16-0.21 to under 0.025 on a held-out half). — [AWS review](https://builder.aws.com/content/3JmH7ON9tBtYKBo0r4TIQbEgzQr/jev-after-eight-days-of-independent-tests-level-with-mid-price-llms-behind-the-frontier)
- TypedBench abstract: the hosted model is sensitive to wording and "systematically underconfident"; under asymmetric costs, acting on its probabilities can do worse than taking the top answer. — [arXiv 2610.11392](https://arxiv.org/abs/2610.11392)
- Accuracy: trails the best of 19 LLMs on 14 of 15 tasks by a median 11.6 macro-F1; spam 98.33% vs 98.39% for TF-IDF logistic regression. — AWS review (above)
- A search snippet reported a crash-narrative paper (arXiv 2609.24052) and a practitioner transaction-tagging test (89.6% vs 97.35% for a frontier LLM, 1.6% confidently wrong) — not opened; low confidence.

### Inferences
- INFERENCE: "non-generative" most plausibly means a model whose output space is a fixed set of typed slots scored in one forward pass (an encoder-style or multi-head readout over option sets), not a decoder emitting text. Not confirmed anywhere; do not state it as fact.
- INFERENCE: the transferable "Jev experience" is the API shape (named typed questions, one probability per question, atomic questions, thresholds with a middle band), not the model. Jev's own track record says calibrate it on your labels anyway, which is the same recipe that works for open models.
- INFERENCE: for this use case Jev is poor fit even if image beta works: hosted, uploads personal photos, no published image-quality evidence, and nothing says the terms allow using its outputs as training labels.

### Gaps
- Jev's image accuracy, image latency, and image token cost: not found.
- Whether outputs can be used to train other models: MCA not read.
- TypedBench and Bonn paper tables (PDF unreadable); TypeSafe AI Primer page not read.
- The AWS review is a single-author practitioner post (it cites many studies I could not verify individually).

## 2. Open-source pattern equivalents (typed question in, probability out, for images)

### Takeaway
No open model exposes Jev's API for images. The closest are (a) VQAScore-style "P(Yes)" from an open VLM, which is supported by an Apache-2.0 library and many Qwen/Gemma sizes, and (b) CLIP/SigLIP zero-shot or linear heads on embeddings you already have. Preference/reward models (ImageReward, PickScore, HPSv2) are trained for text-to-image prompt alignment and are a poor fit for keep/drop of real photos.

### Cited Findings
**VQAScore (P("Yes") from a VQA model)**
- Definition: probability of "Yes" to "Does this figure show '{text}'?"; reports state of the art on 8 image-text alignment benchmarks; releases data, model and code (t2v_metrics). No calibration claims. — [arXiv 2404.01291](https://arxiv.org/abs/2404.01291)
- t2v_metrics: Apache-2.0; v3.1 supports Qwen2.5-VL (3B-72B), Qwen3-VL (2B-235B), Qwen3.5 (4B-27B), Gemma 3 (4B/12B/27B), PaliGemma (3B); a custom `question_template` plus `answer_template='Yes'` gives yes-probability for arbitrary questions. The page does not mention Apple Silicon/MPS and says most models need 40GB+ GPUs; no speed numbers. — [t2v_metrics repo](https://github.com/linzhiqiu/t2v_metrics)
- Caveat on calibration: VQAScore is a ranking score for alignment; the abstract makes no claim that the probability is calibrated. The old Q-Bench numbers (in the prior note) show open VLMs only about 60-64% on low-level questions.

**Structured decoding / token log-probs on a Mac**
- llama.cpp: Qwen2.5-VL GGUF is supported via libmtmd in `llama-server` (OpenAI-compatible API); a third-party backend maps `logprobs` to `n_probs`; I found no documented yes/no recipe for image prompts. There are reports of vision-encoder outputs differing from the Python reference and worse OCR for Qwen2.5-VL-3B GGUF, so probabilities may differ from reference. — [llama.cpp multimodal docs](https://github.com/ggml-org/llama.cpp/blob/master/docs/multimodal.md), [search result: discussion 14851 / issue 16334](https://github.com/ggml-org/llama.cpp/discussions/14851)
- MLX-VLM: speed/memory estimates in the prior note; logit/log-prob access in mlx-vlm, Outlines, XGrammar: NOT researched (see gaps).

**Open judge / reward models**
- ImageReward: Apache-2.0, "first general-purpose text-to-image human preference reward model", 137k expert comparisons, scores roughly N(0,1) (not probabilities), CUDA-oriented instructions. — [ImageReward repo](https://github.com/THUDM/ImageReward)
- PickScore_v1: 1.0B params, fine-tuned from CLIP-H on Pick-a-Pic; scores text-to-image outputs given a prompt; licence not stated on the HF card. — [HF PickScore_v1](https://huggingface.co/yuvalkirstain/PickScore_v1)
- HPSv2: pairwise preference accuracy 83.3% (HPD v2 test) vs PickScore 79.8%; on the ImageReward test set 65.7% vs 62.9%. These measure generated-image preference, not photo quality. Licence not read. — [HPSv2 / search results](https://github.com/tgxs002/hpsv2)
- Q-Align (score from five level-token softmax; beats CLIP-IQA+ on KonIQ/SPAQ/AVA; CUDA-oriented, 7B): see prior note, `keep_drop_classifiers.md` section 2.
- Prometheus-Vision: not researched.

**Small trained heads with calibration**
- Guo et al. 2017: modern nets are poorly calibrated; temperature scaling, "a single-parameter variant of Platt scaling", is "surprisingly effective" on most datasets tested. — [arXiv 1706.04599](https://arxiv.org/abs/1706.04599)
- Jev's own independent evaluations show the same fix (single temperature on 50-few hundred labels) works for a closed model (section 1, AWS review).
- CLIP-IQA prompt-pair zero-shot, linear head on embeddings, trees: already covered in the prior note and the existing report.

### Inferences
- INFERENCE: ranking by closeness to the Jev experience for one image and several named questions: (1) open VLM with P(Yes) per question via t2v_metrics-like template (closest in behaviour; heavy); (2) linear/logistic heads on the CLIP embedding already in the engine, one per question, calibrated (closest in cost; needs labels); (3) CLIP-IQA prompt-pair scores (zero-shot, but uncalibrated as probabilities).
- INFERENCE: ImageReward/PickScore/HPSv2 should be skipped for keep/drop: they judge prompt-conditioned generations, and their outputs are not probabilities.
- INFERENCE: P(Yes) from a VLM answers each question independently like Jev's atomic questions, and is subject to similar wording sensitivity; use at least two phrasings per question and average.

### Gaps
- Published per-image speed of VQAScore/Qwen on Apple Silicon: none found. MLX-VLM, Outlines, XGrammar logprob support, Prometheus-Vision, SigLIP/SigLIP2 licence and zero-shot calibration, HPSv2/PickScore licences: not verified.
- No published calibration measurement of P(Yes) from VLMs on image-quality or eyes-closed questions found.

## 3. Fit for the owner's use case

### Takeaway
INFERENCE: the best fit is a two-tier "teacher/student" setup that reproduces Jev's interface locally: an open VLM offline answers each typed question with P(Yes), and one calibrated small head per question on the stored CLIP embedding (plus a few cheap pixel features) answers at scan time in milliseconds. Hand-label a few hundred photos to calibrate, because the teacher's probabilities are not trustworthy by themselves.

### Cited Findings
- Hosted Jev latency of 70-500 ms is a vendor claim for text; a local 7B 4-bit VLM is estimated at several seconds per image in the prior note (estimate, not measured). — [launch post](https://typesafe.ai/blog/introducing-system-one-models-and-jev); `keep_drop_classifiers.md` section 2
- 2023-era open VLMs reach about 60-64% on Q-Bench low-level questions (junior human 74%, random 38%). — `keep_drop_classifiers.md` (citing [Q-Bench](https://arxiv.org/html/2309.14181v3))
- Jev's docs advise splitting into atomic questions and combining in code; its docs advise 3-band thresholds. — [docs.typesafe.ai](https://docs.typesafe.ai), [Confidence](https://docs.typesafe.ai/confidence.md)

### Inferences
- INFERENCE (pipeline):
  1. Questions: keep (taste), blurry, too dark, too bright, noisy, eyes closed, near-duplicate, boring. Treat each as an atomic yes/no, as Jev recommends.
  2. Cheap, deterministic where possible: blur (Laplacian variance), exposure (histogram clipping), noise, eyes closed (landmark EAR, see prior note), near-duplicate (embedding cosine + clustering). These do not need a VLM; the head only maps the measurement to a calibrated probability.
  3. Subjective ones (keep, boring): linear head on the 1,024-d CLIP embedding, trained on owner clicks, optionally augmented by VLM P(Yes) labels as extra training signal.
  4. Offline VLM teacher (Qwen2.5-VL or Gemma 3 through a P(Yes) template, MLX or llama.cpp) labels a sample; compare against hand labels first and only use teacher labels for questions where agreement is good.
  5. Calibrate each head (temperature/Platt, or isotonic if more labels) on held-out labels; store thresholds with a middle "uncertain" band like Jev's 0.7/0.3 suggestion.
- INFERENCE: do not build on Jev for images (see section 1 inferences). Do borrow its output schema: `{question: probability}` plus an uncertain band, so the UI can show "probably blurry (0.82)".
- INFERENCE: split by event folder when evaluating (prior-note advice) because photos from the same event are correlated; random splits will overstate calibration.

### Gaps
- Nothing here has been run. VLM-teacher agreement with the owner's labels, and any Mac speed, remain unmeasured.

## 4. Calibration checks and label counts

### Takeaway
Plot a reliability diagram and compute ECE (plus Brier score and log loss) on held-out labels the calibrator never saw. Fit temperature/Platt on tens-to-low-hundreds of labels; but measuring ECE reliably needs more, and binned ECE is biased at small n.

### Cited Findings
- Guo et al.: temperature scaling is a one-parameter fix. — [arXiv 1706.04599](https://arxiv.org/abs/1706.04599)
- Roelofs et al.: binned ECE can under- or over-estimate depending on miscalibration type, eval-set size and bin count; bias is worst for well-calibrated models; recommended estimators are the debiased estimator and ECE_sweep (equal-mass bins, largest feasible bin count); their illustrative figure used n=200 with 15 equal-width bins; experiments used 5,000-25,000 validation examples. No closed-form minimum n. — [arXiv 2012.08668](https://arxiv.org/pdf/2012.08668v3) (via search; paper not opened)
- Practitioner data point: one temperature fit on about 50 labels moved median ECE from 0.180 to 0.080 on Gemma 4 26B; transferred slope plus refit intercept on 50 labels cut mean ECE by 74% (a single practitioner review, secondary). — [AWS review](https://builder.aws.com/content/3JmH7ON9tBtYKBo0r4TIQbEgzQr/jev-after-eight-days-of-independent-tests-level-with-mid-price-llms-behind-the-frontier)
- Jev's evaluations used fitted temperatures varying from 0.65 to 4.45 across judge studies, so no single temperature transfers. — same review

### Inferences
- INFERENCE (not from a source; standard statistics): a reliability diagram with 5-10 equal-mass bins needs roughly 30+ positives and negatives per bin to read, so about 200-500 labels per question for a meaningful picture; with fewer than about 100 labels, report only Brier/log loss with a bootstrap interval, and do not trust bin-level plots.
- INFERENCE: rare labels (eyes closed, noisy) will have few positives; calibrate those on pooled labels across events and use temperature (1 parameter) rather than isotonic (needs more data).
- INFERENCE: check at the decision threshold, not only average ECE: of photos the tool marks "drop" with p >= 0.8, how many did the owner actually drop? This answers "does 0.8 mean 80%" directly. Also re-check after any backbone or prompt change, because calibration is tied to the exact model and wording.

### Gaps
- The Roelofs paper and Guo et al. full texts were not opened, so the ECE formula and exact recommended n are not quoted from them.
- No source giving a minimum label count for reliability diagrams on a binary task.
