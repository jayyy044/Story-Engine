# How real photo tools structure clean-up pipelines (blur + duplicate detection): memory use and decode strategy

Research date: 2026-12-04. Source code was read from shallow clones at these commits:
- czkawka `9945e35` (2026-11-26), MIT. Source: [czkawka_core/Cargo.toml](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/Cargo.toml#L8)
- imagededup `f0534a6` (2025-08-15, so the latest commit is about 16 months old), Apache-2.0. Source: [LICENSE](https://github.com/idealo/imagededup/blob/f0534a6ec10c02379c627696fbd486841068631c/LICENSE)
- dupeGuru `7466154` (2026-11-11), GPL-3.0. Source: [LICENSE](https://github.com/arsenetar/dupeguru/blob/7466154c23b823e51cd678eae2f94cf87356dc26/LICENSE)
- fastdup `42ed80c` (2026-08-23). The repo is CC BY-NC-ND 4.0 and the C++ engine ships only as a binary. Source: [LICENSE](https://github.com/visual-layer/fastdup/blob/42ed80cda54ceb9039f83ab4127a056dac68dbcb/LICENSE)
- digiKam `9c9a16c` (2026-12-04), GPL-2.0-or-later. Source: [haar.cpp](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/libs/database/haar/haar.cpp#L17)

All line references below point to those commits.

## Q1. How do these tools structure the work? Is "extract compact features per image, then compare features globally" the common pattern?

### Takeaway
Yes. Every open-source tool examined splits the work into two passes: compute a per-image fingerprint and store it, then compare fingerprints only. They differ in four ways:
- They run pass 1 in parallel across cores rather than one photo at a time.
- They keep the fingerprints in a persistent cache.
- Most use a BK-tree or chunked brute force for pass 2.
- The commercial cullers add capture-time grouping and face/eye-level sharpness on top.

No tool found combines blur and duplicate detection in a single numbers-only pass over a folder. digiKam comes closest, but it keeps the two as separate maintenance jobs.

### Cited Findings
**imagededup (Python, Apache-2.0)**
- The public API is literally two-stage. `encode_images()` produces a `{filename: hash}` map, and `find_duplicates()` either encodes first or takes a precomputed `encoding_map` (a warning says `num_enc_workers` has no effect when encodings are supplied). — [hashing.py L134-L161, L247-L330](https://github.com/idealo/imagededup/blob/f0534a6ec10c02379c627696fbd486841068631c/imagededup/methods/hashing.py#L134-L330)
- Encoding is parallelised with `multiprocessing.Pool(...).imap(function, data, 100)`. — [general_utils.py L64-L67](https://github.com/idealo/imagededup/blob/f0534a6ec10c02379c627696fbd486841068631c/imagededup/utils/general_utils.py#L64-L67)
- Search is `brute_force_cython` by default on Unix and `bktree` on Windows. — [hashing.py L205](https://github.com/idealo/imagededup/blob/f0534a6ec10c02379c627696fbd486841068631c/imagededup/methods/hashing.py#L205)

**czkawka "Similar Images" (Rust, MIT)**
- The scan loads a cache and splits files into cached and non-cached sets. Only the non-cached ones are hashed (rayon `into_par_iter`). The cache is saved, then every hash goes into a BK-tree with Hamming distance for the compare stage. — [similar_images/core.rs L126-L178](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/tools/similar_images/core.rs#L126-L178)
- The per-image record holds only path, size, width, height, `modified_date`, `hashes`, and `difference`. — [similar_images/mod.rs L34-L42](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/tools/similar_images/mod.rs#L34-L42)
- Hashing options:
  - Hash algorithm: Mean, Gradient, VertGradient, DoubleGradient, Median, or Blockhash. — [core.rs L824-L831](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/tools/similar_images/core.rs#L824-L831)
  - Hash size: 8, 16, 32, or 64 per side. — [core.rs L764-L771](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/tools/similar_images/core.rs#L764-L771)
  - Resize filter: Lanczos3, Nearest, Triangle, Gaussian, or CatmullRom. — [core.rs L813-L820](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/tools/similar_images/core.rs#L813-L820)
- Similarity presets map named levels to maximum Hamming distances per hash size. For 8×8 the presets are `[1, 2, 5, 7, 14, 40]` (VeryHigh through Minimal). — [mod.rs L26-L31](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/tools/similar_images/mod.rs#L26-L31)
- czkawka discards degenerate hashes (all-zero or all-0xFF bytes). — [core.rs L252-L254](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/tools/similar_images/core.rs#L252-L254)

**dupeGuru Picture mode (Python + C, GPL-3.0)**
- Pass 1 (`prepare_pictures`) computes a 15×15 grid of average colours ("blocks") per picture and writes it to a SQLite cache. — [matchblock.py L37, L57-L101](https://github.com/arsenetar/dupeguru/blob/7466154c23b823e51cd678eae2f94cf87356dc26/core/pe/matchblock.py#L37-L101)
- Pass 2 (`getmatches` / `async_compare`) compares the cached blocks in chunks across processes. The code comment says CPU is the bottleneck and that chunking exists so that not all blocks sit in memory at once. — [matchblock.py L22-L35, L105-L167](https://github.com/arsenetar/dupeguru/blob/7466154c23b823e51cd678eae2f94cf87356dc26/core/pe/matchblock.py#L22-L167)
- A separate "EXIF timestamp" mode matches pictures by `DateTimeOriginal` alone. — [matchexif.py L17-L20](https://github.com/arsenetar/dupeguru/blob/7466154c23b823e51cd678eae2f94cf87356dc26/core/pe/matchexif.py#L17-L20)

**digiKam (C++/Qt, GPL-2.0+)**
- Duplicate detection uses "fingerprints": a Haar-wavelet signature (imgSeek-style) computed on a 128×128 image that keeps 40 coefficients per channel. — [haar.h L77, L87](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/libs/database/haar/haar.h#L77-L87)
- A maintenance task stores the fingerprints in a separate similarity DB. — [fingerprintstask.cpp L104-L121](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/utilities/maintenance/tools/fingerprints/fingerprintstask.cpp#L104-L121)
- The duplicate search then runs against the DB, not the pixels.
- The Image Quality Sorter is a separate per-image task. It scores blur, noise, exposure, and compression (or uses a deep-learning aesthetic model) and writes a Pick Label (Rejected / Pending / Accepted). — [imagequalitytask.cpp L104-L135](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/utilities/maintenance/tools/imgqsort/imagequalitytask.cpp#L104-L135); [digiKam manual 9.3.0, Image Quality Scanner](https://docs.digikam.org/en/maintenance_tools/maintenance_quality.html)

**fastdup (Visual Layer; Python wrapper plus closed C++ engine)**
- The pipeline writes per-image feature vectors to the work dir (`atrain_features.dat` plus a `.csv` filename map) and later produces `connected_components.csv`. — [definitions.py L18, L110-L111](https://github.com/visual-layer/fastdup/blob/42ed80cda54ceb9039f83ab4127a056dac68dbcb/fastdup/definitions.py#L18-L111)
- The default model's feature width is 576 floats. — [definitions.py L49](https://github.com/visual-layer/fastdup/blob/42ed80cda54ceb9039f83ab4127a056dac68dbcb/fastdup/definitions.py#L49)
- It also computes per-image statistics such as blur and brightness (`fd.vis.stats_gallery()`). — [README L112](https://github.com/visual-layer/fastdup/blob/42ed80cda54ceb9039f83ab4127a056dac68dbcb/README.md)

**Commercial culling apps (pipelines not public; marketing and help pages only)**
- **Aftershoot** groups duplicate/similar images and suggests the best per set. It "keeps at least 1 image from every set of duplicates (even if they contain blinks or blur)". — [Aftershoot support (search snippet)](https://support.aftershoot.com/en/articles/5353892-what-if-the-ai-misses-out-on-a-creative-image-that-i-want); [aftershoot.com/culling](https://aftershoot.com/culling/)
- **Narrative (formerly Narrative Select)** groups a shoot into "Scenes", ranks photos within each Scene, and assesses focus and eyes per face. Focus is scored 1-10 per face, and background faces are intentionally skipped. — [Narrative help: Face and focus assessments](https://help.narrative.so/en/articles/7337369-face-and-focus-assessments)
- **FilterPixel** says it runs blink, blur, and duplicate detection "in one pass" and picks the sharpest frame per burst. Its own blog describes cloud processing, while one review page says it processes locally. The sources conflict and are marketing. — [FilterPixel blog](https://filterpixel.com/blog/ai-photo-culling); [FilterPixel event workflow](https://filterpixel.com/event-photography-workflow); [Shotkit review](https://shotkit.com/filterpixel-review/)
- **Excire** distinguishes "exact duplicates" ("identical binary hashes") from near duplicates ("visually similar"). It offers a very-strict to very-loose slider (very strict recommended as default) and saves groups as collections. These details come from a search snippet; the page itself returned HTTP 404 when fetched. — [Excire duplicate finder tutorial](https://excire.com/en/tutorials/excire-search/duplikatefinder/)
- **Lightroom Classic 15.4 (June 2026)** added Duplicate Detection, quoted as: "Auto-detect and find exact duplicate files across different folders in your catalog and group them into stacks". Assisted Culling is a separate background process that checks Subject Sharpness, Eye Sharpness, Eyes Open, exposure, and more. Both quotes come from search snippets because helpx.adobe.com returned 403 to every fetch attempt. — [Lightroom Classic release notes](https://helpx.adobe.com/lightroom-classic/desktop/introduction-to-lightroom-classic/release-notes.html); [Assisted Culling help](https://helpx.adobe.com/au/lightroom-classic/desktop/organize-photos-in-lightroom-classic/assisted-culling.html)
  - A third-party review says the tool also finds "extremely similar" images. This contradicts the official "exact duplicate" wording. — [PhotoshopCafe, June 2026](https://photoshopcafe.com/lightroom-classic-update-deep-dive-whats-new-and-what-actually-matters-june-2026/)
- **Google Photos "Photo stacks"** groups "nearly identical photos of the same subject taken together within a short time frame" and shows a "top pick". — [Google Photos Help](https://support.google.com/photos/answer/14169846?hl=en&co=GENIE.Platform%3DAndroid); [Google blog, Nov 2023](https://blog.google/products-and-platforms/products/photos/google-photos-organization-updates-november-2023/)
- **Apple Photos** (iOS 16+) detects duplicates into a "Duplicates" collection; the algorithm is not documented. — [Apple: Remove duplicates on Mac](https://support.apple.com/guide/photos/remove-duplicates-pht5a3157c1d/mac); [Apple 102260](https://support.apple.com/en-us/102260)

### Inferences
- INFERENCE: The proposed two-pass structure (compact features per photo, then numbers-only comparison) is the standard pattern. imagededup, czkawka, dupeGuru, digiKam, and fastdup all implement it, and none compares pixels across images in pass 2.
- INFERENCE: The one-photo-at-a-time constraint is stricter than what the tools do. They decode N images in parallel (rayon, `multiprocessing.Pool`), so peak memory is roughly N × one decode. Strict serial decode is a valid low-memory choice. Adding a small fixed worker pool (2-4) keeps memory bounded while using more cores.
- INFERENCE: For 50-1500 photos, pass 2 brute force is trivial. 1500² / 2 ≈ 1.1M XOR+popcount operations on 64-bit hashes. The BK-tree and chunking in czkawka and dupeGuru exist for much larger libraries, so they are not needed at this scale.
- INFERENCE: What the commercial cullers add that a plain hash pipeline lacks:
  - capture-time adjacency (Google says "taken together within a short time frame"; Lightroom's burst fix implies capture time is part of its matching, see Q6);
  - per-face or subject sharpness (Narrative, Lightroom Assisted Culling);
  - "best of group" selection.

  The proposed pass 2 should therefore also store the capture timestamp (EXIF `DateTimeOriginal` plus sub-seconds) as a feature.

### Gaps
- The internal pipelines of Aftershoot, Narrative, FilterPixel, Excire, Lightroom, Apple Photos, and Google Photos are not public. Nothing found says whether they decode embedded previews, cache features, or which algorithms they use.
- Adobe help pages returned 403 to both WebFetch and curl. Lightroom facts therefore rely on search-engine snippets of the official pages.
- fastdup's C++ engine is closed. Its decode strategy and exact feature pipeline could not be read.

## Q2. Do they decode the full image or a reduced one? Embedded previews, libjpeg DCT scaling, or OS thumbnail APIs? At what resolution are features computed, and is reduced-size decoding good enough?

### Takeaway
Only digiKam does what the proposed design does. It requests a reduced "fast preview":
- 128 px for fingerprints and 1024 px for quality.
- For JPEG it uses libjpeg DCT scaling to the largest 1/2^k reduction that still meets the requested size.
- It prefers embedded previews for RAW.

czkawka, imagededup, and dupeGuru all decode the full-resolution image and then downscale. That is simpler but uses much more memory. Hashes are computed at tiny sizes: 8×8 for aHash, 9×8 for dHash, 32×32 for pHash, 128×128 for digiKam's Haar signature. Blur is computed at a larger size (digiKam: 1024 px).

### Cited Findings
**digiKam**
- Quality analysis loads `PreviewLoadThread::loadFastSynchronously(path, 1024)`. The in-code comment reads: "No need to load whole image, this will be slower. 1024 pixels size image must be enough to get suitable Quality results." — [imagequalitytask.cpp L104-L108](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/utilities/maintenance/tools/imgqsort/imagequalitytask.cpp#L104-L108)
- Fingerprints load `loadFastSynchronously(filePath, HaarIface::preferredSize())`, and `preferredSize()` returns `Haar::NumberOfPixels` = 128. — [fingerprintstask.cpp L112-L113](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/utilities/maintenance/tools/fingerprints/fingerprintstask.cpp#L112-L113); [haariface.cpp L59-L62](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/libs/database/haar/haariface.cpp#L59-L62)
- The FastPreview path for non-RAW files:
  1. Use an embedded item preview from metadata (`getItemPreview`) if it is larger than the requested size.
  2. Otherwise set a `scaledLoadingSize` hint, described as "load a JPEG or PGF with the fast scale-before-decoding method".

  — [previewtask.cpp L294-L311, L601-L617](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/libs/threadimageio/preview/previewtask.cpp#L294-L617)
- The FastPreview path for RAW extracts the embedded preview via Exiv2 first. The alternative is a half-size RAW decode. — [previewtask.cpp L172-L213](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/libs/threadimageio/preview/previewtask.cpp#L172-L213)
- The JPEG loader computes `scale` as the largest power of 2 with `scaledLoadingSize * scale * 2 <= max(w, h)`, caps it at 8, and sets `cinfo.scale_denom *= scale`. The comment says "libjpeg supports 1/1, 1/2, 1/4, 1/8". — [dimgjpegloader_load.cpp L253-L276](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/dplugins/dimg/jpeg/dimgjpegloader_load.cpp#L253-L276)
- After loading, the preview is EXIF-rotated if the `exifRotate` setting is on. — [previewtask.cpp L337-L339](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/libs/threadimageio/preview/previewtask.cpp#L337-L339)
- digiKam's BlurDetector works as follows. — [blur_detector.cpp L74-L126](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/libs/imgqsort/detectors/blur_detector.cpp#L74-L126)
  - It runs `cv::Laplacian` on grey to build an edge map.
  - From the edge map it builds a defocus map (log |Laplacian|, smoothed, thresholded) and a motion-blur map (per-block Hough lines).
  - It weights both maps by a saliency/weight map and returns the blurred-pixel fraction.
  - This is not plain variance-of-Laplacian.

**czkawka**
- Reads the whole file (`std::fs::read`) and decodes it at full resolution with the `image` crate. `image_hasher` then resizes to the hash size with the chosen filter. There is no scaled decode; the `opts` resize parameter is `None` for hashing. — [common/image.rs L70-L111](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/common/image.rs#L70-L111); [core.rs L182-L198](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/tools/similar_images/core.rs#L182-L198)
- It uses the `image_hasher` 3.1 feature `fast_resize_unstable`. HEIC/AVIF go through `imgalifier-heif`/`imgalifier-avif`, JPEG XL through `jxl-oxide`, and RAW through `rawler`. — [Cargo.toml L24-L88](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/Cargo.toml#L24-L88); [FAQ.md L304](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/instructions/FAQ.md#L304)
- For RAW, czkawka first tries `decoder.full_image(...)`. If that fails it develops the RAW data. INFERENCE: `full_image` is rawler's embedded full-size preview accessor, judging by its name and the develop fallback; this was not verified in rawler's docs. — [common/image.rs L193-L211](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/common/image.rs#L193-L211)
- Hard limits: 500 MB file size and 2,000,000,000 pixels. — [common/image.rs L19-L20](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/common/image.rs#L19-L20)

**imagededup**
- Uses `Image.open()` and then `image_pil.resize(target_size, Image.LANCZOS)`. A grep for `draft`, `exif_transpose`, and `.thumbnail` across the package returned nothing, so Pillow's JPEG `draft()` (DCT-scaled decode) is not used and the full image is decoded. — [image_utils.py L117, L142](https://github.com/idealo/imagededup/blob/f0534a6ec10c02379c627696fbd486841068631c/imagededup/utils/image_utils.py#L117-L142)
- Hash input sizes:
  - aHash: 8×8. — [hashing.py L548](https://github.com/idealo/imagededup/blob/f0534a6ec10c02379c627696fbd486841068631c/imagededup/methods/hashing.py#L548)
  - dHash: 9×8. — [hashing.py L608](https://github.com/idealo/imagededup/blob/f0534a6ec10c02379c627696fbd486841068631c/imagededup/methods/hashing.py#L608)
  - pHash: 32×32 (64-bit output). — [hashing.py L477](https://github.com/idealo/imagededup/blob/f0534a6ec10c02379c627696fbd486841068631c/imagededup/methods/hashing.py#L477)
  - wHash: 256×256. — [hashing.py L668](https://github.com/idealo/imagededup/blob/f0534a6ec10c02379c627696fbd486841068631c/imagededup/methods/hashing.py#L668)

**dupeGuru**
- The Qt build does `QImage(str(self.path))`, a full decode, then `convertToFormat(RGB888)`. — [qt/pe/photo.py L29-L31](https://github.com/arsenetar/dupeguru/blob/7466154c23b823e51cd678eae2f94cf87356dc26/qt/pe/photo.py#L29-L31)
- The macOS build uses `CGImageSourceCreateImageAtIndex`, a full image, not the thumbnail API. — [block_osx.m L67-L70](https://github.com/arsenetar/dupeguru/blob/7466154c23b823e51cd678eae2f94cf87356dc26/core/pe/modules/block_osx.m#L67-L70)

**libjpeg-turbo**
- `scale_num`/`scale_denom` supports "M/8 with all M from 1 to 16, or any reduced fraction thereof (such as 1/2, 3/4, etc.)". — [libjpeg.txt (libjpeg-turbo main)](https://github.com/libjpeg-turbo/libjpeg-turbo/blob/main/doc/libjpeg.txt)
- The decompression defaults "select the highest-quality (slowest) processing". `JDCT_IFAST` is "generally about 5-15% faster" on some CPUs. — [libjpeg.txt](https://github.com/libjpeg-turbo/libjpeg-turbo/blob/main/doc/libjpeg.txt)

**Apple ImageIO (`CGImageSourceCreateThumbnailAtIndex`)**
- `kCGImageSourceThumbnailMaxPixelSize`: "If this key is not specified, the width and height of a thumbnail is not limited and thumbnails may be as big as the image itself." — [Apple docs](https://developer.apple.com/documentation/imageio/kcgimagesourcethumbnailmaxpixelsize)
- `kCGImageSourceCreateThumbnailFromImageAlways` defaults to `kCFBooleanFalse`. When set to true, the thumbnail is built from the full image, subject to MaxPixelSize. — [Apple docs](https://developer.apple.com/documentation/imageio/kcgimagesourcecreatethumbnailfromimagealways)
- `kCGImageSourceCreateThumbnailFromImageIfAbsent` builds a thumbnail only when the file lacks one. — [Apple docs](https://developer.apple.com/documentation/imageio/kcgimagesourcecreatethumbnailfromimageifabsent)
- `kCGImageSourceCreateThumbnailWithTransform`: "whether to rotate and scale the thumbnail image to match the image's orientation and aspect ratio", default `kCFBooleanFalse`. — [Apple docs](https://developer.apple.com/documentation/imageio/kcgimagesourcecreatethumbnailwithtransform)
- `kCGImageSourceShouldCacheImmediately` defaults to false, so decoding happens lazily at render time. — [Apple docs](https://developer.apple.com/documentation/imageio/kcgimagesourceshouldcacheimmediately)

**Evidence on whether reduced decodes are "good enough"**
- digiKam's developers state that 1024 px "must be enough" for quality results. This is a design assertion, not a measurement. — [imagequalitytask.cpp L105-L106](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/utilities/maintenance/tools/imgqsort/imagequalitytask.cpp#L105-L106)
- For hashes the question is moot. Every hash algorithm examined downsamples to between 8×8 and 256×256 before hashing (see sizes above), so any decode of at least about 256 px feeds the same input.

### Inferences
- INFERENCE (arithmetic): A 24 MP JPEG (6000×4000) decoded to RGB8 takes about 72 MB (96 MB as RGBA). At 1/8 DCT scale it is 750×500 ≈ 1.1 MB. At 1/4 it is 1500×1000 ≈ 4.5 MB. The scaled decode also skips most IDCT work. This is the main memory and speed win and none of czkawka, imagededup, or dupeGuru has it.
- INFERENCE: Use a fixed target long edge for sharpness, not a fixed DCT denominator. digiKam's rule (largest 1/2^k that keeps at least N px) gives different output sizes for different camera resolutions: 12 MP gives about 2000 px and 24 MP about 1500 px for N=1024. Variance-of-Laplacian scales with resolution, so after the DCT decode resample to an exact long edge (for example 1024) before computing sharpness. Otherwise "relative to folder median" mixes scales when the folder holds photos from two cameras.
- INFERENCE: Downscaling hides mild blur. A 2 px blur at full res becomes about 0.25 px at 1/8, so very aggressive reduction (around 512 px or smaller) risks rating slightly soft photos as sharp. digiKam's 1024 px choice suggests the 1/4-1/2 range is the practical floor for blur. Hashes and histograms are fine at 1/8.
- INFERENCE: For HEIC on Apple, set:
  - `kCGImageSourceCreateThumbnailFromImageAlways = true`. Otherwise ImageIO may return the small embedded thumbnail; the default is false.
  - `kCGImageSourceCreateThumbnailWithTransform = true`. Otherwise EXIF orientation is not applied; the default is false.
  - `kCGImageSourceThumbnailMaxPixelSize`.

  This is the ImageIO equivalent of digiKam's scaled fast preview.

### Gaps
- No published study was found that quantifies blur-metric accuracy (for example variance-of-Laplacian versus human labels) as a function of decode scale.
- It was not verified whether ImageIO's HEIC thumbnail path decodes only the needed HEVC tiles or the full image internally. Apple does not document this.
- No source says whether the commercial cullers use embedded RAW/JPEG previews, though it is widely assumed.

## Q3. Do they cache features between runs, and keyed by what?

### Takeaway
All the desktop dedup tools with a GUI cache fingerprints. The keys differ:
- **czkawka:** path, validated by file size and mtime. One cache file per hash configuration.
- **dupeGuru:** path plus mtime (seconds) in SQLite.
- **digiKam:** image ID in a separate similarity DB, invalidated when the modification date or the content-derived `uniqueHash` changes.

imagededup has no built-in cache; you persist the encoding dict yourself.

### Cited Findings
- **czkawka**
  - The cache file name encodes `hash_size`, algorithm, resize filter, geometric-invariance mode, and `CACHE_IMAGE_VERSION`, so changing any setting uses a different cache file. — [core.rs L904-L912](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/tools/similar_images/core.rs#L904-L912)
  - `CACHE_IMAGE_VERSION = 120`. — [cache.rs L30](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/common/cache.rs#L30)
  - Entries are keyed by path and rejected if `get_size()` or `get_modified_date()` differs. — [cache.rs L111-L126](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/common/cache.rs#L111-L126)
  - The README advertises: "Cache support - second and further scans should be much faster than the first one". — [README L20](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/README.md)
- **dupeGuru**
  - The SQLite table is `pictures(path TEXT, mtime_ns INTEGER, blocks BLOB, blocks2 … blocks8)`, with one BLOB per EXIF orientation. — [cache_sqlite.py L22-L23](https://github.com/arsenetar/dupeguru/blob/7466154c23b823e51cd678eae2f94cf87356dc26/core/pe/cache_sqlite.py#L22-L23)
  - Despite its name, the `mtime_ns` column stores `int(os.stat().st_mtime)` in seconds. — [cache_sqlite.py L78-L96](https://github.com/arsenetar/dupeguru/blob/7466154c23b823e51cd678eae2f94cf87356dc26/core/pe/cache_sqlite.py#L78-L96)
  - `purge_outdated()` deletes rows whose file is missing or whose mtime is newer. — [cache_sqlite.py L181-L193](https://github.com/arsenetar/dupeguru/blob/7466154c23b823e51cd678eae2f94cf87356dc26/core/pe/cache_sqlite.py#L181-L193)
- **digiKam**
  - `hasDirtyOrMissingFingerprint` reads `modificationDate, uniqueHash FROM ImageHaarMatrix WHERE imageid=?`. It recomputes if either value differs from the core DB's current values. — [similaritydb.cpp L186-L218](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/libs/database/similaritydb/similaritydb.cpp#L186-L218)
  - Quality results are written as Pick Labels into the core DB and file metadata via `MetadataHub::WRITE_PICKLABEL`. They are not cached as raw scores. — [imagequalitytask.cpp L122-L130](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/utilities/maintenance/tools/imgqsort/imagequalitytask.cpp#L122-L130)
- **imagededup:** `find_duplicates` accepts a precomputed `encoding_map`, so caching is left to the caller. — [hashing.py L313-L318](https://github.com/idealo/imagededup/blob/f0534a6ec10c02379c627696fbd486841068631c/imagededup/methods/hashing.py#L313-L318)
- **fastdup:** writes features to `work_dir` files (`atrain_features.dat`, plus the `.csv` map). — [definitions.py L110-L111](https://github.com/visual-layer/fastdup/blob/42ed80cda54ceb9039f83ab4127a056dac68dbcb/fastdup/definitions.py#L110-L111)

### Inferences
- INFERENCE: For a single-event folder app, a cache keyed by (path, size, mtime) plus a feature-algorithm version, as czkawka does, is the established cheap choice.
- INFERENCE: A content hash (digiKam's `uniqueHash`) survives renames and moves but costs file I/O.
- INFERENCE: At 50-1500 photos and a few hundred bytes each, the whole cache is under about 0.5 MB, so a single sidecar file per folder (or one SQLite DB) is enough.
- INFERENCE: Version the cache by every parameter that changes the numbers: decode target size, hash algorithm, histogram bins, sharpness operator. czkawka's filename scheme is a concrete model for this.

### Gaps
- The exact definition of digiKam's `uniqueHash` (which file bytes are hashed) was not verified. The relevant source directory was not checked out.
- No information was found on whether Aftershoot, Narrative, or Excire persist per-image features between sessions.

## Q4. What memory and throughput numbers are published?

### Takeaway
Very few hard numbers exist. imagededup's CPU benchmark is the only reproducible one: about 10k 640×480 JPEGs hashed and searched in 36-52 s on 4 vCPUs. Commercial claims are marketing (FilterPixel claims about 8 min per 1000 images). fastdup's scale claims have no timing. No tool publishes RAM figures.

### Cited Findings
- **imagededup benchmark.** Setup: AWS r5.xlarge (4 vCPU, 32 GB, no GPU), UKBench (10,200 RGB 640×480 JPEGs). Times include encoding plus duplicate search. — [benchmarks.md](https://github.com/idealo/imagededup/blob/f0534a6ec10c02379c627696fbd486841068631c/mkdocs/docs/user_guide/benchmarks.md); [docs site](https://idealo.github.io/imagededup/user_guide/benchmarks/)
  - At threshold 0:

    | Method | Time (s) |
    |---|---|
    | dHash | 35.57 |
    | pHash | 40.07 |
    | aHash | 36.17 |
    | wHash | 51.71 |
    | CNN | about 378-380 |

  - Raising the Hamming threshold to 32 roughly triples time (for example pHash 98.8 s), because the search returns more candidates.
- **FilterPixel** claims about 8 minutes per 1,000 images, and the same site cites about 10 min for Aftershoot on an M3 MacBook Pro. Both are vendor and competitor marketing. — [FilterPixel AI culling software page](https://filterpixel.com/ai-photo-culling-software); [FilterPixel best culling software](https://filterpixel.com/best-photo-culling-software)
- **fastdup.** The older README (tag `v1.36_3.7`) claims: "Handles 400M images on a single CPU machine. Enterprise version scales to billions of images", with no timing or RAM figure. — [README v1.36_3.7 L112-L113](https://github.com/visual-layer/fastdup/blob/v1.36_3.7/README.md)
  - A fork's README (via search snippet only, unverified) claims ImageNet-21K (11.5M images) all-pairs in under 3 hours without a GPU. — [cuulee/fastdup fork](https://github.com/cuulee/fastdup)
  - Neither claim appears in the current README.
- **Apple Photos** duplicate detection needs the iPhone locked and on power, and "could happen quickly or take up to a few days". (Search snippet of the official page.) — [Apple 102260](https://support.apple.com/en-us/102260)
- **czkawka** publishes no throughput numbers.
  - Its FAQ says perceptual hashing and decoding are "heavily CPU-bound … parallelized across all cores". Thread count can be limited with `-T`. — [FAQ.md L537](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/instructions/FAQ.md#L537)
  - Per-image ceilings are 500 MB file size and 2 gigapixels. — [common/image.rs L19-L20](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/common/image.rs#L19-L20)

### Inferences
- INFERENCE (arithmetic from the imagededup table): pHash came to about 255 images/s on 4 vCPUs for 0.3 MP images, including Python overhead. Full-resolution 12-24 MP event photos decode about 40-80× more pixels, so a full-decode pipeline would be far slower. DCT-scaled decode recovers most of that gap.
- INFERENCE: For 1500 photos at about 2-4 ms (1/8 scale) to about 10-20 ms (1/2 scale) per libjpeg-turbo decode on a modern CPU, pass 1 should finish in seconds to tens of seconds. These per-decode times were not measured or sourced; benchmark before relying on them.
- INFERENCE: Peak memory for the proposed serial design is about one scaled decode plus the hashing buffers (a few MB). Memory for the feature store is negligible (1500 × about 300 B ≈ 450 KB).

### Gaps
- No RAM-usage figures were found for any tool.
- No images/second figures were found for czkawka, dupeGuru, digiKam, Aftershoot, Narrative, Excire, or Lightroom.
- No libjpeg-turbo scaled-decode timing table was retrieved.

## Q5. What order do they run things in, and do they show groups to the user rather than delete automatically?

### Takeaway
Culling apps group similar or burst shots first, then rank within each group by quality (sharpness, eyes) and suggest a "best" frame. None of the tools examined deletes automatically. They flag, label, rate, or stack, then require a user action, and deletions go to a recoverable bin. No tool was found that uses a combined blur+duplicate score, and none flags blur relative to a folder median. digiKam uses absolute thresholds and Aftershoot uses a strictness slider.

### Cited Findings
**Group first, then pick best**
- **Aftershoot** groups duplicates or similar images, then provides the best per set. It keeps at least one image per set even if blurred or blinking. — [Aftershoot support (search snippet)](https://support.aftershoot.com/en/articles/5353892-what-if-the-ai-misses-out-on-a-creative-image-that-i-want)
- **Aftershoot** blur strictness is a slider: "Strict" culls anything not pin sharp, while "Moderate" keeps slightly blurred shots. — [Digital Camera World review](https://www.digitalcameraworld.com/reviews/aftershoot-review)
- **FilterPixel:** near-duplicate grouping picks the sharpest frame from each burst (vendor page). — [FilterPixel event workflow](https://filterpixel.com/event-photography-workflow)
- **Narrative** groups into Scenes, then ranks within each Scene. Missing focus scores do not mean the photo is blurred. — [Narrative help](https://help.narrative.so/en/articles/7337369-face-and-focus-assessments)
- **Google Photos** stacks similar photos with a "top pick". The user can "Set as top pick" or "Keep this, delete rest". — [Google Photos Help](https://support.google.com/photos/answer/14169846?hl=en&co=GENIE.Platform%3DAndroid)

**User confirmation before any deletion**
- **Apple Photos (Mac):** the user selects items and clicks "Merge [number] Items" and confirms in a dialog. One item remains and the rest go to Recently Deleted, recoverable for 30 days. — [Apple: Remove duplicates on Mac](https://support.apple.com/guide/photos/remove-duplicates-pht5a3157c1d/mac)
- **Apple Photos (iPhone):** "Tap Merge to combine a set of duplicates, then tap Merge [number] Items." — [Apple iPhone User Guide](https://support.apple.com/guide/iphone/merge-duplicate-photos-and-videos-iph1978d9c23/ios)
- A search snippet also says the merge "combines the highest image quality and relevant data", but that phrase was not found on the fetched current page.
- **Lightroom Classic:** Duplicate Detection groups duplicates "into stacks for review". Assisted Culling flags or filters on Subject Sharpness, Eye Sharpness, and Eyes Open. Both come from search snippets of Adobe pages that returned 403. — [Lightroom Classic release notes](https://helpx.adobe.com/lightroom-classic/desktop/introduction-to-lightroom-classic/release-notes.html)
- **Lightroom user reports** (2025-2026) say Assisted Culling missed closed eyes and rejected shallow depth-of-field shots as out of focus. Per search snippets, Adobe reported improved handling of shallow depth of field in April 2026. — [Adobe Community feedback thread](https://community.adobe.com/questions-675/p-assisted-culling-feedback-thread-lrc-1627467/index2.html); [Adobe Community early access thread](https://community.adobe.com/questions-675/early-access-assisted-culling-lrclassic-983825)

**digiKam quality scoring**
- The quality score is a weighted "damage" sum. Default weights are 100 each for blur, noise, compression, and exposure. Detectors with bad scores get a punishment multiplier of 20. — [imagequalitysettings.h L78-L84](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/libs/imgqsort/imagequalitysettings.h#L78-L84); [imagequalitycalculator.cpp L34, L94-L119](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/libs/imgqsort/imagequalitycalculator.cpp#L34-L119)
- The score maps to Pick Labels with absolute thresholds: rejected 10, pending 40, accepted 60. These are labels, not deletion.

**Dedup tools present groups only**
- dupeGuru and czkawka present groups. czkawka supports "reference folders" whose files are never offered for removal. — [core.rs L642-L646, L759-L761](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/tools/similar_images/core.rs#L642-L761)

### Inferences
- INFERENCE: The order the culling apps converge on suits a single-event folder:
  1. Group near-duplicates and bursts.
  2. Within each group, rank by sharpness and keep at least one.
  3. Flag blur on the remaining singletons.

  Under that order, a sharp-enough duplicate is never "blur-deleted" while a sharper sibling also gets removed.
- INFERENCE: Flagging relative to the folder median is not what the tools examined do, so it is an untested choice. Its risk: in an all-sharp folder, half the photos sit below the median by definition. Combine a relative cut (for example below 0.3-0.5 × median) with an absolute floor, and present the result as a flag or reject label for review, never auto-delete. This matches every tool surveyed.
- INFERENCE: A whole-frame sharpness number penalises intentional shallow depth of field. That is the main complaint about Lightroom Assisted Culling, and it is why Narrative and Lightroom score sharpness per face or subject, and why digiKam weights its blur map by a saliency map.

### Gaps
- No public source says whether Aftershoot, FilterPixel, or Narrative compute blur relative to the shoot (adaptive) or on an absolute scale.
- Lightroom's exact Assisted Culling outputs (flags versus ratings) could not be confirmed from Adobe's own page (403).

## Q6. Pitfalls in the two-pass design: EXIF orientation, colour profiles, HEIC vs JPEG, Live Photos, RAW+JPEG

### Takeaway
The pitfalls are real and visible in the source code:
- imagededup ignores EXIF orientation entirely.
- dupeGuru hashes all 8 orientations and documents a bug with orientations 5 and 7.
- czkawka applies EXIF orientation and optionally hashes flips and rotations.
- Apple's thumbnail API does not apply orientation unless asked.

Luminance-only hashes match greyscale copies. Capture-time bursts cause false duplicate positives; Lightroom shipped a fix keyed on millisecond capture time. HEIC-vs-JPEG copies of the same shot arise from transfer conversion, not from the camera setting. Byte-level "exact duplicate" modes miss them, while perceptual hashes catch them.

### Cited Findings
**EXIF orientation**
- **imagededup:** no `exif_transpose`/orientation handling anywhere in the package (grep found none). Pixels are hashed as stored. — [image_utils.py L125-L160](https://github.com/idealo/imagededup/blob/f0534a6ec10c02379c627696fbd486841068631c/imagededup/utils/image_utils.py#L125-L160)
- **czkawka:**
  - Reads EXIF rotation and applies `apply_exif_orientation` before hashing. For RAW it relies on the orientation from rawler metadata. — [common/image.rs L116-L126, L206-L211](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/common/image.rs#L116-L211)
  - Optional "geometric invariance" adds hashes for flips and 90° rotations. With all variants that is 8 hashes per image. — [core.rs L219-L250](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/tools/similar_images/core.rs#L219-L250)
  - A code comment admits that EXIF reading "doesn't properly read some files". — [common/image.rs L119-L123](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/common/image.rs#L119-L123)
- **dupeGuru:**
  - With `match_rotated` it computes blocks for all 8 orientations. — [matchblock.py L79-L86](https://github.com/arsenetar/dupeguru/blob/7466154c23b823e51cd678eae2f94cf87356dc26/core/pe/matchblock.py#L79-L86)
  - The Qt code says: "MYSTERY TO SOLVE: … orientations 5 and 7 don't work for duplicate scanning … (by the way, orientations 5 and 7 work fine under Cocoa)". — [qt/pe/photo.py L48-L53](https://github.com/arsenetar/dupeguru/blob/7466154c23b823e51cd678eae2f94cf87356dc26/qt/pe/photo.py#L48-L53)
- **Apple ImageIO:** `kCGImageSourceCreateThumbnailWithTransform` defaults to false, so thumbnails are not auto-rotated. — [Apple docs](https://developer.apple.com/documentation/imageio/kcgimagesourcecreatethumbnailwithtransform)
- **digiKam:** EXIF-rotates fast previews only if the `exifRotate` setting is enabled. — [previewtask.cpp L337-L339](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/libs/threadimageio/preview/previewtask.cpp#L337-L339)

**Colour and greyscale**
- czkawka's FAQ: "All perceptual hash algorithms (Mean, Gradient, Double Gradient, Blockhash) ignore color and work on luminance, so a greyscale conversion of an image will appear highly similar to the original". There is no option to exclude this. — [FAQ.md L313](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/instructions/FAQ.md#L313)
- czkawka's FAQ: the default threshold 10 "can match visually distinct images if they share large uniform areas (e.g., black borders, white backgrounds)". It suggests 4-5 or a larger hash size. — [FAQ.md L326](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/instructions/FAQ.md#L326)

**Near-duplicates and bursts**
- imagededup's benchmark: "Hashing methods do not perform well for finding near duplicates". On UKBench (same object, different viewpoints), pHash at threshold 10 had class-1 recall of 0.016. The CNN method is recommended for near duplicates, and dHash at threshold 0 for exact duplicates. — [benchmarks.md](https://github.com/idealo/imagededup/blob/f0534a6ec10c02379c627696fbd486841068631c/mkdocs/docs/user_guide/benchmarks.md)
- Lightroom Classic release notes, per search snippets (page 403 to fetch):
  - an earlier issue where renamed files with identical content were not recognised as duplicates;
  - a "millisecond capture-time change" to stop burst-mode photos being incorrectly detected as duplicates.

  — [Lightroom Classic release notes](https://helpx.adobe.com/lightroom-classic/desktop/introduction-to-lightroom-classic/release-notes.html)

**HEIC vs JPEG**
- On iPhone, Camera > Formats > "Most Compatible" makes "All new photos and videos … use JPEG or H.264", and "High Efficiency" uses HEIF/HEVC. It is one setting for new captures, not both at once. — [Apple 116944](https://support.apple.com/en-us/116944)
- When HEIF media is imported to a Mac or PC it "might be converted to JPEG". "Keep Originals" avoids this. — [Apple 116944](https://support.apple.com/en-us/116944)
- Excire defines exact duplicates as "identical binary hashes" (search snippet). A HEIC original and its converted JPEG would therefore only match in near-duplicate mode. — [Excire tutorial](https://excire.com/en/tutorials/excire-search/duplikatefinder/)

**RAW+JPEG**
- digiKam and czkawka decode RAW via the embedded preview where possible. — [previewtask.cpp L172-L213](https://invent.kde.org/graphics/digikam/-/blob/9c9a16c6e9c8fc59df6d560e004dc8bfe9fc5caa/core/libs/threadimageio/preview/previewtask.cpp#L172-L213); [common/image.rs L193-L211](https://github.com/qarmin/czkawka/blob/9945e3521593e5c17247062942906aa0cc04b60e/czkawka_core/src/common/image.rs#L193-L211)
- That means a RAW and its in-camera JPEG will hash as near-identical. The tools examined have no RAW+JPEG pairing logic in their similar-images paths (no such code found).

### Inferences
- INFERENCE: Apply EXIF orientation before computing the hash and the histogram. Using a fixed orientation for sharpness is fine because Laplacian variance is rotation-invariant for 90° steps. Without this, a camera JPEG (orientation tag 6) and an exported, physically rotated copy will not match. Optionally store a second hash of the 90°-rotated thumbnail if the folder may contain re-rotated exports.
- INFERENCE: Colour profiles (Display P3 iPhone HEIC versus sRGB JPEG export) shift values slightly but leave luminance structure intact. Grey-level hashes should survive; a 24-bin colour histogram is more sensitive. Either convert to sRGB at decode (ImageIO can do this) or compare histograms with a tolerant distance. No tool found does explicit ICC conversion before hashing. digiKam's loader accepts an `IccProfile` parameter, but its role in fingerprinting was not verified.
- INFERENCE: Avoid two kinds of wrong cross-format grouping:
  - **Same-shot pairs.** Group RAW+JPEG and HEIC+JPEG versions of the same shot by basename and capture timestamp before perceptual grouping. Treat them as one "shot" with several files, not as duplicates to cull.
  - **Bursts.** Treat bursts (capture times within roughly a second) as near-duplicate candidates for "pick best". Do not treat them as exact duplicates to delete, which is the false positive Lightroom had to fix.
- INFERENCE: Live Photos are a still (HEIC or JPEG) plus a paired MOV. Process only the still and ignore the MOV. Apple's docs examined say nothing on this.
- INFERENCE: A 64-bit pHash is the right tool for "same photo, re-encoded, resized, or format-converted". It is the wrong tool on its own for "burst of the same scene with slight motion". For those, combine:
  - capture-time adjacency,
  - a looser Hamming threshold,
  - a histogram distance.

  This is a cheap substitute for the CNN embeddings imagededup and fastdup use.

### Gaps
- No primary source was found on how Apple Photos, Google Photos, Lightroom, or the cullers treat Live Photo stills, RAW+JPEG pairs, or HEIC+JPEG pairs in duplicate detection.
- No measurement was found of pHash Hamming distance between an iPhone HEIC and its JPEG conversion, or across Display P3 and sRGB.
- Whether Apple's Duplicates feature matches near-duplicates or only exact copies is undocumented. The iPad UI label "Merge [number] Exact Copies" (search snippet) hints at exact copies.
