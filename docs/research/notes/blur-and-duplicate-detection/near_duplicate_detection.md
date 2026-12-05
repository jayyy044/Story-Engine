# Near-duplicate photo detection: methods, thresholds, and fit for one event's photos

Scope: whether "64-bit dHash per photo, duplicates when Hamming <= 10, union-find groups, keep the sharpest" works for a single event's photos (Sony JPEGs, iPhone HEICs, friends' JPEGs recompressed or resized by messaging apps), and what to change. Researched 2026-12-04. Older sources are dated inline.

## How do aHash, dHash, pHash, wHash, and block-mean hashes differ in robustness? Origins and the imagehash library

### Takeaway
All of these hashes squash the image to a tiny greyscale grid, so they survive rescaling, aspect-ratio changes, and mild brightness, colour, or gamma changes. None of them survives rotation, flips, or crops larger than about 10%. Krawetz's original tests ranked pHash most accurate, dHash close behind and as fast as aHash, and aHash worst at about 10x the false positives. No source tests these hashes on "same scene, a moment later" shots.

### Cited Findings
- **aHash (Krawetz, "Looks Like It", 26 May 2011; older source):** shrink to 8x8 ignoring aspect ratio, convert to grey, take the mean of the 64 values, then set each bit to 1 if the pixel is above the mean. Scaling, aspect-ratio changes, and moderate brightness, contrast, or colour changes "should not dramatically change the hash". It can miss matches after gamma or histogram changes, and it fails when content changes (added text, a spliced-in head). — [hackerfactor: Looks Like It](https://www.hackerfactor.com/blog/index.php?/archives/432-Looks-Like-It.html)
- **pHash (same 2011 post):** reduce to 32x32 grey, take a 32x32 DCT, keep the top-left 8x8 low-frequency block, average it without the DC term, and set bits above or below that average. It tolerates gamma and histogram changes and is "very tolerant of minor modifications" (under 25% of the picture), but it is slower. Krawetz's thresholds for aHash and pHash: 0 means very similar, about 5 means "something may differ but probably similar", and 10 or more means "probably a very different picture". — [hackerfactor: Looks Like It](https://www.hackerfactor.com/blog/index.php?/archives/432-Looks-Like-It.html)
- **dHash (Krawetz, "Kind of Like That", 21 Jan 2013; older source):** shrink to 9x8 ignoring aspect ratio, convert to grey, and compare adjacent pixels in each row (8 differences x 8 rows = 64 bits). He claims scaling and aspect-ratio changes leave the hash unchanged, that brightness, contrast, and colour "won't dramatically change the hash value", and that gamma and colour profiles "won't impact the result". His thresholds: 0 = same, 1-10 = "potentially a variation", and ">10 is likely a different image". — [hackerfactor: Kind of Like That](https://www.hackerfactor.com/blog/index.php?/archives/529-Kind-of-Like-That.html)
- **Krawetz's comparison on a 150,000-image repository (2013):**
  - aHash took about 3.75 h, mostly decode and scale time, and produced about 10x more false positives.
  - pHash took over 7 h because of the DCT. It had no false positives or negatives, and all matches scored 2 or less.
  - dHash ran at about aHash speed with "very few false positives". In one case a picture with 2 true matches matched 6 images, i.e. 4 false positives.
  — [hackerfactor: Kind of Like That](https://www.hackerfactor.com/blog/index.php?/archives/529-Kind-of-Like-That.html)
- **Rotation and crops:** in replies on the dHash post, Krawetz says rotated images do not match and that changing dimensions by about 10% through cropping or padding can defeat the hash. — [hackerfactor: Kind of Like That](https://www.hackerfactor.com/blog/index.php?/archives/529-Kind-of-Like-That.html)
- **Python imagehash: licence and version.**
  - Licence is BSD 2-clause. Latest version is 4.3.2, uploaded to PyPI on 2025-02-01. — [PyPI JSON API](https://pypi.org/pypi/ImageHash/json), [setup.py](https://raw.githubusercontent.com/JohannesBuchner/imagehash/master/setup.py)
  - It provides average, perceptual, difference, wavelet, HSV colour, and crop-resistant hashing. Crop-resistant hashing is the only one designed for cropping. The README gives no distance threshold: subtracting two hashes returns the Hamming distance (an unrelated pair in its example scores 33). — [imagehash README](https://github.com/JohannesBuchner/imagehash)
- **imagehash defaults (source, `imagehash/__init__.py`):**
  - `average_hash(image, hash_size=8, mean=numpy.mean)`.
  - `phash(image, hash_size=8, highfreq_factor=4)` resizes to 32x32 and thresholds DCT coefficients at the median, not the mean (lines 259-278).
  - `dhash(image, hash_size=8)` resizes to (9, 8) and sets each bit as `pixels[:, 1:] > pixels[:, :-1]` (lines 302-320).
  - `whash(image, hash_size=8, image_scale=None, mode='haar', remove_max_haar_ll=True)` thresholds at the median (lines 343-392).
  - Every resize uses LANCZOS (antialiased) resampling (line 39).
  — [imagehash source](https://raw.githubusercontent.com/JohannesBuchner/imagehash/master/imagehash/__init__.py)
- **czkawka (Rust):** offers the hash algorithms Mean, Gradient, VertGradient, DoubleGradient, Blockhash (block-mean), and Median, and the resize filters Lanczos3, Nearest, Triangle, Gaussian, and CatmullRom (`czkawka_core/src/tools/similar_images/core.rs` lines 815-831). Hash sizes are restricted to 8, 16, 32, and 64 (`mod.rs` line 137). — [czkawka core.rs](https://raw.githubusercontent.com/qarmin/czkawka/master/czkawka_core/src/tools/similar_images/core.rs), [czkawka mod.rs](https://raw.githubusercontent.com/qarmin/czkawka/master/czkawka_core/src/tools/similar_images/mod.rs)
- **digiKam:** uses wavelet/Haar fingerprints based on the "Fast Multi-Resolution Image Querying" publication. Its docs say a similarity of 100% means exact matches, and that lowering the upper threshold a little below 100% keeps "exact copies, images from series shots, etc." — [digiKam docs: Similarity view](https://docs.digikam.org/en/left_sidebar/similarity_view.html)
- **Benchmark on transformations:** on imagededup's transformed UKBench set (crop to 560x420, horizontal flip, vertical flip, 25-degree rotation, resize to 1:1), the authors conclude that hashing "handles resizing reasonably well but fails on the other transformations". — [imagededup benchmarks](https://idealo.github.io/imagededup/user_guide/benchmarks/)

### Inferences
- For the "same photo received twice" case (a resize plus JPEG recompression, no geometry change), every 64-bit hash should stay well within a few bits, provided both copies are hashed upright. A 9x8 grid averages away recompression noise. Krawetz's claims and the imagededup resizing result support this, but neither isolates recompression, so this is INFERENCE.
- **EXIF orientation must be applied before hashing.** No hash here tolerates rotation (Krawetz). Sony and iPhone files often store landscape pixels with an Orientation tag, while a messaging-app copy is likely re-encoded upright with the tag removed. If the decoder ignores the tag, the original and its copy will hash as different images. The messaging-app behaviour is INFERENCE and not verified in this session.
- **The downscale filter matters.** imagehash uses LANCZOS and czkawka exposes the filter as a parameter. A nearest-neighbour or point-sampled reduction straight to 9x8 aliases, so tiny shifts flip bits. Use area averaging or decode at reduced size with libjpeg/libheif DCT scaling, then box-filter. This is INFERENCE from the sources' choice of filters; no source measures it.
- **Flat images make dHash unstable.** In near-uniform regions (sky, dark venues, night shots), adjacent-pixel differences sit near zero, so sensor noise decides the bits. Such images can both collide with each other and drift apart. This is INFERENCE; no source tested it.

### Gaps
- I found no published head-to-head robustness numbers for block-mean hash (Yang et al. 2006) or wHash against dHash, beyond imagededup's aggregate tables.
- I found no source that measures hash distance specifically for messaging-app recompression (WhatsApp, iMessage, Signal), and no authoritative source on those apps' current resize and quality settings.
- imagehash's crop-resistant hash was not evaluated in any source I read.

## What Hamming thresholds are used for 64-bit hashes, and what do benchmarks show?

### Takeaway
A threshold of 10 on 64 bits is at the loose end of practice. Krawetz calls 10 the edge of "variation". czkawka's 64-bit presets go Very High = 1, High = 2, Medium = 5, Small = 7, and Very Small = 14, which puts 10 between "Small" and "Very Small". imagededup uses 10 as its default, but its own benchmark shows that 10 gives very poor duplicate-class precision on both exact and near duplicates. For true near duplicates (UKBench), no hash reaches useful recall at any threshold without collapsing precision.

### Cited Findings
- **czkawka presets** (`mod.rs` lines 25-31), as max Hamming distance for preset order VeryHigh, High, Medium, Small, VerySmall, Minimal:

  | Hash size | Presets |
  |---|---|
  | 8 (8x8 = 64-bit) | `[1, 2, 5, 7, 14, 40]` |
  | 16 | `[2, 5, 15, 30, 40, 40]` |
  | 32 | `[4, 10, 20, 40, 40, 40]` |
  | 64 | `[6, 20, 40, 40, 40, 40]` |

  The source comment reads: "40 is a little useless in 8 similarity". The presets map to indices in `return_similarity_from_similarity_preset` (`core.rs` lines 793-808). — [czkawka mod.rs](https://raw.githubusercontent.com/qarmin/czkawka/master/czkawka_core/src/tools/similar_images/mod.rs), [czkawka core.rs](https://raw.githubusercontent.com/qarmin/czkawka/master/czkawka_core/src/tools/similar_images/core.rs)
- **czkawka defaults:** the parameters `HashAlg::Gradient, hash_size: 8, FilterType::Lanczos3` at `core.rs` lines 929-937 belong to a test helper (`get_default_parameters` inside the test module). They are not confirmed to be the GUI or CLI defaults. — [czkawka core.rs](https://raw.githubusercontent.com/qarmin/czkawka/master/czkawka_core/src/tools/similar_images/core.rs)
- **Krawetz thresholds:** for dHash, 0 = same, 1-10 = potential variation, >10 = likely different. For aHash and pHash, about 5 means probably similar and 10 or more means probably very different. — [Kind of Like That](https://www.hackerfactor.com/blog/index.php?/archives/529-Kind-of-Like-That.html), [Looks Like It](https://www.hackerfactor.com/blog/index.php?/archives/432-Looks-Like-It.html)
- **imagededup defaults:** `max_distance_threshold: int = 10` for its hashing methods (`hashing.py` lines 202, 251, 334, 378). The dHash target size is `(9, 8)` (line 608). The licence is Apache-2.0, copyright 2019 idealo. — [imagededup hashing.py](https://raw.githubusercontent.com/idealo/imagededup/master/imagededup/methods/hashing.py), [imagededup LICENSE](https://raw.githubusercontent.com/idealo/imagededup/master/LICENSE)
- **imagededup benchmark setup** (benchmark page undated; repo copyright 2019, so likely about 2019-2020; older source):
  - Datasets: UKBench near duplicates (2,550 groups of 4 images at 640x480, 10,200 images total); a transformed set (10,800 images); and an exact-duplicate set (5,100 images).
  - Hardware: CPU only, AWS r5.xlarge.
  - "Class 1" means duplicate pairs.
  — [imagededup benchmarks](https://idealo.github.io/imagededup/user_guide/benchmarks/)
- **imagededup results for dHash and pHash** (C1-P = duplicate-pair precision, C1-R = duplicate-pair recall):

  | Dataset | Method | Threshold | C1-P | C1-R |
  |---|---|---|---|---|
  | Exact duplicates | dHash | 0 | 1.0 | 1.0 |
  | Exact duplicates | dHash | 10 | 0.223 | 1.0 |
  | Exact duplicates | dHash | 32 | 0.0 | 1.0 |
  | Exact duplicates | pHash | 10 | 0.980 | 1.0 |
  | Near duplicates (UKBench) | dHash | 10 | 0.018 | 0.0461 |
  | Near duplicates (UKBench) | dHash | 32 | 0.0 | 0.884 |
  | Near duplicates (UKBench) | pHash | 10 | 0.498 | 0.016 |
  | Near duplicates (UKBench) | aHash | 10 | 0.012 | 0.193 |
  | Near duplicates (UKBench) | wHash | 10 | 0.008 | 0.199 |
  | Transformed | dHash | 10 | 0.138 | 0.117 |

  — [imagededup benchmarks](https://idealo.github.io/imagededup/user_guide/benchmarks/)
- **imagededup conclusions:**
  - For exact duplicates, dHash at distance 0 is "the fastest and most accurate". Keep hashing thresholds low and CNN thresholds high (0.9 or above).
  - For near duplicates, CNN works best at a threshold of 0.5-0.9, and "hashing methods perform poorly".
  - Higher hashing thresholds increase run time.
  — [imagededup benchmarks](https://idealo.github.io/imagededup/user_guide/benchmarks/)
- **imagededup CNN results** (MobileNetV3 embeddings, cosine similarity):

  | Dataset | Cosine threshold | C1-P | C1-R |
  |---|---|---|---|
  | Near duplicates | 0.9 | 0.995 | 0.127 |
  | Near duplicates | 0.5 | 0.0 | 0.999 |
  | Transformed | 0.9 | 0.999 | 0.384 |
  | Exact duplicates | 0.9 | 1.0 | 1.0 |

  — [imagededup benchmarks](https://idealo.github.io/imagededup/user_guide/benchmarks/)
- **California-ND (Jinda-Apiraksa, Vonikakis, Winkler, 2013; older source):** 701 photos from one real user's travel collection, annotated by 10 observers. The annotations are combined into a non-binary probability ground truth, and the site also distributes EXIF and face data. — [Qualinet listing](https://qualinet.github.io/databases/image/california_nd_an_annotated_dataset_for_near_duplicate_detection_in_personal_photo_collections), [Vonikakis datasets page](https://sites.google.com/site/vonikakis/datasets)
- **Rater agreement on California-ND:** "in only 20% of images taken from personal photo-collections, do observers completely agree that a pair may be ND". The dataset's near-duplicate cases include burst shots, zooming, panning, tilting, exposure and white-balance differences, group and portrait photos. — [Vonikakis et al., PhotoCluster, VISAPP 2014, pp. 153-161](https://www.scitepress.org/Papers/2014/47377/47377.pdf)
- **Local-feature methods on California-ND:** SIFT/keypoint-only methods (INDetector, BoVW) reach precision "nearly 1" but recall "below 0.2". The authors conclude that local features alone are not enough for ambiguous same-scene cases, and their best result combined SIFT matching, colour histograms, and timestamps (sF1 about 0.7055 in their Fig. 9). — [PhotoCluster, VISAPP 2014](https://www.scitepress.org/Papers/2014/47377/47377.pdf)
- **Morra & Lamberti, "Benchmarking unsupervised near-duplicate image detection" (Expert Systems with Applications, 2019):** on MFND, the best result was 96% sensitivity at a false positive rate of 1.43e-6. Findings "favor the choice of fine-tuning deep convolutional networks" over off-the-shelf features. — [arXiv 1907.02821](https://arxiv.org/abs/1907.02821)

### Inferences
- **What "precision 0.018 at d<=10" means at event scale.** Arithmetic on the imagededup numbers:
  - UKBench gives about 52M pairs and 15,300 true pairs (2,550 groups x 6 pairs).
  - Recall 0.046 means about 700 true positives. Precision 0.018 then implies about 38,000 false pairs, a pair false-positive rate of roughly 0.07%.
  - At n = 1,500 (about 1.12M pairs) the same rate gives about 800 false pairs.
  - Event photos share venue, lighting, and subjects, so the real rate is probably higher. UKBench is not a personal-photo dataset, so treat this as an order-of-magnitude INFERENCE, not a measurement.
- With union-find, about 800 false edges among 1,500 photos would likely chain much of the event into a few giant groups. Each false edge joins two groups, and single linkage is transitive. INFERENCE.
- UKBench groups show the same object from different viewpoints, which is closer to "same scene a few seconds apart" than to a recompressed copy. dHash recall of 4.6% at d<=10 suggests that 64-bit dHash will miss most bursts that involve any subject or camera motion. INFERENCE: no burst-specific benchmark was found.
- A tight threshold (0-5) is well supported for the "same photo twice" case. On exact copies, pHash keeps 0.98 duplicate precision at 10 while dHash drops to 0.223, so for the recompressed-copy tier pHash (DCT) is the more forgiving choice at the same threshold. INFERENCE from the exact-duplicate table.

### Gaps
- I found no published hash-based (aHash, dHash, pHash) results on California-ND. The PhotoCluster paper compared only SIFT/BoVW-style methods.
- I found no benchmark that reports precision and recall per Hamming threshold from 1 to 15 for 64-bit dHash. imagededup tested only 0, 10, and 32.
- The imagededup benchmark page is undated, and I could not confirm whether its numbers were rerun after the switch to MobileNetV3 in PyTorch.

## Exact vs near vs burst duplicates: are perceptual hashes enough, or do tools use CNN/CLIP embeddings? Thresholds, model sizes, licences

### Takeaway
Hashes are good for exact copies and resized or recompressed copies. For bursts and same-scene shots, published tools and benchmarks move to embeddings with cosine similarity:
- imagededup uses MobileNetV3 with a 0.9 default.
- Immich uses SigLIP2 ViT-B-16 with a maximum cosine distance of 0.01.

Small CPU-friendly encoders with permissive licences exist: MobileNetV3 (2.5-5.5M parameters) and DINOv2-small (22M), both Apache-2.0. MobileCLIP is tiny (11.4M-parameter image encoder) but its weights are under Apple's research-use terms.

### Cited Findings
- **Near-duplicate taxonomy:** near duplicates split into identical NDs (the same digital source after transformations) and non-identical NDs (the same scene or objects). Personal libraries hold many non-identical NDs, which are highly subjective. — [PhotoCluster, VISAPP 2014](https://www.scitepress.org/Papers/2014/47377/47377.pdf) (citing Foo et al. 2007)
- **imagededup CNN:** the default model is "a pytorch MobileNet model v3 that is sliced at the last convolutional layer" (`cnn.py` line 50). The default `min_similarity_threshold` is 0.9 (lines 398, 484). — [imagededup cnn.py](https://raw.githubusercontent.com/idealo/imagededup/master/imagededup/methods/cnn.py)
- **imagededup CNN cost:** CNN runs took about 377-397 s against 25-52 s for hashing on 10k images, CPU only (4 vCPU). On near duplicates, CNN at 0.9 gave duplicate precision 0.995 but recall 0.127. — [imagededup benchmarks](https://idealo.github.io/imagededup/user_guide/benchmarks/)
- **Immich (self-hosted photo manager):** the default config is `"clip": {"modelName": "ViT-B-16-SigLIP2__webli"}` and `"duplicateDetection": {"enabled": true, "maxDistance": 0.01}`. The duplicate search compares embeddings with pgvector `<=>` (cosine distance) and filters `distance <= maxDistance`, restricted to the same asset type. Immich is AGPL-3.0. — [Immich config-file docs](https://raw.githubusercontent.com/immich-app/immich/main/docs/docs/install/config-file.md), [duplicate.repository.ts](https://raw.githubusercontent.com/immich-app/immich/main/server/src/repositories/duplicate.repository.ts), [Immich LICENSE](https://raw.githubusercontent.com/immich-app/immich/main/LICENSE)
- **MobileCLIP and MobileCLIP2** (Apple; CVPR 2024; MobileCLIP2 in TMLR, August 2025), image encoder parameters and latency:

  | Model | Image encoder params | Image latency | Licence |
  |---|---|---|---|
  | MobileCLIP-S0 | 11.4M | 1.5 ms | see below |
  | MobileCLIP-S2 | 35.7M | 3.6 ms | see below |
  | MobileCLIP-B | 86.3M | 10.4 ms | see below |
  | MobileCLIP2-S0 | 11.4M | 1.5 ms | see below |

  - The latency figures are mobile numbers; the highlights tie latency to an iPhone 12 Pro Max.
  - Licences: code MIT, model weights "Apple ML Research Model TOU", data CC-BY-NC-ND. Hugging Face lists the weights as `apple-amlr`.
  — [ml-mobileclip README](https://github.com/apple/ml-mobileclip), [HF API apple/MobileCLIP-S0](https://huggingface.co/api/models/apple/MobileCLIP-S0)
- **Hugging Face model sizes and licences:**
  - google/siglip-base-patch16-224: Apache-2.0, 203M parameters (image and text towers combined).
  - google/siglip2-base-patch16-224: Apache-2.0, 375M parameters (combined).
  - facebook/dinov2-small: Apache-2.0, 22.1M parameters.
  - timm/mobilenetv3_large_100.ra_in1k: Apache-2.0, 5.5M parameters.
  - timm/mobilenetv3_small_100.lamb_in1k: Apache-2.0, 2.55M parameters.
  - laion/CLIP-ViT-B-32-laion2B-s34B-b79K: MIT, 151M parameters.

  — Hugging Face model API: [siglip](https://huggingface.co/api/models/google/siglip-base-patch16-224), [siglip2](https://huggingface.co/api/models/google/siglip2-base-patch16-224), [dinov2-small](https://huggingface.co/api/models/facebook/dinov2-small), [mobilenetv3_large](https://huggingface.co/api/models/timm/mobilenetv3_large_100.ra_in1k), [mobilenetv3_small](https://huggingface.co/api/models/timm/mobilenetv3_small_100.lamb_in1k), [laion CLIP](https://huggingface.co/api/models/laion/CLIP-ViT-B-32-laion2B-s34B-b79K)
- **Morra & Lamberti (2019):** found that fine-tuned deep CNN descriptors beat off-the-shelf descriptors for near-duplicate detection. — [arXiv 1907.02821](https://arxiv.org/abs/1907.02821)

### Inferences
- For a C++ tool without a GPU, the practical embedding route is ONNX Runtime (or similar) with an image-only encoder: MobileNetV3, DINOv2-small, or a SigLIP vision tower. You only need the image tower, so SigLIP's text-tower parameters do not count against you. CPU latency at 224 px was not measured here. INFERENCE: tens of ms per image for small models, which is seconds total for 1,500 photos.
- MobileCLIP's weight licence is research-use terms. Read the "Apple ML Research Model TOU" before shipping it in a distributed app. DINOv2-small and MobileNetV3 (Apache-2.0) are lower-risk choices. This is INFERENCE about fitness, not legal advice.
- Cosine thresholds do not transfer between models. Immich's 0.01 distance (similarity 0.99) on SigLIP2 and imagededup's 0.9 on MobileNetV3 differ because embedding spaces differ, so calibrate on a few labelled events. INFERENCE.
- **Burst and same-scene detection is the hard part.** Even humans fully agree on only 20% of pairs (California-ND). Expect any automatic choice to be "suggest and let the user override", which is also how every commercial product in the next section ships it. INFERENCE.

### Gaps
- I found no published thresholds or accuracy for CLIP, SigLIP, or DINOv2 cosine similarity specifically on burst shots or California-ND.
- I did not obtain CPU (x86 or Apple Silicon) inference timings for these models in C++.

## How do Apple Photos and Google Photos decide what counts as a duplicate? Is capture time used?

### Takeaway
Google documents that stacks are "nearly identical photos of the same subject that were taken together within a short time frame", so capture time is an explicit criterion. Google auto-picks a "Top pick" by undocumented criteria. Apple publicly documents only the workflow of the Duplicates collection, not its criteria. Community reports say Apple groups exact copies and visually similar versions and keeps the "highest quality" copy, but that is anecdotal.

### Cited Findings
- **Google Photos stacks:**
  - Similar photos are "Nearly identical photos of the same subject that were taken together within a short time frame."
  - "You can choose to automatically organize similar photos into a stack that suggests the top pick of the stack."
  - "For each stack, Photos automatically chooses the 'Top pick'", and the user can change it.
  - "Photo stacks are only available for backed up photos" and only in the Google Photos app.
  - Stacking "doesn't change your available storage".
  — [Google Photos Help 14169846](https://support.google.com/photos/answer/14169846)
- **Google rollout:** photo stacks launched in late 2023. — [Google blog, Nov 2023](https://blog.google/products/photos/google-photos-organization-updates-november-2023/)
- **Apple Photos for Mac:**
  - Duplicates "appear automatically in the Duplicates collection in Utilities".
  - Merging leaves "One original photo or video ... where the selected duplicates were located".
  - "Deleted duplicates appear in Recently Deleted, where you can recover them within 30 days".
  - "duplicates may take some time to appear as Photos analyzes your photos."
  - The page does not define what counts as a duplicate or how the keeper is chosen. Its version selector goes back to macOS Ventura 13.
  — [Apple Photos User Guide (Mac)](https://support.apple.com/guide/photos/pht5a3157c1d/mac)
- **Apple Community reports (anecdotal, not official):** the Duplicates album includes visually similar photos, not only exact copies. Photos is said to keep the version with the best resolution or most metadata, but users report it does not always pick the highest-quality copy. — [Apple Community 256021424](https://discussions.apple.com/thread/256021424), [Apple Community 255987265](https://discussions.apple.com/thread/255987265), [Apple Community 256125398 (removes wrong duplicates)](https://discussions-jp-prz.apple.com/thread/256125398)
- **Lightroom Classic:** Adobe help (as summarised in search results; the page returned 403 on direct fetch) says "Select Auto Stack to organize your images based on time and visual similarity". — [Adobe help: Assisted Culling](https://helpx.adobe.com/au/lightroom-classic/desktop/organize-photos-in-lightroom-classic/assisted-culling.html)

### Inferences
- The products split along the same line as the user's two targets. Apple's Duplicates covers "same image, different copies". Google's stacks and Lightroom's Auto Stack cover "same scene, short time" and use time as an explicit gate. INFERENCE from the documented descriptions.
- Both products auto-pick but let the user override, and neither deletes without confirmation (Apple sends copies to Recently Deleted for 30 days). A "duplicate" label that hides photos without deleting them matches this pattern. INFERENCE.

### Gaps
- I found no official Apple documentation (support page, WWDC talk, or ML research post) that states the Duplicates detection criteria, the use of capture time, or the keeper-selection rule.
- I could not confirm from a primary Apple source in this session that the Duplicates album shipped in iOS 16 and macOS Ventura. The Ventura 13 guide version is consistent with that but is not proof.
- Google does not document the "short time frame" length, the similarity model, or the Top-pick criteria.

## Is capture time used to limit comparisons, and does it improve accuracy?

### Takeaway
Yes. Google stacks and Lightroom Auto Stack both group by time plus visual similarity. The one academic test on personal photos (PhotoCluster on California-ND) found that timestamps alone were the weakest feature, but timestamps combined with colour and local features gave the best result. That paper also flags multi-camera clock skew as a real problem, which matches the Sony + iPhone + friends mix exactly.

### Cited Findings
- **Google:** similar photos are those "taken together within a short time frame". — [Google Photos Help](https://support.google.com/photos/answer/14169846)
- **Lightroom Classic:** Auto Stack organises images "based on time and visual similarity". — [Adobe help (via search result)](https://helpx.adobe.com/au/lightroom-classic/desktop/organize-photos-in-lightroom-classic/assisted-culling.html)
- **PhotoCluster's use of timestamps:**
  - It first partitions the library using colour histograms and timestamps (equal weights), then clusters within those partitions using SIFT matching ratio, colour histograms, and timestamps "in descending order of importance".
  - In the feature ablation (Fig. 9), "Timestamps and SMR are the ones that yield the worst performance", and "the combination of all three results in the best performance".
  — [PhotoCluster, VISAPP 2014](https://www.scitepress.org/Papers/2014/47377/47377.pdf)
- **Clock skew across cameras:** California-ND photos "are captured by two different cameras with non-synchronized timestamps. This has an impact on any method that uses timestamps as a feature." — [PhotoCluster, VISAPP 2014](https://www.scitepress.org/Papers/2014/47377/47377.pdf)
- **Timestamps can inflate benchmark results:** on the INRIA Holidays dataset, timestamps "become unusually discriminative", because images were hand-picked from very different periods. — [PhotoCluster, VISAPP 2014](https://www.scitepress.org/Papers/2014/47377/47377.pdf)
- **Cost:** the "Cascade" method was fastest because it "quickly eliminates cases with significant differences in color or timestamps" before running expensive local-feature comparisons. — [PhotoCluster, VISAPP 2014](https://www.scitepress.org/Papers/2014/47377/47377.pdf)

### Inferences
- **For bursts, gate on capture time within the same device.** Treat two photos as burst candidates only if they share camera Make and Model (and serial, if present) and their DateTimeOriginal plus SubSecTimeOriginal fall within a small window, for example a few seconds. Then apply a visual-similarity check. This removes the cross-event false merges that a loose hash threshold produces. INFERENCE grounded in the Google, Lightroom, and PhotoCluster evidence.
- **Do not use time across devices without care.** The Sony body clock, the iPhone clock, and friends' phones will be skewed. Messaging-app copies probably lack DateTimeOriginal entirely (INFERENCE: not verified for WhatsApp or iMessage in this session). The "same photo twice" tier should therefore not require a time match. It should rely on a tight hash distance plus aspect-ratio agreement.
- A time gate also turns the problem into nearly linear work: each photo is compared only with its temporal neighbours. At n ≤ 1,500 this is not needed for speed, only for accuracy (see the last section). INFERENCE.

### Gaps
- I found no quantitative study that isolates "hash plus time window" against "hash alone" on personal photos.
- PhotoCluster's Fig. 9 bar values other than the 0.7055 best were not legible in the extracted text.

## How do tools pick the "best" photo in a duplicate group?

### Takeaway
Duplicate finders pick by file properties: digiKam chooses older or larger files, folder preference, or newer dates, and Apple reportedly keeps the highest resolution or most metadata. Culling tools pick by content: Lightroom's Assisted Culling uses subject sharpness, eye sharpness, eyes open, and exposure. Google auto-picks a "Top pick" with undocumented criteria. No source uses sharpness alone.

### Cited Findings
- **digiKam:**
  - Find Duplicates returns "Reference images, which should be thought of as originals".
  - The Reference Image Selection Method options: "The reference image is the duplicate that is older or larger than the others", "Prefer selected folder as reference", "Prefer other than selected folder", "Prefer Newer Creation Date", and "Prefer Newer Modification Date".
  — [digiKam docs](https://docs.digikam.org/en/left_sidebar/similarity_view.html)
- **Lightroom Assisted Culling:** flags subject sharpness, eye sharpness, closed eyes, and exposure problems. It checks every face in group photos, and the user "retain[s] the final decision". Adobe help pages were updated in June 2026 (per search-result summary). — [Adobe help: Assisted Culling](https://helpx.adobe.com/au/lightroom-classic/desktop/organize-photos-in-lightroom-classic/assisted-culling.html), [Adobe Learn: AI-assisted culling](https://www.adobe.com/learn/lightroom-cc/web/ai-assisted-culling-lightroom)
- **Google Photos:** "Photos automatically chooses the 'Top pick'", and the user can change it. Criteria are not documented. — [Google Photos Help](https://support.google.com/photos/answer/14169846)
- **Apple (community reports only):** keeps the copy with best resolution or most metadata, and users report it sometimes keeps the wrong one. — [Apple Community 256021424](https://discussions.apple.com/thread/256021424), [Apple Community 256125398](https://discussions-jp-prz.apple.com/thread/256125398)

### Inferences
- **Original-versus-copy groups and burst groups need different keeper rules.**
  - For original versus recompressed copy, prefer the larger pixel count, then the larger file size, then the presence of camera EXIF (Make, Model, DateTimeOriginal). Sharpness should not decide, because a downscaled, re-sharpened, or JPEG-blocked copy can score as sharp as or sharper than the original on Laplacian-variance-type measures. INFERENCE: no source measured this.
  - For bursts, sharpness is a reasonable first criterion, computed at a common resolution and ideally on the subject or face region rather than the whole frame. Eyes-open and exposure are the next criteria commercial culling tools use.
- Mark rather than delete, and allow override. Every product reviewed (Apple, Google, Lightroom) keeps the human in the loop. INFERENCE from the cited behaviour.

### Gaps
- I found no primary documentation of Google's or Apple's keeper-selection model.
- I found no study comparing sharpness-only selection with human choice within burst groups.

## For n up to about 1,500, is all-pairs O(n²) fine, or do tools use BK-trees, multi-index hashing, or LSH?

### Takeaway
All-pairs is fine. I measured 1.12M Hamming comparisons in under 1 ms on this machine. imagededup defaults to brute force on Unix, and czkawka uses a BK-tree. Index structures start to matter at hundreds of thousands to millions of images, not thousands.

### Cited Findings
- **Measured on this machine:** I compiled `pairs.cpp` with `clang++ -std=c++20 -O2` on an Apple M5 Pro. It runs an all-pairs `std::popcount(h[i]^h[j]) <= 10` over random 64-bit hashes:
  - `n=1500 pairs=1124250 time=0.872 ms`
  - `n=10000 pairs=49995000 time=25.610 ms`
  - `n=50000 pairs=1249975000 matches(random)=12 time=232.726 ms`

  Source: [/private/tmp/claude-501/s/599013426217/scratchpad/bench/pairs.cpp](file:///private/tmp/claude-501/s/599013426217/scratchpad/bench/pairs.cpp), command run in this session.
- **imagededup:** the default is `search_method = 'brute_force_cython'` on non-Windows platforms and `'bktree'` on Windows (`hashing.py` line 205). — [imagededup hashing.py](https://raw.githubusercontent.com/idealo/imagededup/master/imagededup/methods/hashing.py)
- **czkawka:** stores hashes in a `BKTree<ImHash, Hamming>`. A source comment says returning None when distance exceeds the threshold "lets BKTree::find skip the entire subtree" (`mod.rs` lines 18, 101-107, 153). — [czkawka mod.rs](https://raw.githubusercontent.com/qarmin/czkawka/master/czkawka_core/src/tools/similar_images/mod.rs)
- **czkawka grouping:** it tracks `hashes_similarity: IndexMap<ImHash, (ImHash, u32)>` with the comment "Hashes used as child, (parent_hash, similarity)" (`core.rs` line 344). This suggests each image is attached to one parent rather than merged transitively. I did not read the full logic, so the grouping semantics are unverified. — [czkawka core.rs](https://raw.githubusercontent.com/qarmin/czkawka/master/czkawka_core/src/tools/similar_images/core.rs)
- **Prior near-duplicate work:** used locality-sensitive hashing for large collections (Foo et al. 2007; Ke et al.), as cited in the PhotoCluster paper. — [PhotoCluster, VISAPP 2014](https://www.scitepress.org/Papers/2014/47377/47377.pdf)
- **Licences:** czkawka core, GTK, and CLI are MIT; the Krokiet GUI is GPL-3.0-only. — [czkawka README](https://github.com/qarmin/czkawka)

### Inferences
- The O(n²) loop is not the bottleneck. Decoding 1,500 full-size JPEG and HEIC files dominates by orders of magnitude. The loop needs no `ponytail:` caveat until n reaches about 10⁵-10⁶, at roughly 25 ms for 10k and 233 ms for 50k on this CPU. INFERENCE from the measurement above. The micro-benchmark used random hashes, so the branch pattern differs from real data, but the cost per pair is a single XOR plus popcount.
- With embeddings (for example 384-d float for DINOv2-small), 1.12M dot products is about 430M multiply-adds, still well under a second. Moreover, a time gate cuts the pair count to near linear. INFERENCE.
- Multi-index hashing (Norouzi et al.) and BK-trees are only worth it for libraries of more than a few hundred thousand images. I did not research multi-index hashing further for that reason.

### Gaps
- I did not fetch the multi-index hashing paper or measure a BK-tree against brute force. Both are moot at this scale.

## Verdict: is "64-bit dHash, Hamming <= 10, union-find, keep sharpest" sound, and what should change?

### Takeaway
The design is partly sound. It is reasonable for "same photo received twice" if EXIF orientation is applied and the threshold is tightened. It is not sound as the only check for bursts and same-scene shots:
- A threshold of 10 is the loose edge of every published scale.
- imagededup's own benchmark shows dHash at 10 has low duplicate precision (0.223 on exact copies, 0.018 on near duplicates) and very low near-duplicate recall (0.046).
- Union-find is single linkage, so false edges chain.
- "Keep sharpest" is the wrong rule for original-versus-copy groups.

### Cited Findings
- **Threshold scales:**
  - Krawetz: d ≤ 10 is "potentially a variation", and >10 is likely different. — [Kind of Like That](https://www.hackerfactor.com/blog/index.php?/archives/529-Kind-of-Like-That.html)
  - czkawka 64-bit presets: Medium = 5, Small = 7, Very Small = 14. — [czkawka mod.rs](https://raw.githubusercontent.com/qarmin/czkawka/master/czkawka_core/src/tools/similar_images/mod.rs)
- **dHash benchmark numbers** (imagededup):

  | Dataset | Threshold | Duplicate precision | Duplicate recall |
  |---|---|---|---|
  | Exact copies | 0 | 1.0 | 1.0 |
  | Exact copies | 10 | 0.223 | 1.0 |
  | UKBench near duplicates | 10 | 0.018 | 0.046 |

  — [imagededup benchmarks](https://idealo.github.io/imagededup/user_guide/benchmarks/)
- **What deployed tools use for same-scene detection:** time plus similarity (Google, Lightroom) or embeddings (imagededup CNN, Immich SigLIP2 at cosine distance ≤ 0.01). — [Google Photos Help](https://support.google.com/photos/answer/14169846), [Immich config docs](https://raw.githubusercontent.com/immich-app/immich/main/docs/docs/install/config-file.md)

### Inferences (recommended changes, cheapest first)
1. **Apply EXIF orientation before hashing.** Use the HEIF `irot`/`imir` transforms for HEIC. Without this, an original and its upright messaging-app copy will not match, because hashes are not rotation-invariant.
2. **Use an antialiased downscale to 9x8.** Area average, or decode with DCT scaling and then box-filter. Do not point-sample.
3. **Split into two tiers instead of one threshold.**
   - **Tier A, the same photo twice:** dHash (or pHash) distance ≤ about 4-5, plus aspect ratio within about 1-2%. No time requirement, because copies lose EXIF and devices skew. Keeper: highest pixel count, then largest file, then has camera EXIF. Do not use sharpness here.
   - **Tier B, burst or same scene:** require the same device (EXIF Make, Model, and serial if present) and |ΔDateTimeOriginal (plus SubSec)| ≤ a small window, a few seconds as a tunable knob. Then require visual similarity. A 64-bit dHash at about 10-14 is acceptable only inside that gate. Better is a 256-bit dHash (16x16), or a small embedding (DINOv2-small or MobileNetV3, Apache-2.0) with a cosine threshold calibrated on 2-3 labelled events. Keeper: sharpness at a common resolution (subject or face region if available), then exposure.
4. **Replace transitive union-find with a linkage that cannot chain.**
   - Option 1: within the time-sorted sequence of one device, start a new group whenever the gap or the distance to the previous frame exceeds the threshold (consecutive segmentation).
   - Option 2: complete linkage, where a photo joins a group only if it is within the threshold of every member, or of the group's keeper.
5. **Mark, don't delete,** and let the user override. This matches Apple (Recently Deleted for 30 days), Google (changeable Top pick), and Lightroom ("final decision" stays with the user).
6. **Keep O(n²).** The measured cost is 0.87 ms for 1,500 photos. Only revisit beyond about 10⁵ images.
7. **Calibrate before trusting.** Hand-label 2-3 real events: bursts, recompressed copies, and same-venue-different-moment pairs. Sweep the Hamming threshold from 2 to 16 per tier, and choose by the precision you can tolerate. Published benchmarks (UKBench, California-ND) are not personal-event data with messaging-app copies.

### Gaps
- No source evaluates dHash, or any hash, on burst sequences from modern cameras or phones. The claim that dHash misses most moving-subject bursts at d ≤ 10 is INFERENCE from UKBench, not measured on burst data.
- Messaging-app behaviour (WhatsApp and iMessage resize limits, EXIF stripping, orientation baking) was not verified from primary sources.
- CPU latency of the suggested embedding models in a C++ runtime was not measured.
