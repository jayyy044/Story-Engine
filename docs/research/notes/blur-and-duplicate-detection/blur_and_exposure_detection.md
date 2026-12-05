# Automatic blur and exposure detection for personal photo folders

Scope: no-reference blur/focus measures, how well they hold up on real personal photos, and simple exposure checks. The design being checked: decode at 1/2, 1/4 or 1/8 scale with JPEG DCT-domain downscaling (about 400-800 px long side), convert to grey, take the variance of a 3x3 Laplacian, and flag a photo as blurry if that variance is below 0.3 x the folder median. Exposure is the fraction of pixels at 0-2 or 253-255. Research date: 2026-12-04.

**About the local experiment cited below (marked [EXP]).** This is not a published source. I ran it in this session, and its method is given here so it can be re-run. The input is digiKam's own test photo `core/tests/imgqsort/data/test.jpg` ([GitHub](https://github.com/KDE/digikam/blob/master/core/tests/imgqsort/data/test.jpg)), a 4000x3000 JPEG from a KODAK Z1275 compact. Each run converts it to grey, applies a synthetic blur at full resolution with Pillow's `GaussianBlur(sigma)` or a horizontal box of N px for motion, and adds optional Gaussian noise. It then re-encodes at JPEG quality 92 and decodes with Pillow `draft()`, which is libjpeg `scale_denom` (the same DCT-domain downscale the design uses). The score is the variance of the 4-neighbour 3x3 Laplacian `[0 1 0; 1 -4 1; 0 1 0]`, the same kernel as OpenCV `Laplacian` with ksize=1. Each "ratio" is a score divided by the score of the unblurred photo at the same scale, which is directly comparable to the design's 0.3 x median rule. Limits: one image, synthetic blur, and a 12 MP compact camera rather than a Sony or an iPhone.

---

## 1. Standard no-reference blur/focus measures: origins and published comparisons

### Takeaway
There are dozens of focus measures in six families: gradient (Tenengrad, Brenner), Laplacian (variance of Laplacian, modified or sum-modified Laplacian), wavelet, statistics, DCT, and miscellaneous. They were designed to compare *the same scene* at different focus settings (autofocus and shape-from-focus), not to give an absolute "is this blurry" verdict across different scenes. Pertuz et al.'s large comparison concludes that no absolute ranking is possible. Laplacian operators are the most noise-sensitive, statistics operators the most noise-robust, and wavelet operators the most robust to small windows. Among perceptual no-reference sharpness metrics, S3, LPC-SI and CPBD clearly beat JNB on blur databases.

