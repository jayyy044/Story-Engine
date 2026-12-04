# story-engine — design

Drafted 2026-12-03, revised 2026-12-04 after the owner's workflow and a catalogue of their past Stories. Working name; rename freely.
Background research: `docs/research/instagram-story-generator-research.md` (source notes in `docs/research/notes/`).
Style catalogue of the owner's 113 past Story slides: `/private/tmp/claude-501/s/599013426217/scratchpad/story_style_catalogue.md` (scratch location — copy into the repo's `docs/` when the repo is created; it describes layout only, no images).

## 1. Intent and the why

Point the tool at a folder of photos (a night out, a hike, a trip). It throws out the junk, keeps the photos that fit the kind of Story you want, lays them out into finished 1080×1920 Story slides in your style, and suggests songs. It gets better from your feedback.

The owner has two reasons, both first-class:

1. **Learning to build memory-optimized systems in C++.** The model is Forma (a Rust headless 3D engine for agents that replaced a ~953 MB Blender path with a ~1–2 MB binary): a small, purpose-built engine for one narrow job, sold by a *measured* before/after number. The owner wants to learn the techniques behind that kind of number, with C++ wherever it reasonably fits, from the first line.
2. **A tool they actually use** for their own Stories. Personal tool first; other users are not a v1 concern.

The owner's priority is the image half (clean-up → filter → layout). Song choice is a thin final step. Audio processing is out.

Success: (a) the owner posts Stories made with it; (b) a measured table — peak RAM, binary size, cold start — for the C++ engine against a conventional Python pipeline doing the same work; (c) the share of generated slides the owner keeps without edits rises over time.

## 2. The workflow (owner's own)

1. **Clean up** — drop near-duplicates and blurry/badly exposed shots. A folder is assumed to be **one event** (owner decision 2026-12-04); no splitting into days or moments in v1.
2. **Filter by Story type** — every photo gets one category: *scenery* (no face big enough to be the subject — includes people seen from behind or far away), *you* (your face is a subject), *friends* (other people are the subject, you may or may not be in it). A Story type is the set of categories allowed: e.g. scenery only; you + scenery; you + friends + scenery. Small background faces (strangers) don't count.
3. **Compose** — lay the kept photos out into slides in the owner's style (§6.4).
4. **Song** — send the finished slides (downscaled) plus an optional one-line description from the owner ("night out in Toronto") to Claude; get 5 songs; verify each exists; the owner adds the chosen one in the Instagram app.
5. **Feedback** — the owner's edits and keeps are logged and used to improve (§7).

## 3. Goals, non-goals, anti-goals

**Goals**
- Any folder of iPhone photos in → finished slides + 5 verified songs out, with no manual conversion step.
- Every pixel-path stage after decoding hand-written in C++ with explicit memory discipline, measured per stage. Neural nets (face detection, face recognition) run on hand-written C++ inference.
- Local everywhere except the song step.
- Every decision logged so the logs become training data.
- An autonomy switch: skip review once measured keep-rates justify it.

