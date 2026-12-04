# Human-in-the-loop, self-improving Instagram Story generation (research notes, 2026-12-03)

Note on sourcing: this came from web-search result summaries. I fetched very few full pages, so details beyond abstracts are unverified. Several 2026 arXiv items appeared only as search hits. I list them as "seen in search" and did not verify them.

## 1. Feedback capture: which signals, relative value, UI patterns

### Takeaway
The best-supported small-data signal is the diff between generated and user-edited output. PRELUDE/CIPHER learns from edits alone. Pairwise choices and short critiques are cheap and also usable. Published evidence ranking signals against each other for this use case was not found.

### Cited Findings
- PRELUDE is a framework in which an LLM agent learns a user's latent preferences purely from historic edits of its outputs. CIPHER infers a natural-language preference description from each edit, retrieves the preferences from the k closest past contexts, and aggregates them into the prompt. It reached the lowest edit-distance cost against baselines, and it needs no fine-tuning. The evaluation used a GPT-4 simulated user, not real people. — [Microsoft Research](https://www.microsoft.com/en-us/research/publication/aligning-llm-agents-by-learning-latent-preference-from-user-edits/), [arXiv 2404.15269](https://arxiv.org/pdf/2404.15269), [NeurIPS 2024](https://neurips.cc/virtual/2024/poster/96078). Code: github.com/gao-g/prelude, per [NSF PAR](https://par.nsf.gov//servlets/purl/10556480).
- Langfuse stores feedback as scores attached to traces (for example a 1/0 thumbs under a "user-feedback" score name). It supports TEXT scores for open-ended comments, as of its 2026-04-10 changelog. — [Langfuse user-feedback docs](https://langfuse.com/docs/observability/features/user-feedback.md), [text scores changelog](https://langfuse.com/changelog/2026-04-10-text-scores.md)
- Pairwise A-vs-B is the format used by the major image-preference datasets and tools. Pick-a-Pic collected user preferences over generated image pairs. HPD v2 has 798,090 preference choices on 433,760 pairs. Label Studio ships a pairwise human-preference template. — [Pick-a-Pic](https://arxiv.org/pdf/2305.01569), [HPSv2](https://arxiv.org/pdf/2306.09341), [Label Studio template](https://labelstud.io/templates/generative-pairwise-human-preference)
- Labelling advice from the Argilla/Label Studio search: ranking is hard when two responses are very similar, and a small, high-quality dataset is a good start. That is one blog's tip. — [Mantis NLP](https://medium.com/mantisnlp/finetuning-an-llm-rlhf-and-alternatives-part-ii-8c1846910625)

### Inferences
- Suggested log schema per story: the full structured output (ordered photo IDs, per-slide text, song ID, template, model and prompt version, random seed). Add the user's action: approve, reject, or edit. Log the final edited structure as a diff (photo swap, reorder, caption rewrite, song swap). Also log an optional one-tap reason chip, optional free text, and timing.
- Value ranking (my judgment): an edited final output is the richest, since it is a near-gold label and CIPHER can turn it into rules. A swap is a pairwise label (chosen over generated) for free. Free-text critique is rich for rule extraction. A binary approve/reject is cheap but carries little information about why. Time-to-decision and implicit signals are noisy.
- Fast-feedback UI: a swipe or keyboard accept/reject. A "show me the 2 closest alternatives" strip per slot (photo, song, caption), so a swap is a choice and not a free edit. Reason chips ("too busy", "wrong vibe", "bad photo"). A voice or text box for a one-line critique. Every edit auto-logged with no extra click.
- Log the candidates that were NOT chosen too. That gives you negatives and propensities for later bandit or off-policy use.

### Gaps
- No empirical comparison of the signal types (value of a rating vs a pairwise choice vs an edit diff) for a single-user creative task. Not found.
- Nothing found on Instagram-Stories-specific feedback UIs.

## 2. Learning approaches for small data

### Takeaway
At tens to hundreds of events, start with (a) retrieval of past examples plus an LLM-maintained preference profile, and (c) a simple model on embeddings for photo choice. Use (b) prompt optimization once you have roughly 20-50+ labelled cases and a metric. (d) fits discrete choices such as songs and templates. (e) is rarely worth it at this scale.

### Cited Findings
**(a) Memory / profile / retrieval**
- CIPHER (above) is the best-documented design: an LLM-distilled preference per example, retrieval by context similarity, aggregation into the prompt. Learned preferences gave a shorter prompt than raw edit history. — [NeurIPS 2024](https://neurips.cc/virtual/2024/poster/96078)
- Mem0 is a memory layer you call from your own app. It has add, search, update, get and history operations, scoped by user_id. A README notes a new algorithm in April 2026, and its published benchmark scores come from the managed platform, so the open-source numbers may differ. Letta (ex-MemGPT) keeps editable memory blocks (such as `human` and `persona`) in the context window, and the agent edits them itself. — [Mem0 docs index](https://docsearch.algolia.com/mcp/docs/repo/mem0ai/mem0), [Letta memory blocks](https://docs.letta.com/guides/agents/memory-blocks), [Letta memory](https://docs.letta.com/agents/memory)

**(b) Prompt optimization**
- DSPy docs say the training set can be very small (5-10 examples) and even unlabelled. — [DSPy optimizers](https://dspy.ai/learn/optimization/optimizers)
- The GEPA FAQ says it can show improvement with as few as 3 examples (+9% on held-out data in one reported case) and recommends a validation set. The GEPA paper reports it beating MIPROv2 on every benchmark, at large rollout budgets. — [GEPA FAQ](https://gepa-ai.github.io/gepa/guides/faq), [GEPA paper](https://arxiv.org/html/2507.19457v1)
- An O'Reilly practitioner guide gives these rules of thumb: BootstrapFewShot at about 10 examples, GEPA at 10-50, MIPROv2 at 200+. It is a secondary source, and the thresholds are heuristics, not official. — [O'Reilly](https://www.oreilly.com/library/view/context-engineering-with/0642572261603/ch06.html)
- I did not search TextGrad or OPRO. I mention them from background knowledge only.

**(c) Reward/preference model on embeddings**
- Personalized image aesthetics assessment (PIAA) is framed as few-shot learning because a single user's labels are scarce. Yun & Choo (KAIST) merge task vectors from general aesthetic and quality models, with a few-shot user sample setting the coefficients, to avoid overfitting. — [arXiv 2407.07176](https://arxiv.org/pdf/2407.07176)
- Goree, Khoo & Crandall (AAAI) argue that PIAA benchmarks' ground truth represents some users better than others and add a pairwise relabeling of AADB (PR-AADB). — [AAAI](https://ojs.aaai.org/index.php/AAAI/article/view/26395/26167)
- Chen et al. 2025 report that changing training-group sampling improved zero-shot PIAA on unseen users by 20.9%. — [arXiv 2502.20518](https://arxiv.org/html/2502.20518v1)
- A 2026-dated preprint (PRAC) uses MLLM embeddings with preference-rich sample mining. Only the search snippet was seen, so I could not confirm its results. — [arXiv 2607.15752](https://arxiv.org/pdf/2607.15752)
- General-population scorers: PickScore (CLIP-H fine-tune on Pick-a-Pic), ImageReward (BLIP-based) and HPSv2 (CLIP fine-tune). In the HPSv2 authors' own comparison, accuracy was 62.9% for PickScore and 65.1% for ImageReward on the ImageReward test set, and 79.8% and 74.0% on HPD v2. HPSv2 scored 65.7% and 83.3%. These come from the HPSv2 authors, who may favor their own model. — [HPSv2](https://arxiv.org/pdf/2306.09341), [Pick-a-Pic](https://arxiv.org/pdf/2305.01569)

**(d) Contextual bandits**
- With a short horizon, Thompson sampling did worse than LinUCB/OFUL in a bootstrap study. It won at longer horizons. — [arXiv 1605.01185](https://arxiv.org/pdf/1605.01185)
- Another comparison found Hybrid Thompson Sampling closest on cold-start MovieLens at longer horizons, and Bayesian methods helped most when the prior was weak. A CEUR paper started with context-free Thompson sampling and then switched to a contextual bandit. — [CS224R paper](https://cs224r.stanford.edu/projects/pdfs/Ela%20Naz%20Sigin%20Anastasiya%20Masalava%20Eva%20Casto%20submission_416288591/CS224R_Final_Paper.pdf), [CEUR](https://ceur-ws.org/Vol-3837/paper_04_ceur_paper.pdf), [Li et al. cold-start](https://arxiv.org/pdf/1405.7544)

**(e) Fine-tuning / DPO**
- OpenAI supports DPO on gpt-4o-2024-08-06 and the gpt-4.1 family. OpenAI recommends SFT on preferred outputs first, then DPO. The data is prompt plus preferred and non-preferred output pairs in JSONL. I found no stated minimum example count. — [OpenAI DPO guide](https://developers.openai.com/api/docs/guides/direct-preference-optimization), [Azure docs](https://learn.microsoft.com/en-my/Azure/foundry/openai/how-to/fine-tuning-direct-preference-optimization)
- Claude: Bedrock fine-tuning of Claude 3 Haiku went GA on 2024-11-01 in us-west-2. It is text-only and needs provisioned throughput for inference. An AWS page states Claude 3 Haiku reached end of life on 2026-09-10. I found no confirmation of fine-tuning for newer Claude models. — [Anthropic announcement](https://www.anthropic.com/news/fine-tune-claude-3-haiku-ga), [AWS blog](https://aws.amazon.com/blogs/aws/fine-tuning-for-anthropics-claude-3-haiku-model-in-amazon-bedrock-is-now-generally-available)
- TRL DPOTrainer takes prompt/chosen/rejected data (explicit or implicit prompt, standard or conversational) and supports LoRA via `peft_config`. The example uses r=32, alpha=16 and a 5e-6 learning rate. — [TRL DPO](https://huggingface.co/docs/trl/en/dpo_trainer), [TRL PEFT](https://huggingface.co/docs/trl/en/peft_integration)

### Inferences
- Photo ranking: embed photos with CLIP/SigLIP and fit a regularized logistic regression on keep/skip labels, or a pairwise Bradley-Terry head on embedding differences. Blend with a general aesthetic scorer as a prior or feature. Start with a few dozen labels and cross-validate. I have no source quantifying data needs.
- Song and template choice: a few dozen options are a small discrete arm set. Use epsilon-greedy or LinUCB with a few context features (mood, time, photo-embedding PCA). Prefer context-free or LinUCB early and Thompson later, per the short-horizon result above.
- Captions and ordering: LLM with retrieved similar past approved or edited stories as few-shot, plus a CIPHER-style rule profile. Add DSPy GEPA when you have an automatic metric.
- DPO or LoRA: not justified at hundreds of events, because the base LLM is a hosted API and the approach is data-hungry. Revisit at thousands of pairs, if ever. That threshold is my guess, not a sourced figure.

### Gaps
- No small-data (under 500 labels) benchmark of CLIP-embedding preference models for one person. Not found.
- TextGrad and OPRO were not researched.
- No stated minimum example counts for OpenAI DPO or for current Claude fine-tuning.

## 3. Using natural-language critique: revise now, persist as rules

### Takeaway
Feed the critique plus the current output to the LLM for a revision (critique-and-revise). Separately distill each critique into a stored, scoped rule that is retrieved later.

### Cited Findings
- Self-Refine alternates FEEDBACK and REFINE with a single LLM, needing no training. It reports about a 20% absolute average gain over one-step generation across seven tasks with GPT-3.5 and GPT-4. Those gains were with model self-feedback, not human feedback. — [arXiv 2303.17651](https://arxiv.org/abs/2303.17651), [NeurIPS 2023](https://papers.nips.cc/paper/2023/hash/91edff07232fb1b55a505a9e9f6c0ff3-Abstract-Conference.html)
- CIPHER's per-edit preference inference and retrieval is the closest published recipe for turning corrections into persistent preference text. — [arXiv 2404.15269](https://arxiv.org/pdf/2404.15269)
- Letta lets the agent rewrite its own `human` memory block, which is one way to maintain a "style guide". — [Letta](https://docs.letta.com/guides/agents/memory-blocks)

### Inferences
- A pipeline: (1) the user says "make it less busy"; (2) revise only the flagged slot, using the structured output; (3) after acceptance, an LLM writes a candidate rule such as "prefer at most 2 text overlays per story", with scope tags and the evidence story IDs; (4) show the rule for one-tap confirm; (5) store it in a versioned style guide; (6) retrieve the top-k relevant rules per generation.
- Rules need expiry, a conflict check and a confidence count. Taste changes, and one off-hand critique should not become a permanent law.
- I did not find sources on rule-conflict handling.

### Gaps
- No evidence on how well LLM-distilled rules generalize from single critiques with real (non-simulated) users.

## 4. Evaluation

### Takeaway
Treat the user's own accept/edit decisions as ground truth. Track acceptance rate, edit distance and pairwise win rate against earlier versions on a frozen held-out set. Use an LLM judge only after it is shown to agree with the user's labels.

### Cited Findings
- CIPHER was evaluated by edit distance cost against the simulated user's target. — [NeurIPS 2024](https://neurips.cc/virtual/2024/poster/96078)
- Eugene Yan's recipe: label a small dataset (he suggests a balanced set with at least 50-100 failures out of 200+ samples), align narrow LLM evaluators and measure precision, recall and Cohen's kappa, then run the eval harness on every config change. He says automated evaluators do not replace periodic human review. — [Product Evals in Three Simple Steps](https://eugeneyan.com/writing/product-evals/), [eval-process](https://eugeneyan.com/writing/eval-process/)
- Hamel Husain (secondhand summaries): anchor judges to human labels, validate with TPR/TNR and keep a held-out partition. MLflow's guide adds an untouched holdout and kappa. — [Pragmatic Engineer](https://newsletter.pragmaticengineer.com/p/evals), [MLflow](https://mlflow.org/articles/llm-judge-calibration/). I did not read Husain's own pages.
- Zheng et al. (MT-Bench) found strong judges such as GPT-4 reach over 80% agreement with human preferences. They also document position, verbosity and self-enhancement biases, and position swapping is the common mitigation. A 2026 preprint (arXiv 2604.23178) reports that style bias dominated (0.76-0.92) over position bias (0.04 or less), as seen in a snippet only. — [arXiv 2306.05685](https://arxiv.org/html/2306.05685v4), [arXiv 2604.23178](https://arxiv.org/html/2604.23178), [Shi et al. 2406.07791](https://arxiv.org/pdf/2406.07791v9)
- Langfuse annotation queues plus score analytics can measure judge-vs-reviewer agreement. — [Langfuse annotation queues](https://langfuse.com/docs/evaluation/evaluation-methods/annotation-queues.md)

### Inferences
- Metrics to track weekly: (1) acceptance with no edits; (2) normalized edit distance per slot (photo set, order, caption, song); (3) pairwise win rate of version N vs N-1 on the same inputs, judged by the user blind; (4) mean edits per story.
- Freeze 30-50 story inputs as a held-out set. Replay them on each prompt or rule change and compare against the user's past decisions where available. Avoid reusing held-out cases for rule extraction.
- With tens of events, confidence intervals are wide. A 10-point acceptance change on 40 stories is mostly noise. Use paired comparisons.
- For judge calibration: have the judge rate stories the user already decided on, and report agreement and kappa on a held-out part. Swap the order for pairwise judging.

### Gaps
- No source on minimum sample sizes for significance in this setting. The point above is my own reasoning.

## 5. Autonomy toggle, drift and feedback loops

### Takeaway
Graduate autonomy by measured per-decision confidence. Set a threshold on held-out data so the error rate of auto-posted items stays under a target, send everything else to a review queue, and keep forced exploration and periodic audits.

### Cited Findings
- Conformal risk control (CRC) for selective prediction: calibrate one threshold on labelled data, and abstain or send to a human when confidence is low. One EMNLP 2026 paper applies it to pairwise LLM judging. A companion paper suggests rolling-window monitoring and recalibration when the threshold drifts, and notes the human-review workflow design is still open. — [EMNLP 2026 main.53](https://aclanthology.org/2026.emnlp-main.53.pdf), [arXiv 2608.26529](https://arxiv.org/pdf/2608.26529), [arXiv 2608.17994](https://arxiv.org/pdf/2608.17994). Only abstracts and snippets were seen.
- Cost-sensitive deferral: one paper derives break-even thresholds from review overhead and expert error rates. — [arXiv 2607.27143](https://arxiv.org/pdf/2607.27143)
- Reward model overoptimization: pushing a proxy reward too hard reduces true performance, shown for both best-of-n and RL (Gao et al., ICML 2023). — [OpenAI summary](https://openai.com/index/scaling-laws-for-reward-model-overoptimization/), [arXiv 2210.10760](https://arxiv.org/abs/2210.10760)
- LangGraph `interrupt()` pauses a graph and returns a value to the caller. You resume with `Command(resume=...)`. It needs a checkpointer (use a durable one in production). The node restarts from its beginning on resume, so code before the interrupt re-runs. The JS docs advise against non-deterministic looping interrupts. — [LangGraph interrupts](https://docs.langchain.com/oss/python/langgraph/interrupts), [add human in the loop](https://docs.langchain.com/oss/python/langgraph/add-human-in-the-loop)

### Inferences
- Graduated levels: (0) human approves everything; (1) auto-approve slots where confidence is high, and human reviews the rest; (2) human-on-the-loop: system drafts and queues stories, user has a veto window; (3) fully autonomous with sampled audits. Move up only after a sustained period at the target agreement and a shadow-mode run (system decides silently, then compare against the human).
- Confidence signals: agreement among several samples or models, a score margin between top choices, a judge score calibrated to the user's labels, and novelty (photos or context far from past data). Escalate on low confidence, on novel inputs, on sensitive content (faces of third parties, location), or after a streak of rejections.
- Guard against taste collapse: keep an exploration fraction (for example 10-20%, my guess), cap repeats of the same song, template or caption pattern, and add a diversity term when ranking. Do not train the generator against its own LLM judge alone, since overoptimization applies to learned proxies.
- Keep a kill switch, a rolling acceptance dashboard, and keep sampling human review even after full autonomy to detect drift.

### Gaps
- No sources on Instagram posting-specific risks (API rules, account safety) because that was out of scope. Not researched.
- No published study of graduated-autonomy rollouts for personal creative tools.

## 6. Existing tools and frameworks

### Takeaway
For a solo developer, a small custom feedback table plus Langfuse (or similar) for traces and annotation is enough. LangGraph is useful for the approval pause. Memory frameworks are optional.

### Cited Findings
- Langfuse: feedback as scores, annotation queues with score configs, TEXT scores, and judge-vs-human agreement analytics. — [Langfuse docs](https://langfuse.com/docs/evaluation/evaluation-methods/annotation-queues.md). A Langfuse guide advises using annotation queues if you do not need your own review UI. — [Langfuse HITL guide](https://langfuse.com/guides/human-in-the-loop-scoring.md)
- Argilla is open source and self-hostable. It has a RankingQuestion added in v1.12.0. I did not confirm that it carries over to v2. Label Studio has a pairwise-preference template. — [Argilla v1.8 docs](https://docs.argilla.io/en/v1.8.0/guides/llms/conceptual_guides/rm.html), [Label Studio](https://docs.humansignal.com/templates/generative-pairwise-human-preference)
- DSPy, GEPA, TRL, LangGraph, Mem0 and Letta: see sections above.
- LangSmith, Braintrust, Humanloop and OpenPipe: not researched. Do not assume their current status.

### Inferences
- A custom review UI is probably better than Label Studio or Argilla here, because you need to see the story (photos, order, text, song) rendered and swap parts. These tools suit label-only tasks.

### Gaps
- No up-to-date status for Humanloop, OpenPipe, Braintrust and LangSmith as of December 2026.

## 7. Case studies of personalization for creative or aesthetic tasks

### Takeaway
Research exists on personalized aesthetics (PIAA) and on general preference models, but I found no public case study of Google Photos, Apple Photos or a similar product learning a user's story or photo-selection taste.

### Cited Findings
- PIAA research: Yun & Choo, Goree et al. and Chen et al. above. Few-shot adaptation is the standard framing.
- Preference models for generated images: Pick-a-Pic / PickScore, ImageReward, HPSv2. These capture crowd taste, not individual taste.
- FERGI scores user preferences for generated images from spontaneous facial expression, an implicit-signal idea. — [arXiv 2312.03187](https://arxiv.org/pdf/2312.03187). Only a title was seen in results.
- PRELUDE/CIPHER is the main personalization-from-edits study. Its user was simulated. — [arXiv 2404.15269](https://arxiv.org/pdf/2404.15269)

### Inferences
- The closest published analogue to this project is PIAA (photo taste) plus PRELUDE (text taste from edits). They are not combined anywhere I found.

### Gaps
- No Google Photos or Apple Photos engineering write-up on learning user preferences was found. Search did not target these directly.
- No real-user case study of LLM preference learning from edits.
- No source on music or song preference personalization was searched.
