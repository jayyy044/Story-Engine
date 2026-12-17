# Robust, deterministic decisions on top of noisy (fp16 GPU / fp32 CPU) model scores

Research date: 2026-12-17. ~17 tool calls; sources are web-search summaries plus a few page fetches. Overall finding: **no source found documents a production system that does exactly "static hash partition + both backends cached" or quantifies flip probability for ML-score cutoffs.** Most of the design below is inference from adjacent practice; each section separates the two.

## 1. Deterministic work assignment (stable rule instead of timing)

### Takeaway
Static/consistent-hash assignment is a known, cheap-coordination technique, but the literature frames it as a load-balancing/locality tool, not a determinism tool. Static schemes lose to work stealing when a worker slows down. No source found for "fixed ratio partition + cache both backends".

### Cited Findings
- A 2026 arXiv pipeline paper measured work stealing vs static sharding under skew: at 8 workers and skew 0.9, stealing sustained 1324 items/s vs 386 for static sharding (3.43x); equal when no skew. Compares stealing vs static sharding, not consistent hashing specifically. — [arXiv 2608.15975](https://arxiv.org/pdf/2608.15975)
- Plain consistent hashing ignores worker heterogeneity and input skew; "Consistent Grouping" (virtual workers sized to capacity) reported up to 2x throughput over key grouping on Apache Storm. — [arXiv 1705.09073](https://arxiv.org/pdf/1705.09073)
- Bounded-load consistent hashing adds a per-worker capacity notion to cap max load. — surfaced in the same search; see [arXiv 1705.09073](https://arxiv.org/pdf/1705.09073) for context (original bounded-load paper not fetched).
- Pull-based work stealing is recommended for compute-heavy, resource-bound work because workers take tasks when they have spare capacity. — [Convex blog](https://stack.convex.dev/work-stealing)
- Numerical background: FP non-associativity is the root cause of inference nondeterminism; more mantissa bits reduce it; FP32 recommended for reproducible runs. — [arXiv 2506.09501](https://arxiv.org/abs/2506.09501)

### Inferences
- Because the decisions only need the *same backend per photo across runs*, a stable rule (e.g. hash(content_id) mod N -> backend, or "photo i goes to GPU if hash < ratio") makes scores reproducible without any dynamic scheduling. The cost: if the GPU is busy, its partition becomes the straggler (the 3.4x-type loss above is the worst case for skewed load; at a few thousand photos the absolute cost is likely seconds to minutes).
- Hybrid (my inference, no source): assign by stable rule, but allow stealing only if the stolen item is *then scored by the owner's backend semantics* is impossible (different hardware); so stealing necessarily breaks determinism. The only deterministic-with-stealing variant is "cache results per (content hash, backend), and decide using a fixed precedence (e.g. prefer fp32 result if it exists)". That makes outcome depend on cache state, not timing, but still varies between first scans.
- Simplest fully deterministic option for 100s-1000s photos: score everything on ONE backend (or compute both once and always decide on the canonical one). Likely cheaper than engineering partitioning.

### Gaps
- No source on "static partition with fixed ratio + both backends cached" in any ML system.
- No head-to-head benchmark of consistent hashing vs stealing on a heterogeneous CPU/GPU pair.

## 2. Content-addressed caching of model outputs in photo apps

### Takeaway
Photo tools store per-asset ML output in a database and handle model change by explicit re-index/migrate; versioning of results is mostly manual. Little documented about content-hash keys or stability guarantees.

### Cited Findings
- Immich stores an image embedding per asset (used by smart search and duplicate detection); changing the CLIP model requires clearing/re-running the Smart Search job because embeddings from different models can't be compared. (Source is a third-party code-summary site plus user reports, not official docs.) — [Greptile summary](https://www.greptile.com/grepository/immich-app/immich/docs/automated-asset-analysis); [Immich discussion 15835](https://github.com/immich-app/immich/discussions/15835)
- Immich duplicate detection "relies on machine learning and is enabled by default"; keeper preselection prefers larger file size, then more EXIF metadata. — [Immich docs](https://docs.immich.app/features/duplicates-utility)
- Immich duplicate query: cosine-distance (`<=>`) over smart-search embeddings, up to 64 nearest, within `maxDistance`; maintainer was "debating between defaulting to 0.02 or 0.03". Users report 0.05 catches more but also "too many that were just similar". — [Immich PR 8228](https://github.com/immich-app/immich/pull/8228); [answeroverflow thread](https://www.answeroverflow.com/m/1468955248805544120)
- PhotoPrism: setting a new face model does not change existing library; `photoprism faces migrate` re-embeds all faces and keeps person assignments; embeddings/clusters live in the index DB; `photoprism faces audit --fix` repairs normalization. — [PhotoPrism docs](https://docs.photoprism.app/developer-guide/vision/face-recognition/)
- digiKam: similarity range configurable (default 90-100% in duplicates UI); low thresholds (~45%) catch resized/re-encoded variants but pull unwanted matches; recent report (8.5.0) says identical images with contrast variation are missed. — [KDE bug 369051](https://bugs.kde.org/show_bug.cgi?id=369051), [bug 372972](https://bugs.kde.org/show_bug.cgi?id=372972), [bug 496238](https://bugs.kde.org/show_bug.cgi?id=496238)
- Apple Photos: only anecdotal; community notes analysis state in the DB "could be invalidated by a software update or model update". — [osxphotos discussion 1173](https://github.com/RhetTbull/osxphotos/discussions/1173)

### Inferences
- Pattern across tools: key = asset identity (not necessarily content hash), value = embedding/score, invalidation = manual or on model change. For this app, a cache key of (content_hash, model_id, model_version, backend/precision, preprocess_version) is the safe form; I did not find a photo app documenting that exact key.
- Caching makes *rescans* stable but not the *first* scan; first-scan determinism still needs a stable backend assignment (section 1).

### Gaps
- Nothing found on Google Photos or Lightroom ML-result caching/keys (searches returned only Lightroom Enhance docs).
- Apple Photos schema/versioning not found; PhotoPrism/Immich content-hash keys not confirmed.

## 3. Robust thresholding (hysteresis, dead bands, canonical recompute, tie-breaks)

### Takeaway
Hysteresis/dead bands are well documented in electronics and alerting, but for ML scores I found only the related "two-threshold deferral" literature; none addresses floating-point noise. All mappings to this app are inference.

### Cited Findings
- Schmitt trigger: two thresholds give memory; noise inside the band is ignored (example 1.98 V / 1.32 V, 0.66 V margin). — [Plymouth glossary](https://blogs.plymouth.ac.uk/embedded-systems/glossary-2/hysteresis-and-the-schmitt-trigger-glossary-entry/)
- Alert flapping: separate fire/clear conditions and duration requirements reduce flapping when a signal hovers at the threshold. — [Splunk](https://splunk.com/en_us/blog/devops/reducing-alert-noise-ranges-firing-clearing.html)
- Double-threshold classifiers route scores between two thresholds to human review (the uncertain band). — [arXiv 2601.05974](https://arxiv.org/pdf/2601.05974)
- Uncertainty-aware decision boundaries using score plus uncertainty estimate. — [arXiv 2311.11723](https://arxiv.org/pdf/2311.11723.pdf)

### Inferences
- "Canonical recompute near boundary": define band |score - cutoff| < eps (eps >= measured max fp16-vs-fp32 error, e.g. from your own paired run); rescore only those on the canonical backend. Decisions outside the band are provably identical on both backends if noise < eps; inside, canonical decides. Deterministic if the canonical backend is itself deterministic. Pitfall: the *cutoff* (median x 0.9) is also computed from scores, so it moves with noise; compute the median from canonical-rescored or rounded-then-canonical values, and iterate once (rescore band, recompute median, re-check band membership) or widen eps by the median's own noise.
- Hysteresis needs previous state (store last flag in the cache); it prevents flicker across rescans but makes results path-dependent (order of adds). Median cutoffs also shift as photos are added, so even noise-free flags change; a stored previous cutoff plus dead band helps.
- Rounding only moves the boundary (user's own point; agrees with the band argument above).
- Stable tie-breaking: sort key (score_rounded desc, content_hash asc) for top-photo; documented practice not found, standard engineering.

### Gaps
- No source on epsilon-robust comparisons for ML scores or canonical recompute at boundary.
- No source on tie-break conventions in photo tools.

## 4. Near-duplicate clustering stability

### Takeaway
Union-find is single-linkage; chaining and threshold sensitivity are known. Dedupe tools mostly accept this, using conservative thresholds and human review. Stabler alternatives exist but I found little comparative evidence.

### Cited Findings
- Union-find near-dup grouping is described as a single-link variant; pairs above threshold form connected components; results can depend on order/bands. — [Stanford IR text via Bibsonomy](https://www.bibsonomy.org/tag/shingle?lang=ru); [arXiv 1704.05617](https://arxiv.org/pdf/1704.05617)
- Single linkage is known for chaining. — [Wikipedia](https://www.wikipedia.com/wiki/Nearest_neighbor_cluster)
- Near-duplicate relations are not truly transitive (first/last frames of a sequence may differ); CleanPatrick recommends merging by most similar pair. — [arXiv 2505.11034](https://arxiv.org/pdf/2505.11034)
- SemDeDup (Abbas et al.): embeds, clusters with k-means, computes pairwise cosine within clusters, removes one of pairs within eps. NeMo Curator default eps 0.01, examples 0.07; docs recommend inspecting similarity distributions before choosing eps. (Paper abstract does not define eps; NVIDIA docs are inconsistent on direction.) — [arXiv 2303.09540](https://arxiv.org/abs/2303.09540); [NeMo Curator](https://docs.nvidia.com/nemo/curator/latest/curate-text/process-data/deduplication/semdedup.html)
- Other deployed approaches: hierarchical clustering on perceptual hashes (Hamming) — [Octopart](https://resources.altium.com/p/octopart-under-the-hood-image-deduplication); DBSCAN on pHashes — [arXiv 2404.14244](https://arxiv.org/pdf/2404.14244).
- Immich's open to-do: "handle edge case where multiple duplicateIds exist among the found duplicates" (group merging). — [PR 8228](https://github.com/immich-app/immich/pull/8228)

### Inferences
- With cosine <= 0.05 and noise ~1e-3 in embeddings (see section 6 for the reported L2 ~5.7e-4 fp16 vs fp32), only pairs within ~1e-3 of 0.05 can flip an edge; but one flipped edge can merge two whole components under union-find, so group-level instability is amplified relative to edge-level.
- Mitigations (my proposals, not documented in sources): (a) compute edges on canonical backend or with a margin band (edge confirmed only if d <= 0.05 - eps; "uncertain" edges recomputed canonically); (b) require complete-linkage/min-similarity-to-medoid check before merging (limits chaining); (c) add time-proximity constraint (photos from one burst), which fits photo folders; (d) mutual-kNN edges. Stability of these vs union-find under noise was not found in any source.
- At hundreds-thousands of photos, O(n^2) exact pairwise cosine is cheap; no need for approximate search (FAISS) which adds its own nondeterminism.

### Gaps
- No source on FAISS-based dedup determinism, Immich's actual merge semantics, or HDBSCAN/mutual-kNN stability comparisons.

## 5. Golden-reference / canonical-backend designs

### Takeaway
Speculative decoding is the clean analogy: a fast draft proposes, an authoritative target verifies, output equals target-only output by construction. Direct analogue: fast backend screens, canonical backend decides contested items.

### Cited Findings
- Standard speculative decoding accepts draft tokens with probability min(1, p/q) and resamples from a residual distribution, preserving the target distribution; under greedy decoding a draft token is accepted only if it equals the target argmax. — [arXiv 2502.05202](https://arxiv.org/abs/2502.05202); [arXiv 2601.05724](https://arxiv.org/pdf/2601.05724v2)
- Lossy variants (Medusa/EAGLE-style first-token acceptance, relaxed verification) trade exactness for speed. — [arXiv 2607.26627](https://arxiv.org/pdf/2607.26627)
- The guarantee covers the verification rule, not the surrounding engineering. (search summary of above)

### Inferences
- Mapping: GPU fp16 = draft, CPU fp32 = target. Verification = recompute only items inside the uncertainty band. Greedy-style "accept if canonical agrees" is not needed: outside the band the decision is already provably the same given the noise bound; this is cheaper than speculative decoding verification.
- Caveat: the guarantee holds only if the noise bound eps is valid; it must be measured (section 6), not assumed. This is the main failure mode (an unmeasured outlier beyond eps).

### Gaps
- No example found of speculative-style verification applied to thresholded scores in non-LLM systems.

## 6. Quantifying flip risk

### Takeaway
Reported precision drift is small (~1e-4 L2 on embeddings) but I found no practitioner method for flip probability; a simple density-times-noise estimate is my own inference.

### Cited Findings
- FP32 to FP16 L2 embedding distance about 5.74e-04; BF16 drift largest; embedding model choice mattered more than precision; comparisons were same hardware. — [arXiv 2509.18869](https://arxiv.org/html/2509.18869v1)
- CPU vs GPU execution and tensor-core accumulation order differ; bit-exact emulation is non-trivial. — [arXiv 2603.20421](https://arxiv.org/pdf/2603.20421)
- FP16 can produce NaN on some GPU paths while CPU FP32 is fine. — [Intel](https://www.intel.com/content/www/us/en/support/articles/000102780.html)
- Reports give distance drift, not decision-flip counts. — same search results

### Inferences (own estimate, not documented practice)
- If per-item noise has bound eps and scores near the cutoff have density rho (items per unit score), expected flips ~= rho * 2*eps * N_items... i.e. P(flip for one item) ~ 2*eps*f(cutoff) where f is the score density at the cutoff; expected flipped items = N * f * 2 * eps. For N=2000, eps=1e-3 score units, f=2 per unit near cutoff -> ~8 items... compute from your own histogram; this is order-of-magnitude only.
- Best empirical method: run the full folder on both backends once, record max/p99 |delta| and count decisions that differ; use that as eps and as the headline risk number. Report as "N of M decisions differ; band width eps".

### Gaps
- No documented practitioner reporting of decision-flip probability found.
- No data specific to CLIP-IQA+ fp16 vs fp32 deltas; must be measured locally.

## Could not determine
- Whether Immich's current defaults/maxDistance and group-merge semantics (docs did not state them).
- Content-hash keying in any photo app.
- Any real system using fixed-ratio static partition with dual-backend caching.
- Google Photos/Lightroom/Apple internals (only anecdote or nothing).
- Note: web-search tool returned summaries; several claims were not verified by reading the full page (marked above where relevant).