**Non-goals (v1)**
- Auto-posting (the official API can publish Stories only from Business/Creator accounts and cannot attach Instagram's music sticker).
- Burned-in text, captions, stickers, location pills, music cards — the owner's 2025–26 trip Stories have none; add later as opt-in.
- Video Stories, audio decoding, beat sync, generated music.
- Floating/rounded, cutout and inset styles (used in the owner's 2023–24 period) — later, opt-in.
- Training large models from scratch; fine-tuning an LLM.

**Anti-goals**
- Unmeasured memory claims, or claims that hide which decoder did the work.
- Big frameworks on the pixel path (OpenCV, PyTorch, ONNX Runtime, FFmpeg).
- Unofficial Instagram APIs.
- Accidental white space: letterboxed photos with bars. The owner moved away from it deliberately.
- Sending raw photos or anyone's name to an API. Only finished, downscaled slides leave the machine.

## 4. Constraints

- Hardware: Apple M5 Pro, arm64, 15 cores, 24 GB RAM, macOS (Darwin 25.6), Apple clang 21. CMake not yet installed (Homebrew).
- C++20 or later; NEON SIMD allowed.
- Repo at `~/Projects/personal/story-engine` (personal GitHub identity is routed by that directory; never set a global git identity).
- Input folders come straight from an iPhone: mostly HEIC, plus JPEG, PNG, screenshots; Live Photo `.MOV` companions and videos must be skipped.
- Instagram canvas 1080×1920.
- Licences (personal use now, keep options open): YuNet face detector — MIT, ~75k parameters ([model card](https://huggingface.co/opencv/face_detection_yunet)). SFace face recognizer (MobileFaceNet architecture) — Apache-2.0, int8 file 9.9 MB, fp32 38.7 MB, 112×112 input ([OpenCV Zoo](https://github.com/opencv/opencv_zoo/blob/main/models/face_recognition_sface/README.md)). Avoid InsightFace weights (non-commercial).
- Song verification: Apple's public iTunes Search API (`https://itunes.apple.com/search?term=…&entity=song`), no key; verified working 2026-12-03. A 2026 forum thread reported a temporary 404, so failure → mark "unverified", never abort.

## 5. Approaches considered

**Architecture** (owner picked 1):
1. **Forma-style: small C++ engine + an LLM only where it earns its place.** Chosen. After the owner's workflow, the LLM's job shrank to song choice.
2. All C++, no LLM — would need a hand-built song catalogue; rejected.
3. Python first, port later — rejected; C++ from day one. A ~100-line Python script exists *only* as the benchmark baseline.

**Song choice** (owner agreed to 1):
1. **Claude names songs from the finished slides + description; verify via Apple search; log what the owner keeps.** Real songs → usable with Instagram's music sticker.
2. Generate music (Lyria 3 takes text + images) — not in Instagram's library; parked with video.
3. Mood-search catalogues (Cyanite) — no image input; rejected.

**HEIC** (my call, owner accepted "the system handles the folder"):
1. **Own JPEG decoder for JPEG; Apple ImageIO (a C API, callable from C++) for HEIC/PNG/other, decoding straight to the needed size.** Chosen. Its memory is measured and reported separately.
2. libheif + libde265 — a big dependency on the pixel path; rejected.
3. Own HEVC decoder — out of proportion; rejected.

## 6. System shape

**Owner decision 2026-12-04 — one command for now:** `story <folder>` runs the whole pipeline (clean-up → layout → render) in one process. No subcommands, no flags, no `--version`. The stages below stay as separate *functions* in the code, each reading and writing the files listed, but they are not separate commands. Cost accepted: `maxrss` is one number for the whole run (the biggest stage), not per stage; per-stage numbers come back only if stages are split out again. The subcommand list below is the longer-term shape, not the current interface.

One binary, `story`, with subcommands; each is its own process so per-stage peak RSS is measurable and the network/TLS stack never inflates pixel-path numbers.

```
story ingest  <folder> [--type scenery,you,friends]   → .story/<run>/photos.jsonl
story enroll  <run>                                    → picks "you" once; stored in ~/.story/me.bin
story layout  <run>                                    → .story/<run>/plan.json
story render  <run>                                    → .story/<run>/out/slide_01.jpg …, contact.jpg
story songs   <run> [--about "night out in Toronto"]   → adds 5 verified songs to plan.json
story review  <run>                                    → edits plan.json, appends feedback.jsonl
story bench   <folder>                                 → memory/time table for every stage
```

`plan.json` is the single contract: slides, each with a template, cell geometry, photo ids and crop rectangles; plus songs. The layout engine writes it, the owner edits it, the renderer reads it — so engine output vs owner edit is a clean diff.

### 6.1 Decode
- **JPEG: hand-written baseline decoder** (Huffman, dequant, IDCT, YCbCr→RGB, 4:2:0/4:2:2/4:4:4), with **DCT-domain downscaling** (1/2, 1/4, 1/8 via reduced IDCT; 1/8 = DC only) and **MCU-row streaming** — a 12 MP photo is never materialized at full size. Progressive JPEG: builder's call (hand-write, or route through ImageIO).
- **HEIC/PNG/other: ImageIO** `CGImageSourceCreateThumbnailAtIndex` with a max pixel size, honouring orientation. Measured and labelled separately in `story bench`.
- **Per-file routing** (owner decision 2026-12-04): detect each file's type and source (format, camera model, whether EXIF exists) and take the matching path: own decoder for JPEG, ImageIO for HEIC/PNG, skip videos. Files from different cameras or shared by friends are normal input.
- EXIF/metadata when present: capture time, orientation, camera model (own APP1 parser for JPEG; ImageIO properties for HEIC). Missing EXIF is normal (shared photos): no time, assume upright.
- The JPEG decoder parses untrusted files: bounds-checked, ASan/UBSan in tests, fuzzed.

### 6.2 Clean-up
- Blur: variance of Laplacian on downscaled luma. Exposure: histogram clipping.
- Near-duplicates: 64-bit difference hash, Hamming threshold; keep the best of each group.
- **One arena per photo**, reset after each; no per-pixel heap allocations; peak RSS flat in folder size.

### 6.3 Faces (hand-written inference)
- **YuNet** face detection first — ~75k parameters, the first neural net to hand-write. Weights converted offline from ONNX to our own flat file, **mmap'd**; **ping-pong activation buffers** sized to the largest layer; NEON. Output: face boxes + landmarks + scores.
- Face boxes drive two things: the *scenery/people* split (face area and position relative to the frame) and **face-safe crops** in layout (§6.4).
- **SFace** recognition second — 112×112 aligned face crop → embedding; int8 per-channel quantization. Faces are clustered per run.
- **Enrollment**: `story enroll` shows a grid of the largest face clusters; the owner picks theirs once; the stored embedding classifies *you* vs *friends* in later runs. No names are stored or sent anywhere.
- Correctness: compare outputs against the reference ONNX models on a few test images (box IoU, embedding cosine). That reference run is offline tooling, not product.

### 6.4 Layout engine (from the owner's catalogue)
Templates for v1 (all 0 gutter, 0 border, every photo cover-cropped to fill its cell, edge to edge):
- **Masonry grid** — 3–10 photos, usually 5–7; uneven row heights; uneven left/right splits (≈35/65 to 40/60); seams staggered row to row.
- **Two-column masonry** — two independent vertical stacks (split ≈45/55), 3 + 4 cells typical, seams staggered between columns. Seen in the Twin Peaks slide (§8).
- **Bands** — 2 photos as ≈50/50 stacked halves, or 3 roughly equal full-width bands. Natural home for wide photos and runs of similar shots (e.g. three sunsets).
- **Solo** — one photo full-bleed, cover-cropped.

Rules (observed in the owner's 2025–26 Stories; tune later from feedback):
- Chronological order across slides; within a slide, chronology is only a scorer feature (the Twin Peaks slide breaks it).
- Solo for a strong, tall photo — especially a scenic "hero" shot or a milestone moment — at most ~1 in 4 slides and never more than 2 solos in a row; solos act as pacing beats between collages.
- Otherwise chunk consecutive photos into grids of 5–7; keep visually similar photos on the same slide (v1 similarity: colour histogram + time adjacency).
- Never letterbox. A photo that can't fill a cell gets paired or placed in a different cell shape.
- Crops never cut through a detected face; for scenery, use a simple saliency map (edge energy).

INFERENCE to confirm from feedback: wide photos → bands, tall → solo (originals' aspect ratios weren't visible in the screenshots).

**How the engine decides: generate many, score, show the best few** (owner agreed 2026-12-04).
- **Generator (deterministic).** Enumerates candidate layouts for a set of photos: grouping into slides, template per slide, masonry partition (e.g. recursive splits with ratio jitter), and photo→cell assignment (≤10 photos per slide, so brute force or Hungarian on a crop-loss cost is fine). A candidate is a small struct of ids and rectangles — no pixels — so thousands are cheap. Only the top few are rendered.
- **Hard limits** the owner states directly ("max 4 photos per collage", "no solos") constrain the generator. They are settings, not learned.
- **Scorer (learned, tiny).** Each candidate → ~15 features: photos per collage, solo count/spacing, within-slide similarity, total crop loss, face-cut penalty, scenery/people mix, seam alignment, chronological violations, etc. Score = weighted sum. Weights start hand-set from the catalogue rules above and are learned from pairwise choices (owner picks variation A over B → logistic regression on the feature difference). Readable: each weight is a statement about the owner's taste.
- **Variations:** `story layout` keeps the top 3 *diverse* candidates (not three near-copies); review shows them side by side.
- No end-to-end generative layout model: ~100 example slides is far too little data, and constraints are awkward to enforce in one.

### 6.5 Render — streaming composition + own JPEG encoder
- **Hand-written baseline JPEG encoder** (4:2:0, standard tables, quality knob).
- **Strip rendering**: the slide is produced one MCU row (16 lines; 1080×16×3 ≈ 52 KB) at a time and fed straight into the encoder; the full 6.2 MB frame never exists. A strip crosses several grid cells, so the compositor pulls rows from one source stream per cell, each decoded at cell size and resampled on the fly. Sideways-stored photos (EXIF orientation) need the decoder to emit rows in display order — builder's call how (e.g. an index into the JPEG data).
- Also produces `contact.jpg` (all slides small, for review) and downscaled slides for the song step.

### 6.6 Songs
- Input to Claude: the finished slides downscaled (≈540×960 each), the optional description, the owner's recently kept songs as taste context.
- Output (structured JSON): a one-paragraph vibe description and 5 songs (title, artist, one-line reason).
- Claude Messages API over raw HTTPS (no official C++ SDK): libcurl (system), model `claude-opus-5-5`, structured outputs via `output_config.format` with a JSON schema (`additionalProperties: false` on every object), explicit `output_config.effort`; check `stop_reason` before reading content. Auth: `ANTHROPIC_API_KEY`, or a short-lived token from `ant auth print-credentials --access-token` as `Authorization: Bearer`.
- Verify each song with one Apple search; keep track id + preview URL.

### 6.7 Review (human in the loop)
- Terminal-driven; `contact.jpg` opened with `open`.
- Commands: swap a photo (offers the nearest alternatives from the folder), move a photo to another slide, make a photo solo / un-solo, change a slide's template, drop a slide, pick song 1–5, reject the run.
- After posting, record which song was actually used.
- `--auto` runs ingest→layout→render→songs without review; may become the default only after the keep-rate gate in §8.

### 6.8 Web UI (owner decision 2026-12-04)

Deliberately minimal for now — the engine is the priority. A local web page where you give a folder, it runs the engine, and it shows the result.
- `ui/server.py`: Python stdlib only, bound to 127.0.0.1, rejects foreign `Host`/`Origin` headers and non-JSON POSTs. Runs `story <folder>` as a subprocess, returns its exit code, output and parsed `STATS` line, and serves only `<folder>/.story/out/*.jpg`.
- `ui/index.html`: one file, vanilla HTML/CSS/JS. Folder path box (plus a macOS folder picker), a "Make stories" button, per-step results, and the rendered slides.
- Later, when review starts (M6): alternatives side by side, Photos view, picking a layout writes `feedback.jsonl`.
- Division of work: the owner builds the C++ engine; Claude builds and maintains the UI against the file contracts above.

## 7. In-house learning

1. **Scorer weights (first).** The layout scorer in §6.4. Training signal, cheapest first: (a) the owner's *posted* Stories — the posted layout beat every other candidate the generator can produce for the same photos; (b) picks among the 3 variations in review; (c) edits (splitting a grid, un-soloing). Trained in C++ (hand-written SGD), milliseconds.
2. **Photo picker.** Logistic regression on cheap features (quality scores, face stats, histogram) — later on richer embeddings — trained with hand-written SGD on keep/drop decisions.
3. **Song re-ranker.** Claude supplies candidates; a small pairwise model trained on (vibe text, offered songs, kept song) re-ranks them. Needs many stories; late.
4. Later options: MobileCLIP-S0 image encoder (11.4M params) with own int8/4-bit inference for better similarity and scene understanding; a local LLM via llama.cpp for songs, adopted only if it matches Claude's keep-rate.

Data note: the owner has the original photos behind their posted highlights (confirmed 2026-12-04), so posted Stories are both the test set and the first training data (§8). Keep some posted Stories held out from training at all times.

## 8. Measurement

- `story bench`: peak RSS per stage (`getrusage` `ru_maxrss`, cross-checked with `/usr/bin/time -l`), wall time, photos/second; stripped binary size; cold start. ImageIO decoding reported as its own line.
- A counting `operator new`/`delete` reports peak heap and allocation count per stage.
- Baseline: a small Python script doing the same clean-up and render with Pillow + imagehash (+ OpenCV's YuNet/SFace once faces exist), measured the same way on the same folder. Results in `BENCHMARKS.md` with date, commit, photo count.
- **Reproduce-a-posted-Story test (the main quality metric).** Input: the original photos behind a posted Story. Target: the posted layout, transcribed by hand into `plan.json` form from the owner's screenshots (geometry is approximate, ±3–5%, because the screenshots are ~303×535 px of story area). Measures: template match per slide; photo→cell agreement; for multi-slide tests, photo-selection precision/recall and pairwise grouping agreement (are two photos together/apart in both); whether the posted layout is in the top 3 and top 10. Stages:
  1. **One slide, exact photos** (selection removed; tests template + partition + assignment + crop). **First target: the Twin Peaks hike slide** (SF, posted ~19 weeks before 2026-12-04, i.e. around late July 2026; screenshot saved at `~/Downloads/story-tests/twin-peaks/posted.png`, 904×1580, outside the repo because it is private). Hand transcription, fractions of the story area, ±3%:
     - Two independent columns, no gutter: left ≈ 0.45 wide, right ≈ 0.55.
     - Left column, 3 cells top→bottom: y 0–0.25 (trail stairs, one small person), 0.25–0.60 (houses + greenery), 0.60–1.0 (road).
     - Right column, 4 cells: y 0–0.25 (rocks), 0.25–0.52 (Sutro Tower, location sticker), 0.52–0.78 (hill + winding path), 0.78–1.0 (group walking away).
     - Seams staggered between columns; all 7 photos are scenery under the §2 rule (people small or seen from behind).
     - Source photos, in `/Users/maanassaxena/Downloads/Twin-Peaks` (53 files from 2026-07-12, matched visually against the screenshot on 2026-12-04): left = `IMG_6979.JPG`, `DSC04040.JPG`, `DSC04047.JPG`; right = `DSC04033.JPG`, `DSC04045.JPG`, `DSC04055.JPG`, `DSC04037.JPG`. `IMG_6979` was matched at thumbnail size only; the rest were matched with confidence.
     - Facts about this folder that the design must handle:
       - **Mixed sources.** 26 Sony DSC-T100 JPEGs (3264×2448), 7 iPhone 15 HEICs, and 20 shared JPEGs (`IMG_69xx`, 2048×1362) with **no EXIF capture time**. All 7 posted photos are JPEG, so the hand-written decoder covers the whole first test.
       - **Orientation.** The Sony shots include photos stored sideways that rely on the EXIF orientation flag. macOS `sips` thumbnails dropped the rotation; Pillow applied it. Our decoder must apply it.
       - **Missing times.** Ordering across slides uses capture time when present, otherwise filename sequence.
       - **Bursts.** `IMG_4401`–`IMG_4407` are 7 near-identical shots, and `IMG_6962`–`IMG_6969` are repeated group photos. Natural dedup tests.
       - **Within-slide order isn't chronological.** The earliest-looking shot (`DSC04037`, group walking) sits bottom-right. Chronology is a scorer feature, not a hard rule, inside a slide.
     - Overlays (out of v1 scope, recorded for later): music "Drake · Tie That Binds" with album art top-right; location sticker "Twin Peaks".
     This adds a template to §6.4: **two-column masonry** — each column an independent vertical stack, column split ≈45/55. Later easy targets: `sf/03` (wide top + 2 below) and `sf/09` (3 bands) if the Jun 7 roll is small. Thailand (~1,500 photos) is too big to start with. The owner exports the whole day unreviewed; the slide's photos are found by comparing contact sheets against the screenshot.
  2. One slide, the posted photos plus the unused photos from the same folder (adds selection).
  3. A whole highlight from the full day's camera roll (adds grouping and solo pacing).
  Transcribing screenshots automatically (matching cells to originals) is a later nice-to-have.
- Product metrics from `feedback.jsonl`: slides kept without edits, edits per run, song-kept rate. `--auto` default gate: a keep-rate threshold the owner sets once there's data.

## 9. Milestones

- **M0** Repo, CMake, ASan/UBSan preset, counting allocator, `story bench` skeleton, Python baseline.
- **M1** Decode (own JPEG with DCT scaling; ImageIO for HEIC), per-file routing, metadata, blur/exposure/dHash → `photos.jsonl`.
- **M2** Layout generator + hand-set scorer (solo, bands, masonry; saliency crop) + own JPEG encoder + strip renderer + the reproduce-a-posted-Story harness (stage 1). Exit: the Twin Peaks slide (and `sf/03`, `sf/09` if available) measured; first slides from a real folder. *First usable output.*
- **M3** YuNet inference → scenery/people split, face-safe crops.
- **M4** SFace inference + enrollment → *you* / *friends* categories and Story-type filter.
- **M5** Song step (Claude + Apple verification).
- **M6** Review loop, feedback log, `--auto`.
- **M7** Learned layout parameters; photo picker.
- Later: int8→4-bit work, MobileCLIP, song re-ranker, local LLM, opt-in styles (floating, cutouts, insets, text), video.

## 10. Decisions made without the owner (check these)

- HEIC via Apple ImageIO, measured separately.
- Categories *scenery / you / friends* and Story types as sets of them; strangers = small faces.
- v1 templates: masonry, bands, solo; no text or stickers; older styles opt-in later.
- Layout before faces in the milestone order, so real slides appear at M2.
- Claude (`claude-opus-5-5`) for songs; local LLM much later.
- Terminal review; one binary with per-stage subcommands; state in `.story/` beside the photos, the enrolled face in `~/.story/`.
- Python only as the benchmark baseline.

## 11. Left to the builder

JSON handling (small hand-written reader/writer preferred, vendored single header acceptable), exact schemas, `.story/` layout, all thresholds, the masonry generation algorithm (e.g. recursive splits with ratio jitter), test images (never the owner's private photos in the repo), fuzzing setup, error-handling style, progressive JPEG route, orientation handling in the streaming decoder.
