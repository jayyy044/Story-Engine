# Photos-in, Instagram-Stories-out: understanding, curation, sequencing, layout, rendering (as of 2026-12-03)

Method note: ~25 tool calls (web search + page fetches). Items that came only from my background knowledge, not a fetched source, are listed under Gaps/Inferences as UNVERIFIED, not in Cited Findings.

## 1. Photo understanding (VLMs, cost per image)

### Takeaway
For a single developer, the cheapest viable path is a small API model (Claude Haiku 5.5 about $0.13 per 1,000 photos at 1 MP input) or a local open model (Florence-2 for captions; Qwen3-VL-8B for richer mood/scene reasoning). SigLIP 2 / CLIP embeddings handle zero-shot vibe tagging and are reused for dedupe and clustering. Claude refuses to name people, so "identify people" has to be done by face clustering plus user labels.

### Cited Findings
- Claude vision token cost = ceil(w/28) x ceil(h/28) per image. Standard tier caps at 1,568 px long edge / 1,568 tokens; Claude 4.7+ models ("high-resolution") cap at 2,576 px / 4,784 tokens. A 1000x1000 image = 1,296 tokens; 1920x1080 = 1,560 (standard) or 2,691 (high-res). Docs' own example: Haiku 4.5 at $1/MTok costs about $1.30 per 1,000 1-MP images. API accepts up to 600 images per request, 128 MB request limit (Files API suggested). — [Claude vision docs](https://platform.claude.com/docs/en/build-with-claude/vision)
- Claude "cannot be used to name people in images and refuses to do so"; may hallucinate on images under 200 px; counting is approximate. — [Claude vision docs](https://platform.claude.com/docs/en/build-with-claude/vision)
- Claude list prices per MTok (input/output), Dec 2026: Haiku 5.5 $0.10/$0.50 (prompts up to 100k tokens; $0.50/$2.50 above); Sonnet 5.5 $2/$10; Opus 5.5 $4/$20; Haiku 4.5 $1/$5. Batch API is 50% off (Haiku 5.5 batch $0.05/$0.25). Prompt cache reads about 0.1x (0.05x on Sonnet/Opus 5.5). No free API tier. — [Claude pricing](https://platform.claude.com/docs/en/about-claude/pricing)
- Computed from the two Claude sources above (my arithmetic): 1,296 tokens x $0.10/MTok = about $0.00013 per 1-MP photo on Haiku 5.5 (about $0.065 per 1,000 via batch); at $2/MTok on Sonnet 5.5 about $0.0026 per photo (1,296 tokens; up to about 2,691 tokens for 1080p on high-res tier gives about $0.005). Output tokens (captions/JSON) are extra.
- Gemini API: Gemini 3.6 Flash listed at $0.75 / $3.75 per 1M input/output tokens (output includes thinking). Vertex pages say introductory $0.75/$3.75 for 3.6/3.7 Flash through 2026-12-31, then $1.5/$7.5 from 2027-01-01 (not confirmed on the Gemini API page). A Vertex page gives 258 tokens per image for Live API input; at $0.75/M that is about $0.0002 per image (search-tool summary arithmetic, unverified for standard Flash). Sources conflict on model names (3.6/3.7/3.8/4), so check live page. — [Gemini API pricing](https://ai.google.dev/gemini-api/docs/pricing); [Vertex pricing](https://cloud.google.com/vertex-ai/generative-ai/pricing)
- OpenAI pricing page (Dec 2026) lists a gpt-6 family from about $0.10/$0.50 per 1M (gpt-6-luna) to $8/$40 (gpt-6.2-astra); Batch about half; fetched summary did not state per-image token rules for GPT vision. — [OpenAI pricing](https://developers.openai.com/api/docs/pricing)
- Florence-2-large: MIT license, about 0.77B params; tasks: caption, detailed caption, more detailed caption, OD, dense region caption, region proposal, phrase grounding, OCR. Small enough for CPU/consumer GPU. — [Florence-2-large card](https://huggingface.co/microsoft/Florence-2-large)
- Qwen3-VL-8B-Instruct: Apache-2.0, card lists about 9B BF16 params; supports spatial grounding, OCR in 32 languages, video with timestamp localization, 256K context; Transformers/vLLM/SGLang, community GGUF/Ollama/LM Studio quants exist; no official VRAM figure. Family also includes 4B and MoE 30B / 235B variants. — [Qwen3-VL-8B card](https://huggingface.co/Qwen/Qwen3-VL-8B-Instruct); [NVIDIA AutoModel docs](https://docs.nvidia.com/nemo/automodel/model-coverage/vision-language-models/qwen/qwen3-vl-qwen3-vl-moe)
- SigLIP 2 (so400m-patch14-384): Apache-2.0, about 1B params, zero-shot classification and image-text retrieval, usable as vision encoder; paper Feb 2025. — [SigLIP2 card](https://huggingface.co/google/siglip2-so400m-patch14-384)
- InsightFace: code MIT, but pretrained models and training data "non-commercial research purposes only"; buffalo_l pack licensing via contact (update 2025-11-24); changelog shows InsightFace 2.1 (PersonAnalysis) on 2026-10-03. — [InsightFace repo](https://github.com/deepinsight/insightface)
- face_recognition (dlib-based): MIT; 99.38% LFW; README warns weaker on children, varies by ethnic group; dlib/CMake install is painful; README still cites Python 3.3+/2.7 (stale docs, 776 open issues). — [face_recognition repo](https://github.com/ageitgey/face_recognition)

### Inferences
- One structured-JSON call per photo (caption, scene, setting, mood tags, people count, "story value" 1-10, text-overlay suggestion) on Haiku 5.5 or Gemini Flash costs well under $0.01 per photo; a 300-photo trip is likely a few cents to low dollars including output. Batch API fits since no latency need.
- Hybrid is cheapest: local SigLIP 2 embeddings for everything (dedupe, clustering, zero-shot mood), VLM call only on the shortlist (top 30-60).
- Because Claude won't name people, "identify people" = InsightFace/face_recognition clustering into anonymous Person A/B/C, then ask the user to label clusters once; pass labels into the LLM prompt.
- InsightFace's non-commercial model terms matter only if the product is commercial; face_recognition (dlib, MIT code) is the more permissive but older option (dlib model license not verified here).

### Gaps
- Per-image token rule for GPT vision and Gemini 3.x not confirmed from primary docs (page fetches returned summaries only).
- Real-world latency per image for each API not found; local Florence-2/Qwen3-VL speeds on Apple Silicon/consumer GPUs not benchmarked in any source I fetched.
- LLaVA family status not checked (likely superseded by Qwen-VL class models; UNVERIFIED).
- dlib model weights license not checked.

## 2. Curation (aesthetics, technical quality, dedupe, faces, EXIF)

### Takeaway
Use pyiqa as the one-stop aesthetic/technical scorer (NIMA, MUSIQ, TOPIQ, Q-Align variants) but check its license; aesthetic-predictor-v2.5 (SigLIP-based) is simple but AGPL-3.0. Blur/exposure are easy classical checks; dedupe via imagehash (BSD-2) plus embedding clustering; EXIF time/GPS gaps drive event segmentation.

### Cited Findings
- pyiqa (IQA-PyTorch): `pip install pyiqa`; supports NIMA (AVA-trained, default inception_resnet_v2), MUSIQ, TOPIQ, plus a Q-Align-derived "qrealign" (0.8B/4B/9B, needs transformers>=5.0); changelog entries Jan 2025 to Nov 2026, 3.5k stars. License text conflicts: README says PolyForm Noncommercial 1.0.0 (plus NTU S-Lab for some parts) while nav shows MIT, so read LICENSE files before commercial use. — [IQA-PyTorch](https://github.com/chaofengc/IQA-PyTorch)
- aesthetic-predictor-v2.5: SigLIP-based, scores 1-10 (5.5+ = strong per the repo), pip-installable, last pushed Dec 2024, license reported as AGPL-3.0 (from search snippet; not verified on the repo page). — [aesthetic-predictor-v2-5](https://github.com/discus0434/aesthetic-predictor-v2-5)
- Q-Align (Q-Future, arXiv 2312.17090): MLLM trained to output text-defined rating levels for aesthetics/quality/video quality; HF model `q-future/q-align-aesthetic`/`one-align`; newest version incompatible with v1.0.x. — [Q-Align repo](https://GitHub.com/Q-Future/Q-Align); [paper](https://arxiv.org/abs/2312.17090)
- imagehash: BSD-2-Clause; aHash, pHash, dHash, wHash, colorhash, crop-resistant hash; changelog to v4.3 with typing. — [imagehash](https://github.com/JohannesBuchner/imagehash)
- Face tools: see section 1 (InsightFace SCRFD detector + ArcFace embeddings, non-commercial models; face_recognition MIT/dlib).

### Inferences
- Pipeline: (1) drop technical failures (Laplacian-variance blur, histogram clipping, closed eyes via face landmarks) (2) cluster near-dupes (pHash Hamming distance for exact bursts, SigLIP cosine for "same scene") and keep best-scoring member (3) rank by aesthetic score + VLM "story value" (4) enforce diversity quota per time/scene cluster and per person.
- EXIF DateTimeOriginal gaps (e.g., >2-3 h) and GPS distance jumps are a cheap, deterministic event/day segmenter before any ML; screenshots/messenger-stripped files lack EXIF so need file mtime/embedding fallback.
- A frontier-VLM pairwise/listwise "pick the best of this cluster" call is a viable replacement for dedicated aesthetic models at small N, and sidesteps the licensing murk above.

### Gaps
- No fetched source for closed-eye detection libraries (MediaPipe/dlib EAR), Laplacian blur method, LAION aesthetic v1 license, or CLIP-IQA; these are standard techniques I know of but did not verify.
- Comparative accuracy of NIMA vs Q-Align vs MUSIQ on personal photos (vs AVA) not found; aesthetic models are trained on AVA-style/stock imagery and may mis-rank candid social photos (INFERENCE, no source).
- Q-Align / aesthetic predictor weights licenses not individually verified.

## 3. Sequencing / storytelling

### Takeaway
Academic work frames this as album summarization + ordering; it is dated (2015-2017). Modern practice: chronological/event clustering for structure, then an LLM storyboard pass over captions+metadata to pick opener, climax, closer.

### Cited Findings
- "Learning to Tell Stories from Unordered Photo Collections" (Sadeghi et al., WACV 2015): selects and orders a subset of photos to form a story via structured SVM; notes photographers often break chronological order. — [PDF](https://www.cs.ubc.ca/~lsigal/Publications/wacv2015sadeghi.pdf)
- Event-script / album segmentation (ACL 2016): ILP jointly segments albums and labels events; learns event knowledge from many albums. — [ACL P16-1167](https://aclanthology.org/P16-1167.pdf)
- Hierarchically-Attentive RNN for album summarization and storytelling (arXiv 1708.02977): three RNNs for encoding, photo selection, story generation. — [arXiv](https://arxiv.org/pdf/1708.02977)
- Storyline-graph album summarization (arXiv 1604.04279, CMU): infers a global storyline from many albums to summarize one as an ordered image set. — [ar5iv](https://ar5iv.arxiv.org/html/1604.04279)
- Epitome (EPFL ICME): segments Facebook albums and picks most important photo per segment. — [PDF](https://infoscience.epfl.ch/record/164781/files/articleICME.pdf)

### Inferences
- Practical recipe: segment by EXIF time/GPS -> choose 1-3 hero photos per segment -> send ordered list of (id, caption, mood, time, place) to an LLM with a "narrative arc" prompt (establishing shot, build, peak, quiet ending) and get back JSON order + per-frame text + duration; keep chronological as default fallback since users expect it.
- No maintained open-source implementation of these papers surfaced; treat them as design guidance, not code to reuse.

### Gaps
- No post-2020 arXiv paper on LLM/VLM-based photo-album story planning was found in my searches (may exist; not located).

## 4. Layout, 9:16 cropping, rendering, Instagram specs

### Takeaway
Instagram Story canvas is 1080x1920 (9:16); keep text out of about the top 14% (250 px) and bottom 20% (340 px) per Meta ad guidance. For rendering, FFmpeg/MoviePy is free and local; Remotion is the best React-based option (free for individuals/teams of 3 or fewer); hosted JSON APIs (Shotstack, Creatomate, JSON2Video) cost roughly $0.13-$1.00 per rendered minute.

### Cited Findings
- Meta Stories ad specs: recommended 1080x1920, minimum 600x1067; keep about 14% (250 px) top and 20% (340 px) bottom free of text/logos. Reels and Facebook Stories placements use 1440x2560 with about 14% top / 35% bottom / 6% sides. Video ads under 35 s play fully; 15 s or longer may be split into separate cards. — [Meta Stories ads design spec](https://www.facebook.com/business/help/2222978001316177); [Meta video ad specs](https://en-gb.facebook.com/business/ads-guide/update/video/instagram-story)
- Organic Stories third-party guides repeat 1080x1920, MP4/MOV, about 4 GB cap, up to 60 s per card (auto-split into 60 s segments), 250 px top/bottom safe zones; a claim that Meta unified Story/Reel safe zones in March 2026 is secondary-source only. Meta's own pages fetched concern ads; the 60 s organic figure was not found on a Meta page. — [Dreamina guide](https://dreamina.capcut.com/resource/instagram-story-size); [Growthscribe](https://growthscribe.com/instagram-story-size/)
- smartcrop.js: MIT, content-aware crop (edges, skin tone, saturation, optional face boost regions); ports smartcrop.py (hhatto), smartcrop.go; v2.0.5, "small personal project", ML version planned. — [smartcrop.js](https://github.com/jwagner/smartcrop.js)
- MoviePy: MIT, v2.0 rewrite, Python 3.9+, four maintainers but "maintainers wanted". — [MoviePy](https://github.com/Zulko/moviepy)
- Remotion: free for individuals and companies up to 3 people; Company License otherwise: Creators $25/seat/month, Automators $0.01/render (min $100/month, in 1,000-render increments), Enterprise from $500/month. Per a search summary, still renders do not count as renders (Nov 2026 FAQ update). Remotion 5.0 will slightly change the license. — [Remotion pricing](https://www.remotion.dev/docs/license/pricing); [license FAQ](https://www.remotion.dev/docs/license/faq)
- Hosted render APIs (third-party comparison blogs, figures inconsistent): Shotstack about $0.13/min (Pro $99/750 min) or $0.20/min per other listing, 1080p cap on standard plans; Creatomate Essential $54 for 54 min at 1080p30 (about $1.01/min) down to $0.25/min at high volume, has visual template editor; JSON2Video $49.95/200 min (about $0.25/min) to $99.95/500 min, includes voiceover/subtitles. — [wireflow comparison](https://www.wireflow.ai/blog/json2video-pricing); [autoae comparison](https://autoae.online/blog/creatomate-vs-shotstack-2026); [motionbox](https://motionbox.io/blog/best-json2video-alternatives-in-2026)

### Inferences
- A 20-30 s story (about 5-10 photos) is 1-3 Story cards; at the above rates a hosted render is about $0.05-$0.50, versus effectively $0 local with FFmpeg.
- Single-dev stack: Pillow/OpenCV for crop+blurred-background fill (for non-9:16 photos), FFmpeg `zoompan` or MoviePy for Ken Burns, Pillow/HTML-to-image or Remotion for text overlays. Subject-aware crop = face/saliency box from InsightFace or Florence-2 `<OD>` / VLM bounding boxes fed to the crop window (INFERENCE).
- Image Stories (still frames, 5 s each default on Instagram — UNVERIFIED) versus video: stills let you skip video encoding entirely; export both.
- Remotion fits "LLM-generated templates" best: the LLM outputs JSON props or React compositions rendered with a free license for solo devs.

### Gaps
- No Meta primary source found for organic Story max length (60 s), file-size cap, or image-Story display duration; only third-party guides.
- FFmpeg zoompan/xfade syntax, font licensing (e.g., Google Fonts OFL), Canva Connect API availability/pricing not researched here.
- Official Shotstack/Creatomate/JSON2Video pricing pages not fetched directly (blog data conflicts).
- Instagram Edits/CapCut template-based auto-edit APIs not covered.

## 5. Beat-synced editing (editing side only)

### Takeaway
librosa (cut points from beat times) is the easy default; madmom is more accurate but its models are non-commercial; essentia is AGPL.

### Cited Findings
- madmom: code BSD, but model and data files are CC BY-NC-SA 4.0 (commercial use requires contacting the author); install page cites Python 2.7/3.5+ (dated), 1.7k stars, 61 open issues; maintenance unclear. — [madmom](https://github.com/CPJKU/madmom)
- Essentia: AGPL-3.0 (separate commercial licensing file exists). — [Essentia](https://github.com/MTG/essentia)
- Existing beat-sync projects found: leocodeio/synctest (librosa + PySceneDetect + OpenCV optical flow, for video footage not photos); mvp-lab/SyncAI HF Space (madmom + FFmpeg stitching with Wan 2.1 generated clips). — [synctest](https://awesome.ecosyste.ms/projects/github.com%2Fleocodeio%2Fsynctest); [SyncAI](https://huggingface.co/spaces/mvp-lab/SyncAI/commit/72f552e36a695bccd124ffac3b09a96a82a86cae)

### Inferences
- Use `librosa.beat.beat_track` (returns tempo + beat frames; `librosa.frames_to_time` converts) and snap each photo's cut to the nearest beat or every 2nd/4th beat; choose a bar-level cut for slower photos. librosa's license (ISC) is from background knowledge; the fetch of its doc page failed, so verify.
- Beat tracking accuracy on the short 15-30 s excerpt chosen for a Story matters less than picking a section with a clear downbeat; edit cuts to beat times, then transcode the audio with FFmpeg.

### Gaps
- librosa docs page fetch failed; version/license not confirmed from a fetched source. Essentia beat-tracker algorithm names not confirmed from a source.
- No accuracy benchmark comparing librosa/madmom/essentia found.

## 6. End-to-end open-source photo-to-video repos with AI curation

### Takeaway
Search found no mature open-source repo that does photo curation + sequencing + beat-synced render; closest pieces are beat-sync video tools and commercial services.

### Cited Findings
- synctest and SyncAI (see section 5) are the only open projects surfaced; both operate on video clips, not photo albums. — links above
- Commercial analogs: Vidio.ai developer API (AI orders photos, prioritizes best images, hosted); Lymo slideshow (AI beat sync). — [Vidio.ai](https://www.vidio.ai/en-AU/developer-api/ai-photo-slideshow-api); [Lymo reviews](https://www.producthunt.com/products/lymo-slideshow/reviews)
- Immich (self-hosted photo library with CLIP search and face clustering) is a possible base for curation features; UNVERIFIED, not researched this round.

### Inferences
- The assembled pipeline is likely a greenfield build: pyiqa/SigLIP + imagehash + EXIF + VLM storyboard + FFmpeg/MoviePy/Remotion + librosa. Each piece is mature enough; glue is the work.

### Gaps
- GitHub search for "photo slideshow" repos was shallow (search engine returned mostly commercial pages); a direct GitHub topic search could surface small hobby repos.
- Google Photos "Memories", Apple Memories, and CapCut auto-templates are closed-source analogs not researched.
