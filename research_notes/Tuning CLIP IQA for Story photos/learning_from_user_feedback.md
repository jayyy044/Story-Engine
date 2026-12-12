# Learning one person's taste from their own clicks: options, label counts, and whether RL is warranted

## Q1. Personalised image aesthetics (PIAA): how many labels, what gain over a generic model?

### Takeaway
PIAA papers treat personalisation as few-shot adaptation of a generic (often CLIP) model, tested at 10 and 100 labels per user. Reported gains over a generic predictor are modest (a few SRCC points at 10 shots, roughly 0.01-0.10 at 100), and the benchmarks themselves are contested. No paper found reports 50-shot numbers.

### Cited Findings
- Few-shot framing: gathering many ratings from one person is impractical, so PIAA is tied to few-shot/meta-learning (BLG-PIAA bilevel meta-learning across users). Meta-learning needs >10,000 tasks but PIAA databases offer <200 — [KAIST task-vector paper, arXiv 2407.07176](https://arxiv.org/html/2407.07176v1)
- CLIP-based: the task-vector paper uses OpenCLIP ViT-B/16 and ViT-L/14 (main results ViT-L/14); personalises by merging task vectors from general aesthetic/quality models — [arXiv 2407.07176](https://arxiv.org/html/2407.07176v1)
- FLICKR-AES (37 test users, SROCC, 10 trials): 10-shot / 100-shot — PA-IAA 0.543/0.639; PIAA-SOA 0.618/0.691; MTCL 0.667/0.737; task-vector method 0.668/0.748. A ViT-B/16 variant scored 0.562 (10) / 0.607 (100) on REAL-CUR (14 users). The paper gives no numeric generic baseline — [arXiv 2407.07176](https://arxiv.org/html/2407.07176v1)
- Dataset sizes: FLICKR-AES 40,000 images, 210 users (ratings from AMT workers, not the photo owners); AADB 9,958 images, 190 users; PARA 31,220 images — [arXiv 2407.07176](https://arxiv.org/html/2407.07176v1)
- PRAC (arXiv 2607.15752), SRCC averaged across test users, only 10- and 100-shot reported. PARA (40 test users): PRAC 0.707/0.733; best older baseline PIAA-MIR 0.702/0.716; generic predictor without their selection/merging 0.634/0.672. FLICKR-AES: PRAC 0.692/0.778; generic 0.644/0.672. AADB (22 users): PRAC 0.597/0.671; generic 0.541/0.602 — [PRAC](https://arxiv.org/html/2607.15752)
- Reading those tables: the gain of the best method over its own generic no-selection ablation is about +0.07 (PARA), +0.05 (FLICKR) and +0.06 (AADB) SRCC at 10 shots, and +0.06, +0.11, +0.07 at 100 shots. Going from 10 to 100 labels adds only about +0.03 to +0.09 SRCC — computed from the same [PRAC](https://arxiv.org/html/2607.15752) tables.
- XPASS-Vis uses a frozen CLIP ViT-B/16 backbone with NIMA-style head and fine-tunes per user on about 100 of that user's ratings — [arXiv 2606.15629](https://arxiv.org/pdf/2606.15629) (search snippet only; not opened)
- Earlier work: Ren et al. ICCV 2017 adapt a generic model per user and add an active-learning step based on ensemble disagreement — [Ren et al.](https://openaccess.thecvf.com/content_ICCV_2017/papers/Ren_Personalized_Image_Aesthetics_ICCV_2017_paper.pdf) (search snippet only; PDF returned 403, no numbers read)
- Evaluation is contested: Goree et al. (AAAI 2023) found both the benchmark "ground truth" and few-shot personalised predictions serve some users much better than others, and advise against evaluating PIAA on benchmark datasets (they build PR-AADB, a pairwise relabelling of AADB) — [AAAI](https://ojs.aaai.org/index.php/AAAI/article/view/26395)
- USAR (interactive ranking, user picks preferred images then reranks): on FLICKR-AES the fetched table shows near-zero correlations (0.007 at 10 images, 0.034 at 100 images vs PAM 0.039), so the paper's "competitive" claim is weak — [USAR, arXiv 1805.01091](https://ar5iv.labs.arxiv.org/html/1805.01091)

### Inferences
- INFERENCE: these are multi-user datasets where "user" ratings are mostly crowd workers' scores on public images; the owner's Keep/Drop on event photos is a different, easier-to-be-consistent task (one rater, one purpose), so transfer of the exact numbers is loose. Direction (small gain at 10, more at 100, diminishing) probably transfers.
- INFERENCE: with a strong frozen embedding (1024-d RN50 CLIP) plus an IQA score as a prior, a regularised linear model on the owner's labels is the same recipe the papers use (generic backbone + small per-user head), without the meta-learning step.

### Gaps
- No 50-shot numbers in any paper read. No paper found that measures keep/drop for event photos or story selection.
- PRAC's isolated gain from its sample-selection component was not separated from the cohort-merging component in what was retrieved.
- Ren et al. numbers and XPASS-Vis numbers not read.

## Q2. Pairwise preference learning (Bradley-Terry / logistic on feature differences, RankNet): comparisons needed for k weights

### Takeaway
BT with features is logistic regression on feature differences with no intercept. Theory says the error of the MLE shrinks like sqrt(d log d / m) for m comparisons, so the order of magnitude is "d times a few" comparisons for rough weights, many more for tight ones. With strong L2 regularisation and a handful of features (the layout scorer) tens of picks are workable.

### Cited Findings
- Bower and Balzano finite-sample bound for the MLE in BTL with d features: error is O(sqrt(d log(d/delta) / m)) in m comparisons; if the problem-dependent constants are O(1), order d log(d/delta) comparisons suffice for O(1) error. The authors note the bound is not tight — [Bower & Balzano, arXiv 2002.09615](https://ar5iv.labs.arxiv.org/html/2002.09615)
- Classical parametric benchmark cited in minimax work is Theta(d/n) squared-error scaling — [arXiv 2501.18282](https://arxiv.org/pdf/2501.18282) (search snippet; rate statements not verified)
- Rank regression from comparisons: about d N log^3 N / eps^2 comparisons needed (N items) — [Kadioglu et al., arXiv 2105.01463](https://arxiv.org/pdf/2105.01463) (snippet; different setting)
- The BT model is logistic regression when covariates are introduced — [Fang et al. survey, arXiv 2602.10286](https://arxiv.org/html/2602.10286v1) (snippet)
- The reward-model loss in InstructGPT is exactly the pairwise logistic loss: loss = -E[log sigmoid(r(x,y_w) - r(x,y_l))] — [InstructGPT](https://ar5iv.labs.arxiv.org/html/2203.02155)

### Inferences
- INFERENCE (rule of thumb, not from a source): k hand-built layout features (say 5-15) need on the order of 5-10 x k independent picks, i.e. ~50-150, for stable signs and rough magnitudes. A pick of 1-of-3 can be expanded into 2 pairwise comparisons (winner vs each loser), but those are correlated, so count them as roughly 1-1.5 effective comparisons. Use L2 regularisation toward sensible hand-set defaults so early weights stay sane.
- INFERENCE: a 1024-d embedding with a few hundred labels is underdetermined; use ridge/L2 strongly, or PCA to ~16-32 dims, or keep the embedding model as a low-weight additive term over the IQA score.
- INFERENCE: RankNet is the same pairwise logistic loss with a neural net scorer; with linear scoring it is identical to BT logistic regression, so there is no reason to prefer it at this label count.

### Gaps
- No empirical "labels vs accuracy" curve for a linear BT model on CLIP features of personal photos was found.
- RankNet original paper not fetched.

## Q3. Active learning: which photos to ask about first

### Takeaway
Uncertainty sampling (ask where the model is near 50%) is the standard baseline and PIAA papers already use ensemble-disagreement selection, but I found no number for how many labels it saves in this setting. It also introduces sampling bias, which matters here because the review pile is already a non-random subset.

### Cited Findings
- Uncertainty sampling (least-confidence, margin, entropy) is the simplest and most common pool-based query strategy — [NLP active learning survey, arXiv 2210.10109](https://arxiv.org/pdf/2210.10109) citing [Settles 2009](https://research.cs.wisc.edu/techreports/2009/TR1648.pdf)
- Ren et al. (ICCV 2017) pick unlabeled images where an ensemble of regressors disagrees to personalise aesthetics — [Ren et al.](https://openaccess.thecvf.com/content_ICCV_2017/papers/Ren_Personalized_Image_Aesthetics_ICCV_2017_paper.pdf) (snippet)
- PreferSelect (PRAC) ranks images by public disagreement and the user's deviation from the public, and uses the top-ranked as the query set — [PRAC](https://arxiv.org/pdf/2607.15752) (snippet). Its full pipeline beats the generic predictor by 0.05-0.07 SRCC at 10 shots, but this combines selection and merging.
- Active preference learning for reward models: ActiveUltraFeedback reports matching or beating baselines with one-third of the data; random sampling often yields redundant comparisons in low-resource settings — [arXiv 2603.09692](https://arxiv.org/pdf/2603.09692v1) (snippet; LLM-scale, not photos). Theory: classical G/D-optimal design may be ill-suited to preference learning; a new uncertainty heuristic has an instance-dependent label complexity guarantee — [arXiv 2602.01581](https://arxiv.org/html/2602.01581v1) (snippet)
- USAR, an interactive (not active) framework, notes that too much interaction causes "aesthetic weariness" — [arXiv 1805.01091](https://ar5iv.labs.arxiv.org/html/1805.01091)

### Inferences
- INFERENCE: for keep/drop, ask first about photos whose predicted keep-probability is near 0.5 (margin sampling), mixed with a small random slice (say 10-20%) so the model can be calibrated and the bias in Q6 can be measured.
- INFERENCE: the "check these" pile (low IQA score) is already roughly uncertainty-focused if the threshold sits near the owner's decision boundary, so extra active selection adds little there.
- INFERENCE: label savings of "about 2-3x" are the usual claim in the literature; I did not verify a figure for this setting, so do not plan on it.

### Gaps
- No verified label-saving figure for personal photo keep/drop. Settles survey PDF was unreadable via fetch (compressed), so its sampling-bias section was not quoted.

## Q4. Reinforcement learning: bandits, RLHF reward models, policy gradients

### Takeaway
RLHF is "pairwise supervised learning plus a policy-optimisation step"; only the second half is RL, and it exists because LLMs generate outputs from an enormous space. This project only needs the first half. Contextual bandits are legitimate only if the system must choose what to show while learning, and even then a ridge regressor with an exploration bonus is all LinUCB is.

### Cited Findings
- InstructGPT reward model: a 6B model outputs a scalar for (prompt, response), trained with the pairwise logistic loss over C(K,2) comparisons from K=4-9 ranked responses, on 33k training prompts; then PPO fine-tunes the policy in a bandit-style environment (one prompt, one response, one reward) with a per-token KL penalty to the supervised model to limit reward over-optimisation — [InstructGPT](https://ar5iv.labs.arxiv.org/html/2203.02155)
- InstructGPT's abstract: 1.3B InstructGPT preferred over 175B GPT-3 despite 100x fewer parameters — [arXiv 2203.02155](https://arxiv.org/abs/2203.02155)
- LinUCB (Li et al. 2010): payoff assumed linear in context features, per-arm ridge regression, pick highest estimate plus confidence bonus; regret O~(sqrt(K d T)). On Yahoo! Front Page data (33M+ events) it gave about 12.5% CTR lift over a context-free epsilon-greedy bandit; the hybrid model's lift grew when data was scarce (about 20% at 1% of data vs about 8% at full data) — [Li et al., ar5iv 1003.0146](https://ar5iv.labs.arxiv.org/html/1003.0146) and [abstract](https://arxiv.org/abs/1003.0146)
- Unbiased offline bandit evaluation requires logged data from uniformly random arm choice; replay keeps an event with probability 1/K, so T usable events cost about K x T logged events — [Li et al.](https://ar5iv.labs.arxiv.org/html/1003.0146)
- RL does appear in the PIAA literature, e.g. deep RL with user retouching and ranking feedback as training signals — [Lv et al., arXiv 2106.07488](https://arxiv.org/abs/2106.07488v1) (snippet; that is an image-editing action space, not selection)

### Inferences
- INFERENCE, when RL is needed: sequential decisions where today's action changes tomorrow's state, delayed or sparse reward over multi-step trajectories, and a need to explore a large action space. None applies here: each Keep/Drop or 1-of-3 pick is an immediate, single-step label on an item; one story does not change the next story's photos; the action space is a handful of candidates.
- INFERENCE, bandits: the only real "exploration" question is which photos to put in front of the owner. That is active learning (Q3) plus a random slice. LinUCB would work (it is ridge regression in a day of C++) but its regret guarantees address a streaming, high-volume regime; at tens to low-thousands of total labels the exploration bonus is noise next to label noise.
- INFERENCE, policy gradients/PPO: there is no generative policy to optimise; the "policy" is "rank candidates by reward and take top-N", which is an argmax over a learned scorer. Nothing to differentiate through. Overkill, plus reward-hacking risk the KL penalty exists to control.
- INFERENCE, verdict: do not add RL. Train a pairwise/logistic reward model (what the spec already plans) and a pointwise keep/drop classifier, rank with them, and add explicit randomisation for exploration. If a "bandit" is wanted later for choosing which 3 layout variants to show, Thompson sampling on the BT weights (sample w from the Gaussian posterior, show top variants) is a few lines and is the lightest form of it.

### Gaps
- No source directly compares RL against supervised learning for single-user, low-volume keep/drop. The verdict rests on the structure of the problem, not on a head-to-head result.

## Q5. Pitfalls: selection bias, feedback loops, drift, small-data evaluation

### Takeaway
Labels collected only on low-scoring photos are missing-not-at-random; a model trained on them extrapolates poorly to high-scoring photos. Log the propensity of what was shown, include a random slice, and evaluate by held-out event, not random split.

### Cited Findings
- Ratings that exist only where an item was exposed are missing-not-at-random; naive evaluation on observed entries is biased, and inverse-propensity-scoring (IPS) / SNIPS estimators correct it, though the method is sensitive to propensity estimates — [Schnabel et al. 2016, arXiv 1602.05352](https://arxiv.org/pdf/1602.05352)
- Offline policy evaluation from logs is unbiased only under uniformly random (or known-propensity) logging — [Li et al.](https://ar5iv.labs.arxiv.org/html/1003.0146)
- The benchmark ground truth and personalised predictions help some users far more than others, and it is hard to predict who benefits — [Goree et al., AAAI 2023](https://ojs.aaai.org/index.php/AAAI/article/view/26395)
- Wilson intervals keep coverage close to nominal even for very small n; Clopper-Pearson is conservative. Example (1 event in 20): Wilson 95% CI about [0.0089, 0.2361], Clopper-Pearson about [0.0013, 0.2487] — [Wilson/rule-of-three discussion, arXiv 2109.02516](https://arxiv.org/pdf/2109.02516) via search summary
- Small-n warning: CLT-based error bars are unreliable below a few hundred datapoints — [arXiv 2503.01747](https://arxiv.org/pdf/2503.01747) (title only)

### Inferences
- INFERENCE, selection bias: (a) keep a random 10-20% of the "check" pile drawn without regard to score, and occasionally show a few high-score photos, so there are labels across the whole score range; (b) log the score and the selection probability with each label; (c) if training only on the pile, reweight by 1/p (IPS) or accept the model is valid only in that score band.
- INFERENCE, feedback loop: if the model's own predictions decide what the owner sees, future labels reflect the model's blind spots. Fixed by the random slice.
- INFERENCE, drift: taste shifts by season, event type, and the owner's mood; use time-decayed sample weights or periodic refit on a rolling window (e.g. last 6 months), and watch rolling agreement. Not sourced.
- INFERENCE, overfitting to one event: photos within an event are near-duplicates (same people, venue, lighting), so 200 labels from 3 events are effectively far fewer. Evaluate with leave-one-event-out cross-validation (group k-fold by event) and report per-event agreement; random k-fold will overestimate accuracy.
- INFERENCE, small-data: with 50 labels, a 95% interval on accuracy is about +/-13 points (binomial worst case), so differences of a few points between models are not detectable. Compare models on the same held-out events with paired differences; prefer fewer, simpler models.

### Gaps
- No source found on concept drift in personal taste specifically; no source on group-by-event CV for photo preference (standard practice, not cited).

## Q6. The autonomy switch: setting the keep-rate/agreement gate statistically

### Takeaway
Define the gate on the lower confidence bound of the agreement rate between the model's decision and the owner's decision on held-out labels, not on the point estimate, using a Wilson (or exact) interval, and require enough n for the interval to be narrow.

### Cited Findings
- Wilson intervals have near-nominal coverage even at small n; Clopper-Pearson is exact but conservative — [arXiv 2109.02516](https://arxiv.org/pdf/2109.02516) (via search summary)
- Rule of three: with 0 failures in n trials, the 95% upper bound on the failure rate is about 3/n; the Wilson form for 0 successes is 3.841/(n+3.841) — same source family, [arXiv 2109.02516](https://arxiv.org/pdf/2109.02516) (via search summary)
- The exact Clopper-Pearson zero-failure bound is 1-(alpha/2)^(1/n), about 3.69/n at two-sided 95% — stated from my own knowledge in the search tool's answer, not from a source; verify before use.

### Inferences
- INFERENCE, worked numbers (binomial arithmetic): if the owner accepts the system's decision on n reviewed items with no disagreements, 95% one-sided upper bound on disagreement is about 3/n: n=30 gives <=10%, n=60 gives <=5%, n=100 gives <=3%. If you want disagreement below 5% with 95% confidence and allow some misses, you need roughly 60+ clean reviews, more with misses.
- INFERENCE, rule: switch off review for a bucket only when the Wilson lower bound on agreement exceeds a target (e.g. 95% LB above 0.90), measured on fresh, held-out decisions made while the model was NOT trained on them (rolling, last N). Evaluate per score band (a photo with IQA 0.2-0.3 may be safe to auto-drop while 0.4-0.5 is not).
- INFERENCE, asymmetry: auto-dropping a good photo costs a lost memory (silent, never noticed); auto-keeping a bad photo costs a glance. Gate auto-drop on a stricter bound than auto-keep.
- INFERENCE, keep a permanent audit sample: after autonomy is on, still show a random ~5-10% for review, so drift is detected and the gate re-closes automatically when the Wilson lower bound falls below target. This doubles as the unbiased label stream for Q5.
- INFERENCE, do not use a keep-rate by itself: a high keep rate says what the owner approves of among what the system shows, not whether the system's drops are right. Measure agreement on the decisions the system would make.
- INFERENCE: sequential peeking at a fixed threshold inflates false passes; use the Wilson bound on a fixed-size rolling window rather than re-testing after every click.

### Gaps
- Did not find a source for sequential/anytime-valid gating (e.g. confidence sequences) in this setting; the rolling-window rule is a pragmatic substitute.

## Overall verdict (all INFERENCE, grounded in the findings above)
- Do not use RL. The problem is single-step supervised: a reward model (BT logistic regression on features, already in the spec) plus a keep/drop classifier. RLHF's reward-model stage is pairwise logistic regression; the PPO stage has no counterpart because there is no generative policy.
- Cheap upgrades with real payoff: random exploration slice with logged propensities, group-by-event cross-validation, ridge-regularised linear head on CLIP features and IQA score, Wilson lower-bound gate with a permanent audit sample.
- Label expectations: tens of labels give rough signs for a handful of features; around 100 labels give the gain size seen in PIAA papers (0.05-0.10 SRCC over generic); returns diminish past that unless features are rich.