### Cited Findings
- **Pech-Pacheco et al. (ICPR 2000)**, "Diatom autofocusing in brightfield microscopy: a comparative study". The abstract describes autofocus for light microscopy, notes that Tenengrad "has been considered one of the best", and proposes "a modified Tenengrad and a modified Laplacian" that "outperform similar methods". It also studies window-size dependency. The abstract never says "variance of the Laplacian"; the popular attribution of the LAPV operator to this paper comes from secondary sources such as pyimagesearch. — [OpenAlex abstract record](https://api.openalex.org/works/doi:10.1109/ICPR.2000.903548), [DOI](https://doi.org/10.1109/ICPR.2000.903548)
- pyimagesearch credits Pech-Pacheco et al. 2000 with the "variation of the Laplacian" method. It says Pertuz et al. "reviews nearly 36 different methods to estimate the focus measure of an image". — [pyimagesearch, 2015-09-07](https://pyimagesearch.com/2015/09/07/blur-detection-with-opencv/)
- **Pertuz, Puig, García, "Analysis of focus measure operators for shape-from-focus"**, Pattern Recognition 46(5), DOI 10.1016/j.patcog.2012.11.011. It is online since 2012 and in print in 2013, and the authors' page also cites it under a 2011 date. — [OpenAlex](https://api.openalex.org/works/doi:10.1016/j.patcog.2012.11.011), [authors' page](https://sites.google.com/view/cvia/focus-measure)
- The authors' summary of their results:
  - The six families are gradient, Laplacian, wavelet, statistics, DCT and miscellaneous.
  - Relative performance depends on device, imaging conditions and scene, so an absolute ranking is "rather unfeasible".
  - Gradient and Laplacian operators are the most sensitive to a smaller evaluation window, and wavelet operators the most robust.
  - **Laplacian operators are the most sensitive to noise**, and statistics operators the most robust.
  - Contrast and saturation affect all operators similarly.
  - Test data: synthetic textures plus a Logitech webcam and a Sony RZ50P camera.
  - Code for all operators is on the authors' Downloads page.

  — [Pertuz et al. companion page](https://sites.google.com/view/cvia/focus-measure)
- A secondary summary of Pertuz says the most suitable operators for microscopy were normalized variance, Brenner gradient, sum-modified Laplacian, energy of Laplacian, Vollath F4 and Tenengrad. It notes this is a recommendation list, not an overall ranking. — [search summary pointing to sites.google.com/view/cvia and arXiv 1604.00546; not verified in full text](https://sites.google.com/view/cvia/focus-measure)
- Memon et al. compared 8 operators (CURV, GRAE, HISE, LAPM, LAPV, LAPD, LAP3, WAVS) using full-reference metrics. They found **LAPD (diagonal Laplacian)** best under typical imaging conditions. This is a small study published in Mehran Univ. Res. J. 2015. — [arXiv 1604.00546](https://arxiv.org/abs/1604.00546)
- **CPBD** (Narvekar & Karam, IEEE TIP 2011) estimates the probability of detecting blur at each edge, using a human-perception model with contrast-dependent "just noticeable blur" widths. It pools these as a cumulative probability. — [Semantic Scholar abstract](https://api.semanticscholar.org/graph/v1/paper/DOI:10.1109/TIP.2011.2131660?fields=title,abstract), [DOI](https://doi.org/10.1109/TIP.2011.2131660)
- **Published SRCC (rank correlation with human scores) on blur data sets**, from the LPC-SI authors (Hassen, Wang, Salama, IEEE TIP 2013, Table 1):

  | Metric | LIVE | TID2008 | CSIQ | IVC |
  |---|---|---|---|---|
  | LPC-SI | 0.950 | 0.843 | 0.893 | 0.920 |
  | S3 | 0.952 | 0.842 | 0.906 | 0.869 |
  | CPBD | 0.927 | 0.842 | 0.879 | 0.774 |
  | JNBM | 0.782 | 0.668 | 0.762 | 0.674 |

  LPC-SI MATLAB code is "for research work", with no formal licence. — [LPC-SI project page](https://ece.uwaterloo.ca/~z70wang/research/lpcsi/)
- Timing reported in a 2021 Sensors table (search snippet only, not read in full): S3 is about 7.76 s per image, LPC about 0.92 s, CPBD about 0.09 s, MLV about 0.06 s. — [Sensors 21:3963 table](https://pmc.ncbi.nlm.nih.gov/articles/PMC8229120/table/sensors-21-03963-t006)
- Ponomarenko et al. (2012) caution that LIVE was built for full-reference metrics. Per a search snippet, they cite a study in which no considered no-reference metric exceeded SROCC 0.45 on some data. I did not read the full text. — [Ponomarenko 2012 PDF](https://webpages.tuni.fi/imaging/lists/ponomarenko2012sharpness.pdf)
- **BRISQUE** (Mittal, Moorthy, Bovik, IEEE TIP 2012) "does not compute distortion-specific features, such as ringing, blur, or blocking". It uses natural-scene statistics of locally normalized luminance and is described as having "very low computational complexity". — [OpenAlex abstract](https://api.openalex.org/works/doi:10.1109/TIP.2012.2214050)
- **NIQE** (Mittal, Soundararajan, Bovik, IEEE SPL 2013) is "completely blind": it is trained only on undistorted natural images, and its performance is reported as comparable to trained no-reference models. — [OpenAlex abstract](https://api.openalex.org/works/doi:10.1109/LSP.2012.2227726)

### Inferences
- INFERENCE: Every classic focus measure, including the Laplacian variance (LAPV) used here, was validated on focus stacks: the same scene with only focus changing. Using one across different scenes, as a folder-wide comparison does, goes outside that validation. This is why thresholds do not transfer.
- INFERENCE: The perceptual metrics (CPBD, S3, LPC-SI) were scored on synthetic Gaussian blur of reference images (LIVE, CSIQ, TID). That is closer to "is this photo blurry" than shape-from-focus, but still not real defocus or motion blur in personal photos.
- INFERENCE: Of the cheap measures, Tenengrad (Sobel gradient energy) and Brenner are less noise-sensitive than the Laplacian. By Pertuz's noise finding they are safer for low-light phone shots, at about the same cost.

### Gaps
- I could not read the Pertuz full text (ScienceDirect returned 403) or its per-operator numeric rankings. The family-level conclusions above come from the authors' own summary page.
- Original papers for JNB (Ferzli & Karam), Crete et al. "blur effect" (re-blur metric), S3 (Vu et al.), Marziliano edge width, Brenner, Tenengrad (Krotkov) and the Nayar & Nakagawa modified Laplacian were not fetched, because OpenAlex rate-limited me. These attributions are background knowledge and do not appear above.
- I found no published comparison of these measures on real consumer photo sets with genuine missed focus or shake, as opposed to synthetic blur.

---

## 2. Failure modes of Laplacian variance, and how practitioners handle them

### Takeaway
The whole-frame Laplacian variance mixes "how sharp" with "how much fine texture is in the scene". It is also the measure most sensitive to noise. Intentional shallow depth of field and low-texture scenes push it down, low-light noise pushes it up, and one-directional camera shake only partly lowers it. Tools that work on real photos measure sharpness where the subject is: autofocus points, faces, eyes, or salient or textured regions. They also model motion blur separately.

### Cited Findings
- The 100 threshold comes from one blog dataset: "A value of 100 seemed to work well for my dataset, but this value is quite subjective to the contents of the image(s)". The post adds "you'll likely have to tune this value for your own dataset". There is no resizing, only grey conversion. — [pyimagesearch 2015](https://pyimagesearch.com/2015/09/07/blur-detection-with-opencv/)
- An OpenCV forum reply (2024-01-30) says the 100 cutoff value "is highly dependent on the optics, lighting, and the scene being imaged". The measure is useful for guiding focus to a maximum but "less useful for pass/fail testing". Focus can also vary across the frame. — [OpenCV forum](https://forum.opencv.org/t/scoring-the-clarity-of-an-image/16268)
- Laplacian operators are the most noise-sensitive focus family. — [Pertuz et al. page](https://sites.google.com/view/cvia/focus-measure)
- Vysotska et al. (COLINS-2024, CEUR Vol-3664) tested FFT and variance of Laplacian with OpenCV on portraits shot wide open. They found both "are not reliable for evaluating sharpness for images containing large and unstable quantities of naturally blurred background". If the low-frequency area is bigger than the high-frequency area, the image is labelled "not sharp", wrongly. Their remedy:
  1. Detect faces, from a classifier or from camera face metadata.
  2. Estimate face distance from face size.
  3. Keep the faces in the intended focal plane.
  4. Measure sharpness only in those boxes.

  They also note the FFT value "is relative, conclusions cannot be made without a reference sharpness value". — [CEUR paper](https://ceur-ws.org/Vol-3664/paper18.pdf)
- **digiKam's current blur detector** (master, last change to the file 2025-12-24, commit d6c74331) does not use a single global Laplacian variance:
  - *Defocus map:* per-pixel `log(max(|Laplacian|,1))/log(30)`, smoothed with a 5x5 box and a 5x5 median, then ×255 and thresholded at 115, so low values count as blurred.
  - *Motion-blur map:* 40x40 px blocks. In each, edges above 8 go through HoughLinesP. If there are more than 3 lines and the standard deviation of their angles is below 0.65 rad, the block counts as motion-blurred.
  - *Weight map:* if the file's metadata holds the camera's selected AF points, only the AF-point boxes expanded 2x are scored. Otherwise only 40x40 blocks whose grey standard deviation is at least 10 are scored, so flat "mono-colour" regions such as sky and walls are excluded.
  - *Score:* the fraction of weighted pixels that are blurred.

  — [blur_detector.cpp](https://invent.kde.org/graphics/digikam/-/blob/master/core/libs/imgqsort/detectors/blur_detector.cpp)
- Older digiKam (GitHub mirror, frozen 2019) used Canny edge mean/max plus the maximum of a LoG filter. That was a much cruder design, now replaced. — [old imagequalityparser_blur.cpp](https://github.com/KDE/digikam/blob/master/core/libs/dimg/filters/imgqsort/imagequalityparser_blur.cpp)
- Adobe Lightroom Assisted Culling (beta at MAX 2025, article after June 2026) on how it judges sharpness:
  - Subject Sharpness "looks at the main subject's focus level in context, not just pixel-level blur". It combines blur distribution, whether blur looks intentional, subject position and aesthetics.
  - Its models were updated "to distinguish intentional blur, motion blur, and missed focus".
  - Each eye is scored on its own and then aggregated per face.
  - A face detector discards low-confidence detections.
  - Rejects are conservative: "A frame must clearly fail before it's set aside."

  — [adobe.design](https://adobe.design/ideas/behind-the-design-assisted-culling-in-adobe-lightroom)
- What other culling tools say, from search summaries only (pages not read in full):
  - Narrative says its culling "calculates pixel contrast" to separate tack-sharp from motion blur, and notes that an intentional slow-shutter shot may be flagged "low focus". — [Narrative blog](https://narrative.so/blog/how-ai-photo-culling-software-works)
  - Imagen's sharpness check emphasises eye sharpness in portraits. — [Imagen sharpness check](https://imagen-ai.com/ai-photo-editing-tools/sharpness-check.md)
  - Aftershoot was described only by a competitor, and I found nothing on FilterPixel.
- SnapGrade (practitioner write-up, 2026-05-21) on combining measures:
  - It uses Laplacian variance, Tenengrad and FFT directional energy, noting that "Laplacian variance fires on noise as well as edges".
  - "FFT directional energy distinguishes camera shake (directional blur) from defocus (isotropic blur)".
  - Scores are computed inside a MediaPipe face box, or a saliency box if there is no face.
  - Sharpness below 0.30 on a 0-1 combined scale is an automatic reject.
  - It reports no accuracy figures.

  — [SnapGrade technical write-up](https://bibyutatsu.github.io/Blogs/2026/05/SnapGradeTechnical/)
- [EXP] Simulated **bokeh**: an 18% central subject kept sharp, background Gaussian σ=12. Decoded at 1/8 (500 px), the whole-frame Laplacian variance ratio is **0.33**, just above the 0.3 cutoff. The 90th percentile of a 6x6 grid of tile variances gives 0.67, and the max tile 0.58. At 1/4 (1000 px) the figures are 0.35 global, 0.83 P90 tile and 0.68 max tile.
- [EXP] **Missed focus** (whole frame σ=4 at full resolution, decoded at 1/8) is lowered equally by every aggregation: global 0.24, P90 tile 0.25, max tile 0.26. So switching to a tile percentile fixes bokeh without losing sensitivity to whole-frame defocus.
- [EXP] **Horizontal camera shake** of 16 px and 32 px at 4000 px width gives global ratios of only 0.67 and 0.50 at 1/8, and 0.53 and 0.39 at 1/4. A 32 px shake is severe, yet it never reaches 0.3. The isotropic Laplacian still sees the edges running parallel to the motion.
- [EXP] **Noise**: Gaussian noise of sd 4 grey levels added before JPEG. At full resolution, blurred images bottom out at a ratio of about 0.61 however strong the blur, because noise dominates the score. After 1/4 or 1/8 decode the noise largely averages out: ratios at σ=4 are 0.07 and 0.25, against 0.04 and 0.24 without noise.

### Inferences
- INFERENCE: For hikes, failure modes go both ways. Scenes dominated by sky, fog, snow or water score low and can be flagged while sharp. Foliage, gravel and rock texture score high, so they set a high median and make the sky-heavy frames look worse by comparison.
- INFERENCE: For nights out, there are two problems in opposite directions. Phone night mode and high-ISO noise inflate the score and mask real blur (see the noise experiment above). Dark frames with few edges score low even when sharp.
- INFERENCE: One-directional shake is the most common blur in handheld night shots, and the global Laplacian under-detects it (EXP: the ratio stays at or above about 0.4-0.5). A cheap fix is to compute horizontal and vertical second-derivative energies separately, for example `[1 -2 1]` and its transpose, or Sobel-x and Sobel-y energy. Use the **minimum** of the two as the sharpness score, or flag a strong x/y anisotropy as shake. This follows the same logic as digiKam's Hough-line test and SnapGrade's FFT directional energy.
- INFERENCE: The cheapest robust upgrades, in rough order of payoff for the effort:
  1. **Tile and take a high percentile** (for example 6x6 or 8x8 tiles, P90 or max-of-top-3). Skip tiles whose grey standard deviation is under about 10, as digiKam does.
  2. **Directional min** to catch shake.
  3. **Light pre-smoothing or Tenengrad** in place of the Laplacian for noise robustness.
  4. **Face boxes** where faces exist. OpenCV's `FaceDetectorYN` with YuNet runs on CPU, but I did not verify its licence or size here.
  5. **Sony AF-point metadata**, the way digiKam reads it. iPhone HEICs carry no equivalent AF-point maker note that I verified.

### Gaps
- I found no quantitative false-positive rates for Laplacian variance on real bokeh, night or sky photos. The evidence is qualitative (CEUR, Adobe, OpenCV forum) plus my single-image synthetic [EXP].
- I did not verify where digiKam's `FocusPointsExtractor` gets Sony versus Apple AF points.
- The patent family that sets a sharpness threshold from the mean and standard deviation of a set of images was mentioned in a search summary but not located. The Motorola patent I checked, [US9633445B1](https://patents.google.com/patent/US9633445B1/en), sets its threshold *per image*, from the mean of that image's own filtered values.

---

## 3. Does measuring on a downscaled image hide blur?

### Takeaway
Yes, and by a predictable amount. Downscaling by k divides a blur's radius by about k. With the 0.3-ratio rule, blur is caught only once it reaches roughly **σ ≈ 0.5 px at the analysis resolution**, which is σ ≈ 0.5·k px at full resolution. At 1/8 decode, mild-to-moderate softness that is obvious at 100% (σ 1-2 px on a 24 MP frame) is invisible. Downscaling also has a real benefit: it removes most of the noise that otherwise swamps the Laplacian. I found no published study that quantifies this. The figures below come from my experiment plus tool defaults.

### Cited Findings
- [EXP] Ratio of blurred to sharp Laplacian variance, by decode scale. The input is 4000x3000 and blur is applied at full resolution.

  | blur σ (full-res px) | 1/1 (4000 px) | 1/2 (2000) | 1/4 (1000) | 1/8 (500) |
  |---|---|---|---|---|
  | 0.5 | 0.57 | 0.74 | 0.89 | 0.97 |
  | 1.0 | 0.12 | 0.32 | 0.65 | 0.88 |
  | 1.5 | 0.04 | 0.12 | 0.42 | 0.76 |
  | 2.0 | 0.02 | 0.05 | **0.25** | 0.63 |
  | 3.0 | 0.01 | 0.02 | 0.09 | 0.40 |
  | 4.0 | 0.01 | 0.01 | 0.04 | **0.24** |

  The ratio first drops below 0.3 at about σ≈1 px for 1/2 decode, σ≈2 for 1/4, and σ≈4 for 1/8.
- [EXP] The raw variance of the *same sharp photo* rises with downscaling: 222.7 at 1/1, 522.5 at 1/2, 682.0 at 1/4 and 731.5 at 1/8. A fixed absolute threshold such as 100 therefore means completely different things at different decode scales.
- digiKam deliberately analyses a reduced image. `PreviewLoadThread::loadFastSynchronously(path, 1024)`, with the comment "1024 pixels size image must be enough to get suitable Quality results". — [imagequalitytask.cpp L105-108](https://invent.kde.org/graphics/digikam/-/blob/master/core/utilities/maintenance/tools/imgqsort/imagequalitytask.cpp)
- SnapGrade uses "A 1200px embedded preview is sufficient for sharpness and exposure metrics" for RAW, and Pillow draft (reduced-resolution) decode for JPEG. — [SnapGrade](https://bibyutatsu.github.io/Blogs/2026/05/SnapGradeTechnical/)
- The MUSIQ authors note that resizing and cropping inputs to a fixed shape degrades image quality and hurts CNN quality models. MUSIQ was built to score native-resolution images for that reason. — [MUSIQ, arXiv 2108.05997 (ICCV 2021)](https://arxiv.org/abs/2108.05997)

### Inferences
- INFERENCE, from the EXP scaling: a Sony 24 MP frame is 6000 px wide. At 1/8 decode (750 px) the rule catches only blur of about σ≥4 px at full resolution. That is roughly a blur disc of 8-10 px diameter, which is badly out of focus. At 1/4 decode (1500 px) it catches σ≈2 px, and at 1/2 decode (3000 px) σ≈1 px, which is "soft at 100%". The cut-off scales with k.
- INFERENCE: The use case decides the right scale. If "blurry" means "unusable even at phone or Instagram size", then 1/8 or about 750 px is arguably fine, because blur that is invisible there is also invisible on a phone screen. If it means "not sharp enough to print or crop", analyse at about 1500-2000 px long side, or on full-resolution crops of the subject or the best tiles.
- INFERENCE: A cheap middle ground is to decode at 1/8 to find the top-N textured tiles or the face box, then decode only those regions at 1/2 or 1/1. libjpeg-turbo supports partial decoding with `jpeg_crop_scanline` and `jpeg_skip_scanlines`. That gives full-resolution sensitivity where the subject is, at a fraction of the cost.
- INFERENCE: iPhone HEICs do not have libjpeg's DCT-domain scaled decode. HEVC-in-HEIF is decoded at full size, or from the embedded thumbnail, then resized. If Sony JPEGs are measured at 1/8 DCT scale and iPhone HEICs at a different size or with a different resampler, their raw scores are not comparable (see the EXP raw variances above). Normalise both to the same long-side pixel count with the same resampler, or keep separate medians per camera model. I have not verified libheif's thumbnail sizes or decode options here.
- INFERENCE: The Kodak test photo is soft at pixel level: its sharp full-resolution variance is low at 222.7. Modern Sony and iPhone images with in-camera sharpening will give different absolute numbers. The ratio thresholds in the EXP table should hold roughly, but should be re-checked on the user's own files.

### Gaps
- I found no paper or practitioner benchmark that measures blur detectability against analysis resolution on real photos. The table above is my own single-image synthetic experiment.
- I did not test real defocus (disc-shaped point-spread function) or real shake trajectories. Gaussian and box blur are stand-ins.

---

## 4. Relative threshold (fraction of folder median) versus absolute threshold

### Takeaway
Every source agrees that absolute Laplacian thresholds do not transfer across datasets, scenes or optics, so some form of relative calibration is justified. I found **no tool or paper that uses "0.3 x folder median"** specifically. Shipping tools use either absolute scores with user sliders (Lightroom, digiKam, SnapGrade) or ranking within near-duplicate stacks (Lightroom). A folder-median rule breaks when most of the folder is blurry, when the folder is tiny, and when it mixes cameras or scene types.

### Cited Findings
- The pyimagesearch threshold must be tuned "on a per-dataset basis". — [pyimagesearch](https://pyimagesearch.com/2015/09/07/blur-detection-with-opencv/)
- A fixed threshold is "highly dependent on the optics, lighting, and the scene". The poster advises against "a simple threshold value for general pass/fail testing" unless conditions are controlled. — [OpenCV forum](https://forum.opencv.org/t/scoring-the-clarity-of-an-image/16268)
- FFT sharpness "is relative, conclusions cannot be made without a reference sharpness value". — [CEUR Vol-3664](https://ceur-ws.org/Vol-3664/paper18.pdf)
- digiKam uses absolute settings. Each detector returns a 0-1 "damage" score. Weights are multiplied by 20 when a score exceeds 0.9, then normalised. Quality = (1 − Σ weight·score) × 100, compared with user-configurable reject and accept thresholds. — [imagequalitycalculator.cpp](https://invent.kde.org/graphics/digikam/-/blob/master/core/libs/imgqsort/imagequalitycalculator.cpp), [imagequalityparser.cpp](https://invent.kde.org/graphics/digikam/-/blob/master/core/libs/imgqsort/imagequalityparser.cpp)
- Lightroom Assisted Culling is built "around sliders, thresholds, and filters instead of automatic decisions". "Aesthetic Ranking" picks the best image *within a stack of visually similar frames*. — [adobe.design](https://adobe.design/ideas/behind-the-design-assisted-culling-in-adobe-lightroom)
- SnapGrade groups bursts with perceptual-hash Union-Find and ranks frames *within each burst*, with sharpness weighted 45%. It also has an absolute reject at a combined score below 0.30. — [SnapGrade](https://bibyutatsu.github.io/Blogs/2026/05/SnapGradeTechnical/)
- [EXP] Raw Laplacian variance for one sharp photo varies about 3x with decode scale alone (222.7 to 731.5). The absolute scale is not portable even within one pipeline unless the decode size is fixed.

### Inferences
- INFERENCE: **Most of the folder blurry**, as at a dim night out, drags the median down, so 0.3 x median no longer catches the blurry majority. The rule only finds outliers that are blurrier than typical. Mitigation: add an absolute floor calibrated at one fixed analysis size, or take the reference from the top quantile (for example 0.3 x P75 or P90) rather than the median.
- INFERENCE: In a **tiny folder** (n ≲ 5-8) the median is one or two images. With n=2 a sharp/blurry pair gives median = mean, and the blurry one passes unless the sharp one is more than 3.3x higher. Fall back to an absolute threshold below a minimum n.
- INFERENCE: **Mixed content** is a problem. A hike folder mixing wide landscapes (sky-heavy, low score) with close-ups of rocks or plants (high score) has a median that reflects the content mix, not focus. Sky shots get flagged and soft close-ups pass. Tiling with a high percentile (Q2) reduces the content dependence. Comparing within near-duplicate groups removes it, because the scene is held constant, which is exactly the regime where focus measures were validated.
- INFERENCE: **Mixed cameras** are a problem too. Sony JPEG and iPhone HEIC differ in sharpening, noise reduction, resolution and decode path. One camera's frames may sit systematically below the other's, and those would be flagged en masse. Use a per-camera-model median, keyed on EXIF Model.
- INFERENCE: A defensible combined rule: flag if `score < max(absFloor, 0.3 × P75_samecamera)`, OR if the frame is the clear loser in its near-duplicate group, for example below 0.5 x the group max. Apply it only with n ≥ about 8 per camera, otherwise use absFloor alone. All constants here are untested guesses that need calibration on a hand-labelled sample of the user's own photos.

### Gaps
- I found no published evaluation comparing relative and absolute blur thresholds on personal photo collections.
- A search summary mentioned a patent setting the threshold from the mean and standard deviation of a set of images, but I could not locate or verify it.

---

## 5. Learned no-reference quality models: blur performance, size, licences, C++ practicality

### Takeaway
Learned NR-IQA models such as MUSIQ, TOPIQ, CLIP-IQA, Q-Align and MANIQA predict *overall* perceived quality and are not blur-specific. They are tens to hundreds of MB, or billions of parameters for Q-Align and Q-ReAlign. The most convenient collection, pyiqa, is licensed **PolyForm Noncommercial**. The only small, permissively licensed option with a native C++ path is BRISQUE in OpenCV contrib (Apache-2.0). BRISQUE is itself distortion-generic and was trained on LIVE's synthetic distortions. For a solo C++ blur check, the learned models are not clearly worth it. If one is wanted, export a pyiqa model to ONNX and run it with ONNX Runtime on CPU, but only after checking the weight licence.

### Cited Findings
- pyiqa (IQA-PyTorch) offers these no-reference metrics:
  - qalign and qrealign (Mini 0.8B, Lite 4B, Pro 9B parameters)
  - qualiclip, liqe, clipiqa and clipiqa+
  - arniqa, topiq_nr, tres, maniqa, musiq, dbcnn, paq2piq, hyperiqa, nima, wadiqam_nr, cnniqa
  - classical: brisque, niqe, ilniqe, piqe, pi

  Most learned models have variants trained on KonIQ (the default), SPAQ, FLIVE, KADID and others. — [pyiqa ModelCard](https://github.com/chaofengc/IQA-PyTorch/blob/main/docs/ModelCard.md)
- pyiqa licence: "PolyForm Noncommercial License 1.0.0 … and the NTU S-Lab License for applicable components". The repo was last pushed 2026-11-28 and has about 3.4k stars. Datasets are collected "for academic, research, and educational purposes". — [pyiqa README](https://github.com/chaofengc/IQA-PyTorch), checked via `gh api`
- Community ONNX exports from pyiqa v0.1.15, sizes approximate, all at 224x224 input:

  | Model | Size |
  |---|---|
  | DBCNN | ~59 MB |
  | MUSIQ, single-scale | ~104 MB |
  | HyperIQA | ~105 MB |
  | CLIP-IQA | ~146 MB |
  | MANIQA | ~437 MB |
  | TReS | ~575 MB |
  | LIQE, including CLIP | ~675 MB |

  The repo is labelled Apache-2.0, but "Original model weights are subject to their respective licenses". It gives no CPU timings. It is a non-authoritative uploader. — [HF 86Cao/IQA-ONNX-Models](https://huggingface.co/86Cao/IQA-ONNX-Models)
- Fixed 224x224 resizing degrades CNN IQA, which motivated MUSIQ's native-resolution design. The single-scale 224 ONNX export above gives up that advantage. — [MUSIQ arXiv 2108.05997](https://arxiv.org/abs/2108.05997)
- OpenCV contrib `quality` module provides C++ `cv::quality::QualityBRISQUE::compute(img, "brisque_model_live.yml", "brisque_range_live.yml")`. The model and range files ship in the module's samples. The opencv_contrib licence is Apache-2.0. NIQE is not in the module. — [opencv_contrib quality README](https://github.com/opencv/opencv_contrib/tree/4.x/modules/quality), licence via `gh api repos/opencv/opencv_contrib`
- BRISQUE deliberately avoids distortion-specific features such as blur. — [OpenAlex abstract](https://api.openalex.org/works/doi:10.1109/TIP.2012.2214050)
- digiKam's "aesthetic" detector runs an InceptionV3 TensorFlow model (`weights_inceptionv3_299.pb`, 299x299 input) through OpenCV `cv::dnn` on CPU. This shows the cv::dnn route is used in a shipping C++ photo app. — [aesthetic_detector.cpp](https://invent.kde.org/graphics/digikam/-/blob/master/core/libs/imgqsort/detectors/aesthetic_detector.cpp)
- In published blur-database results (Q1), simple hand-crafted perceptual metrics already reach SRCC about 0.93-0.95 on LIVE blur (S3, LPC-SI, CPBD). — [LPC-SI page](https://ece.uwaterloo.ca/~z70wang/research/lpcsi/)

### Inferences
- INFERENCE: Learned NR-IQA's main advantage over Laplacian variance is robustness to content, because it learned that a sky can be sharp. Its main weakness here is that it scores at 224 px, or a few crops, which makes the "downscaling hides blur" problem worse unless multi-crop inference is used.
- INFERENCE: For "is this personal photo blurry", the content-dependence and bokeh problems are better solved by measuring in the right place (tiles, faces, AF point) than by a 100 MB generic quality model.
- INFERENCE: If a learned model is used, a ResNet-50-class model such as DBCNN, HyperIQA or TOPIQ-NR is the realistic ceiling for CPU batch use from C++ via ONNX Runtime or OpenCV dnn. BRISQUE via OpenCV contrib is the only drop-in C++ option with clear licensing, and it is a general "naturalness" score, not a blur detector.

### Gaps
- I found no source giving blur-subset (KADID-10k Gaussian, lens or motion blur) accuracy for MUSIQ, TOPIQ, CLIP-IQA or Q-Align, so I cannot say how much better they are *at blur specifically*.
- Exact parameter counts for MUSIQ, TOPIQ and CLIP-IQA came from no primary source. Only the ONNX file sizes above are available, and they come from a community upload.
- I could not determine the licences of individual pretrained weights (MUSIQ, TOPIQ, CLIP-IQA and others). The NTU S-Lab licence text was not read.
- I did not research blur-specific CNNs, such as defocus or motion blur segmentation networks, or Apple Vision's on-device APIs (for example aesthetics or face-capture-quality requests on macOS and iOS).
- I have no CPU latency numbers for any learned model.

---

## 6. Exposure and clipping checks

### Takeaway
Simple tools count the fraction of very dark and very bright grey pixels, often with a weighted "near-clipped" band, and compare it with a user-adjustable threshold. digiKam's current detector uses 245/235 (over) and 15/30 (under) bands with heavy weighting. Lightroom exposes an exposure-threshold slider. I found no agreed standard percentage. The design's 0-2 / 253-255 bands are narrower than digiKam's, so they catch only hard clipping.

### Cited Findings
- digiKam master `ExposureDetector` works on the grey image:
  - Over-exposed: values in [245,255) weighted 15, and [235,245) weighted 1.
  - Under-exposed: [0,15) weighted 15, and [15,30) weighted 6.
  - Score = (weighted clipped count) / (normal + weighted clipped count), computed separately for over and under. The detector returns `max(over, under)`.
  - As written, `count_by_condition` tests `min <= pixel < max` and the over-exposed band is called with max=255. **Pixels exactly 255 are not counted as over-exposed**; they fall into "normal". This is my reading of the source, not a reported bug.

  — [exposure_detector.cpp L40-49, L63-104](https://invent.kde.org/graphics/digikam/-/blob/master/core/libs/imgqsort/detectors/exposure_detector.cpp)
- The older digiKam (2019 mirror) built a pure-colour mask with `underExposurePercent = 5.0` and `overExposurePercent = 5.0`, and reported the plain fraction of masked pixels. — [old imagequalityparser_exposure.cpp](https://github.com/KDE/digikam/blob/master/core/libs/dimg/filters/imgqsort/imagequalityparser_exposure.cpp)
- digiKam runs exposure on a grey image from a 1024 px preview. — [imagequalitytask.cpp](https://invent.kde.org/graphics/digikam/-/blob/master/core/utilities/maintenance/tools/imgqsort/imagequalitytask.cpp), [imagequalityparser.cpp](https://invent.kde.org/graphics/digikam/-/blob/master/core/libs/imgqsort/imagequalityparser.cpp)
- Lightroom treats exposure as a separate signal "with its own control … a threshold slider instead of a fixed standard". — [adobe.design](https://adobe.design/ideas/behind-the-design-assisted-culling-in-adobe-lightroom)
- SnapGrade uses "histogram analysis and clipping" with a −10% burst-ranking penalty for highlight clipping. It publishes no numeric cut-offs. — [SnapGrade](https://bibyutatsu.github.io/Blogs/2026/05/SnapGradeTechnical/)
- Patent approaches, from search summaries only:
  - US 7176976 uses a "Bin_95" check: the histogram bin where the cumulative count reaches 95% must sit in a target range, and saturated pixels are counted separately.
  - Another patent classifies by histogram centroid, with an overexposure threshold of 200.
  - Others use per-bin count limits.

  — [US7176976](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/7176976), [US7646931](https://image-ppubs.uspto.gov/dirsearch-public/print/downloadPdf/7646931)

### Inferences
- INFERENCE: Grey-only clipping misses single-channel clipping. A red sunset, stage lights at a night out or a blue sky can blow one RGB channel while luma stays below 253. Count clipping per channel, for example a pixel counts as clipped if any channel is ≥ 253, or use the max of R, G and B.
- INFERENCE: Hard-clip fractions alone flag legitimate scenes. Night shots with black skies or backgrounds look "under-exposed", and snow, white sky or backlit shots look "over-exposed". Combine the clip fraction with a percentile test, for example flag under-exposure only if P99 of luma < ~100 *and* more than X% of pixels are below 3. This needs calibration; no source gives values.
- INFERENCE: Measure the clip fraction on the same downscaled image. DCT-domain downscaling averages pixels, so isolated specular highlights or small clipped regions shrink. That is arguably correct for "is this photo badly exposed".
- INFERENCE: The design's 0-2 / 253-255 bands are a sound definition of *hard* clipping. digiKam's weighted 15/30 and 235/245 bands also capture "crushed" and "nearly blown" tones, which is closer to how a person judges a photo as too dark or too bright.

### Gaps
- I found no published or open-source consensus on what clipped-pixel percentage means "badly exposed". The values above are tool defaults or patent embodiments, not validated thresholds.
- Lightroom's actual default exposure threshold value and its metric were not disclosed.

---

## 7. Is "Laplacian variance on a downscaled image, flagged below 0.3 x folder median" a sound check, and what should change?

### Takeaway
It is a reasonable baseline for catching *grossly* blurry outliers in a homogeneous, mostly sharp folder from one camera. It is not sound as a general check for mixed Sony+iPhone, hike and night folders. Its weak points:
- At 1/8 decode it misses mild and moderate blur.
- Whole-frame scoring flags bokeh and low-texture scenes.
- Isotropic scoring under-detects one-directional shake.
- The folder median fails for mostly-blurry, tiny or mixed-camera folders.

Each fix is cheap and implementable in C++ without a GPU.

### Cited Findings
- Thresholds on Laplacian variance are dataset-, optics- and scene-dependent. — [pyimagesearch](https://pyimagesearch.com/2015/09/07/blur-detection-with-opencv/), [OpenCV forum](https://forum.opencv.org/t/scoring-the-clarity-of-an-image/16268)
- Whole-frame Laplacian and FFT are unreliable with natural background blur; measure on intended-in-focus regions instead. — [CEUR Vol-3664](https://ceur-ws.org/Vol-3664/paper18.pdf)
- A shipping open-source tool excludes flat regions, uses AF-point metadata, and has a separate motion-blur test. — [digiKam blur_detector.cpp](https://invent.kde.org/graphics/digikam/-/blob/master/core/libs/imgqsort/detectors/blur_detector.cpp)
- Commercial culling scores the subject, eyes and faces, and distinguishes intentional blur from motion blur and missed focus. — [adobe.design](https://adobe.design/ideas/behind-the-design-assisted-culling-in-adobe-lightroom)
- Laplacian is the most noise-sensitive focus family. — [Pertuz page](https://sites.google.com/view/cvia/focus-measure)
- [EXP] Detection thresholds by decode scale (σ≈4 px at full resolution needed at 1/8). Bokeh lands at a 0.33 global ratio against 0.67 for tile P90. Shake stays at a ratio of 0.39 or more. See Q2 and Q3 for the tables.

### Inferences
These are concrete changes, in priority order. All are INFERENCE, derived from the findings above, and none has been validated on the user's photos.
1. **Fix the analysis size, not the decode factor.** Pick a target long side and choose the DCT scale that lands closest above it, then resize to exactly that size for both JPEG and HEIC. That makes raw scores comparable across cameras. Use about 1000-1500 px for "visibly soft" detection, or keep about 750 px if the bar is only "unusable on a phone".
2. **Tile and take a high percentile.** Use a 6x6 or 8x8 grid of Laplacian or Tenengrad variance per tile. Skip tiles with grey standard deviation under about 10 (digiKam's mono-colour rule), and score the image by P90 of the remaining tiles. In EXP this fixed bokeh (0.33 → 0.67) without losing missed-focus sensitivity (0.24 → 0.25).
3. **Add a directional check for shake.** Compute x-only and y-only second-derivative or Sobel energy and score by `min(Ex, Ey)` (or by the ratio). The isotropic score keeps shaken frames at 0.4-0.5 or above in EXP.
4. **Noise robustness for night shots.** Use Tenengrad (Sobel energy) or a light 3x3 Gaussian before the Laplacian. Analysing at reduced scale already removes most noise (EXP).
5. **Make the reference robust.**
   - Use per-camera-model groups.
   - Take the reference from P75 or P90 of the group rather than the median.
   - Add an absolute floor calibrated at the fixed analysis size.
   - Require n ≥ about 8, otherwise use the floor only.
   - Better still, compare frames within near-duplicate groups (shared with the duplicate-detection work), where scene content is held constant.
6. **Optional: subject-aware scoring.** Score the face box with OpenCV YuNet if faces are present, or the Sony AF point from maker notes as digiKam does. Optionally escalate to full-resolution crops of the best tiles or the face, using libjpeg-turbo partial decode, before declaring "blurry".
7. **Exposure.** Count per-channel clipping (max of RGB ≥ 253 or ≤ 2), not grey. Add a weighted near-clip band like digiKam's 235-245 / 15-30. Gate "under-exposed" on a low high-percentile (P99) so that sharp night scenes with black skies are not flagged. Avoid digiKam's off-by-one: include 255.
8. **Calibrate on the user's own data.** Hand-label 50-100 photos from one hike and one night out as sharp, soft or blurry, and set the constants from that. Every source agrees that thresholds do not transfer.

### Gaps
- None of the recommended constants (P90, n ≥ 8, the std 10 tile cut-off, absolute floors) has been validated on Sony or iPhone personal photos. Evidence for them is one synthetic experiment and tool defaults.
- I did not test how in-camera sharpening (Sony JPEG engine, iPhone Deep Fusion and Smart HDR) or Apple's HEIC thumbnail sizes affect scores.
