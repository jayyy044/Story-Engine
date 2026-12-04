# Music matching for photo "vibe" (Instagram Story) — technical survey (as of Dec 2026)

Note on method: ~16 tool calls; most facts come from search-result summaries, with a few primary pages fetched (Spotify blog, Spotify Feb-2026 migration guide, Instagram Audio API doc). Items I could not source are in Gaps, not Findings.

## 1. Approaches: (a) VLM-to-text-to-catalog, (b) joint embeddings, (c) metadata/feature matching

### Takeaway
Most practical design in 2026 is hybrid. A VLM turns photos into a structured vibe (free-text caption plus mood/energy/genre slots). Candidates are retrieved either by text-to-audio embedding (CLAP-style) or by tag/feature filters over a candidate pool. Dedicated image-to-music models exist but are small-data academic work. Spotify's audio-feature endpoints are closed to new apps, so approach (c) now needs a third-party or self-computed feature source.

### Cited Findings
- LAION-CLAP was trained on LAION-Audio-630K (633,526 audio-text pairs, 4,325 h); a public "Music" checkpoint uses an HTSAT backbone — [SLAP paper](https://arxiv.org/pdf/2506.17815); [text-to-music retrieval paper](https://arxiv.org/pdf/2402.06986)
- Benchmark caveat: on MusicCaps (5.5k pairs, 10 s clips) LAION-CLAP does well partly because MusicCaps audio is in its training data; on Song Describer (1,100 captions / ~700 two-minute excerpts) newer music-specific models (SLAP) significantly outperform it. So MusicCaps numbers are contaminated for CLAP — [SLAP](https://arxiv.org/pdf/2506.17815)
- CoLLAP evaluates long-form text-audio retrieval on SongDescriber, MusicCaps, AudioSet-Eval and HarmonixSet; long-form (full-song) retrieval is an active research gap — [CoLLAP](https://arxiv.org/pdf/2410.02271)
- Emo-CLIM (Stewart et al.): image-to-music and music-to-image retrieval via emotion-aligned supervised contrastive learning; audio branch is the CLAP audio transformer — [arXiv 2308.12610](https://arxiv.org/abs/2308.12610)
- IMEMNet: image-music matching dataset in valence-arousal space (images from IAPS, NAPS, EMOTIC); IMEMNet-C has 24,756 images and 25,944 music clips with musical captions — [IMEMNet](https://arxiv.org/pdf/2009.05103); [IMEMNet-C](https://arxiv.org/pdf/2501.01094v2)
- A 2025 paper fine-tunes a CLIP ViT with an emotion regression head (EMOTIC) to align image and music emotion — [arXiv 2512.23320](https://arxiv.org/pdf/2512.23320v1)
- MVBind uses ImageBind features with contrastive learning for video-to-music retrieval (dataset SVM-10K, ~10k videos) — [arXiv 2405.09286](https://arxiv.org/html/2405.09286v1)
- Cyanite supports Free Text Search (natural-language scene descriptions, e.g. "energetic Latin pop for a dance scene"), similarity search by track/MP3/Spotify/YouTube link, tags per full track and per 15 s segment; no image input found — [Cyanite getting started](https://cyanite.ai/getting-started); [Cyanite API blog](https://cyanite.ai/blog/music-analysis-api/)
- Essentia: Discogs-EffNet embeddings (400 Discogs styles genre model), mood classifiers (happy, sad, relaxed, party, aggressive, acoustic, electronic) on MusiCNN, and an arousal/valence regression model — [Essentia models](https://essentia.upf.edu/models.html); [Essentia Labs](https://mtg.github.io/essentia-labs/news/tensorflow/2020/01/16/tensorflow-models-released)

### Inferences
- (a) VLM-to-text is the most mature and debuggable: frontier VLMs describe mood well, and the text can feed CLAP's text tower, Cyanite Free Text Search, or Last.fm/Apple genre/mood tags. Weakness: lossy, and two vocabularies (VLM words vs catalog tags) must be reconciled; a constrained schema (energy 1-5, valence, setting, genre list) helps.
- (b) Joint embeddings: text-to-audio via CLAP works without image-specific training (VLM caption -> CLAP text embedding -> nearest audio embeddings of a precomputed pool). Direct image-to-music (Emo-CLIM, MVBind/ImageBind) is trained on small, emotion-label or short-video datasets; expect weaker generalization to "night out vs hike" semantics than the caption route. Needs 30 s audio clips to index, which constrains catalog choice (see Q3/Q4).
- (c) Feature matching (tempo/energy/valence) is cheap and explainable but coarse; best as a re-ranker/filter after (a)/(b), mapping VLM energy/valence to ranges.
- Recommended practical stack (INFERENCE, not tested): VLM structured vibe -> candidate pool (user's library) -> CLAP text-audio score + tempo/energy filter -> top-N shown to user.

### Gaps
- No head-to-head numbers comparing caption-then-CLAP versus direct image-music models on a story-style task; none found.
- Exact LAION-CLAP Song Describer retrieval numbers were not retrievable. MusicCLIP, MuLan (not public weights, as far as I know — unverified), Music2Latent, and "MUImage" were not individually researched.

## 2. Research and production practice: image/video-to-music recommendation

### Takeaway
Academic video-background-music (BGM) work is dominated by TikTok-derived or Chinese short-video datasets with a small set of repeated tracks, framed as retrieval over a fixed music set. No published production architecture from TikTok/Kuaishou was found; production systems likely rely on engagement data (what I could not verify).

### Cited Findings
- CMVAE (Yi et al.): cross-modal VAE for micro-video BGM recommendation; releases TT-150k (~3,000 distinct BGM clips for 150,000 TikTok micro-videos) — [arXiv 2107.07268](https://arxiv.org/pdf/2107.07268)
- VMCML (CVPRW 2024): video-music matching via cross-modality lifting; dataset of ~150k videos paired with 390 music tracks (acronym MSV/MSVD differs by source) — [paper](https://openaccess.thecvf.com/content/CVPR2024W/MULA/papers/Lee_VMCML_Video_and_Music_Matching_via_Cross-Modality_Lifting_CVPRW_2024_paper.pdf); [arXiv 2303.12379](https://arxiv.org/abs/2303.12379v1)
- MVBind notes BGM for short video is generally picked by the creator and automatic recommendation methods are lacking — [arXiv 2405.09286](https://arxiv.org/html/2405.09286v1)
- Meta itself exposes a "Music Recommendations for Videos and Reels" guide in its Video API docs (existence found; contents not read) — [Meta docs](https://developers.facebook.com/docs/video-api/guides/music-recommendations)

### Inferences
- Because the datasets contain only hundreds to thousands of tracks, models learn "which popular tracks go with which videos" (popularity-biased), and do not generalize to arbitrary catalogs. A personalized pool of ~100-1000 tracks is closer to that regime than open-catalog retrieval.

### Gaps
- Nothing found on actual TikTok/Kuaishou/ByteDance production systems; did not read the Meta music-recommendations doc; did not search Song Describer/MusicCaps dataset pages directly; no "what works in production" evidence beyond inference.

## 3. Music data APIs (status as of Dec 2026)

### Takeaway
Spotify audio features, audio analysis, recommendations and related artists have been closed to new apps since 27 Nov 2024, and Feb 2026 added Premium/quota restrictions on development mode. Mood/energy now has to come from third parties (Cyanite, Soundcharts, ReccoBeats, Chartmetric), from Apple Music tags, or from self-computed features. Deezer and Apple still return 30 s previews (Deezer verified only via secondary sources).

### Cited Findings
**Spotify**
- 27 Nov 2024: new apps (and existing dev-mode apps without a pending extension request) lost Related Artists, Recommendations, Audio Features, Audio Analysis, Featured Playlists, Category Playlists, 30-second preview URLs in multi-get (SimpleTrack) responses, and algorithmic/Spotify-editorial playlists. Apps already in extended mode were unaffected. — [Spotify blog](https://developer.spotify.com/blog/2024-11-27-changes-to-the-web-api); [TechCrunch](https://techcrunch.com/2024/11/27/spotify-cuts-developer-access-to-several-of-its-recommendation-features); [Digital Music News](https://www.digitalmusicnews.com/2024/12/01/spotify-tightens-api-access-removes-several-data-points/)
- Developers report 403s on /audio-features for non-grandfathered apps — [Spotify community](https://community.spotify.com/t5/Spotify-for-Developers/Web-API-Get-Track-s-Audio-Features-403-error/td-p/6654507)
- 15 May 2025: extended access reserved for established, scalable, impactful use cases — [Spotify blog](https://developer.spotify.com/blog/2025-04-15-updating-the-criteria-for-web-api-extended-access)
- Feb 2026 dev-mode changes: new dev-mode apps from 11 Feb 2026 (existing from 9 Mar 2026; endpoint-side changes for existing apps later postponed per a community reply): owner needs Premium, 1 Client ID (later 25 per developer as of July 2026), 5 users, batch GET /tracks, artist top-tracks, browse endpoints removed, fields `popularity`, `available_markets` etc. removed, search limit max 10 (default 5), playlist contents only for owned/collaborative playlists. Extended-quota apps unaffected. `preview_url` not mentioned in the guide. — [Migration guide](https://developer.spotify.com/documentation/web-api/tutorials/february-2026-migration-guide); [TechCrunch](https://techcrunch.com/2026/02/06/spotify-changes-developer-mode-api-to-require-premium-accounts-limits-test-users/); [July 2026 changelog](https://developer.spotify.com/documentation/web-api/references/changes/july-2026)
- Implication: a consumer app that uses a user's own Spotify data effectively needs extended quota (hard to get) or is capped at 5 users.

**ReccoBeats** — Spotify-style audio-features (acousticness, danceability, energy, instrumentalness, liveness, loudness, speechiness, tempo, valence) at `api.reccobeats.com/v1/track/{id}/audio-features`, accepts Spotify IDs, audio-file upload analysis endpoint; no-key claim and pricing unverified (third-party catalog only) — [apis.io](https://apis.io/apis/reccobeats/reccobeats-audio-features-api/); [taylor R pkg](https://rdrr.io/cran/taylor/man/get_reccobeats_audio_features.html)

**Other feature APIs** — Musicae (Spotify-compatible shim) and FreqBlog (free 1,000 req/month; unanalyzed tracks return 202 and queue; speechiness/instrumentalness/liveness/acousticness are approximations) — [dev.to survey](https://dev.to/birrings/spotifys-audiofeatures-api-died-in-2024-heres-what-i-built-to-replace-it-3dn3) (single blogger source)

**Soundcharts** — song endpoint returns tempo, key, mode, time signature, loudness, energy, valence, danceability, acousticness, instrumentalness, speechiness, liveness; numeric features, not mood tags — [Soundcharts](https://soundcharts.com/audio-features-api); [help](https://help.soundcharts.com/en/articles/13010288-what-are-music-audio-features)

**Chartmetric** — web UI shows mood/activity tags on tracks ("Celebratory", "Nostalgic"); API exposure of those tags not confirmed — [Chartmetric](https://hmc.chartmetric.com/track-moods-activities-chartmetric-music-insights); [API docs](https://apidocs.chartmetric.com/llms-full.txt)

**Cyanite** — mood, genre, energy, instruments, tempo tags (full track and per 15 s), similarity and free-text search via API, 15 min upload cap, Musiio users migrated to Cyanite — [Cyanite](https://cyanite.ai/getting-started); [Musiio migration](https://cyanite.ai/author/jakob/). Pricing not captured.

**AcousticBrainz/MusicBrainz** — AcousticBrainz stopped collecting data in 2022 (low data quality); CC0 dumps of 29.5M submissions dated 2022-07-06 remain; frozen, no new releases — [MetaBrainz](https://community.metabrainz.org/t/acousticbrainz-making-a-hard-decision-to-end-the-project/572828); [download](https://acousticbrainz.org/download); a blogger puts coverage of recent releases with MBIDs at ~60% — [dev.to](https://dev.to/birrings/spotifys-audiofeatures-api-died-in-2024-heres-what-i-built-to-replace-it-3dn3)

**Apple Music API** — catalog song attributes include `previews` array and `genreNames` (includes generic "Music"); catalog search via MusicCatalogSearchRequest / REST search — [Apple: get a catalog song](https://developer.apple.com/documentation/applemusicapi/get-a-catalog-song.md); [songs API](https://developer.apple.com/documentation/applemusicapi/songs-api.md). One blogger claims Apple exposes tempo/key/mood tags but not danceability/energy/valence (unverified; I could not confirm mood or tempo fields in Apple docs) — [dev.to](https://dev.to/birrings/spotifys-audiofeatures-api-died-in-2024-heres-what-i-built-to-replace-it-3dn3). Dev program is $99/yr per same source.

**Deezer** — track objects reportedly still carry a `preview` 30 s MP3 URL, now with short-lived signed URLs (~15 min `preview_expires_at` in one wrapper's samples); some tracks lack previews — secondary sources only: [SearchAPI.io](https://www.searchapi.io/docs/deezer-search-api); [apis.io](https://apis.io/providers/deezer/)

### Inferences
- For mood/energy: cheapest practical path is self-compute from previews (Q4) or ReccoBeats for Spotify-ID tracks; Cyanite for highest-quality tags if budget allows. Verify ReccoBeats terms/stability before depending on it (unofficial relative to Spotify; no primary docs read).
- Deezer previews expiring in ~15 min means fetch audio at index time and cache derived embeddings/features, not URLs (legal storage of previews: other researcher).

### Gaps
- Did not read Deezer, Last.fm, or Apple developer docs directly. Last.fm tags (`track.getTopTags`) status/ToS not verified. Cyanite, Soundcharts, Chartmetric pricing and rate limits not found. Musiio standalone status (apparently folded into Cyanite per Cyanite blog) not verified at source. Whether Spotify `preview_url` is returned by single-track GET for new apps unconfirmed.

## 4. Computing features yourself from previews

### Takeaway
Feasible: Essentia (tempo, key, danceability, Discogs-EffNet genre/embeddings, mood and arousal/valence models) or CLAP embeddings run on 30 s clips in Python at modest cost. Accuracy is lower than Spotify's old proprietary values but sufficient for coarse mood. Preview availability: Deezer and Apple yes (see above); Spotify limited.

### Cited Findings
- Essentia TF models: genre_discogs400, mood_* classifiers, arousal/valence, Discogs-EffNet embeddings — [Essentia models](https://essentia.upf.edu/models.html)
- A blogger notes Essentia analyzes 30 s clips for BPM/key/danceability/loudness, that iTunes previews are rate-limited (~25 req/min) and that some Essentia models are flagged "deprecated due to data-quality concerns" — [dev.to](https://dev.to/birrings/spotifys-audiofeatures-api-died-in-2024-heres-what-i-built-to-replace-it-3dn3) (secondary; not verified on Essentia site)
- Spotify previews removed from multi-get responses for new apps (Nov 2024) — [Spotify blog](https://developer.spotify.com/blog/2024-11-27-changes-to-the-web-api)
- Essentia BPM available as hosted model on Replicate — [Replicate](https://replicate.com/mtg/essentia-bpm/api)

### Inferences
- Pipeline: ISRC/title -> Apple/Deezer/iTunes preview -> Essentia/CLAP embedding + features -> cache per track. For a user-library pool (hundreds to a few thousand tracks) this is a one-time batch. Essentia licensing (AGPL for the library; model licenses CC-BY-NC-SA for many MTG models) may block commercial use — INFERENCE from memory, unverified; check before shipping.
- librosa tempo/energy are fine for tempo and RMS but give no mood.

### Gaps
- Did not verify Essentia model licenses, librosa details, or Apple preview availability policy in 2026.

## 5. Personalization and Instagram trending audio

### Takeaway
Using the user's library as the candidate pool is the best personalization lever and also dodges open-catalog scale. Spotify access to user history is constrained by dev-mode caps. Instagram has an official Audio API that returns trending audio, but only for Reels publishing on Facebook-Login business/creator accounts.

### Cited Findings
- Instagram Audio API: `GET /ig_audio?audio_type=music|original_sound` (omit query for trending); returns `audio_id`, title, duration_in_ms, display_artist, cover art, `download_url` (temporary, ~1.5 days, for preview) and `on_platform_audio_preview_link` (may be null); only audio authorized for third-party use, so selection can differ from the native app; requires `instagram_basic` + `instagram_content_publish` via Facebook Login, Business/Creator account with Page; not supported with Instagram Login; docs describe attaching audio to Reels via `audio_configuration`; previewing a Reel with audio unsupported — [Meta doc](https://developers.facebook.com/docs/instagram-platform/content-publishing/audio-api/)
- Stories publishing exists in the Content Publishing API; no documented API for the music sticker found — [Meta blog](https://developers.facebook.com/blog/post/2023/05/16/introducing-stories-publishing-to-the-content-publishing-api-on-instagram/)
- Zernio wraps Instagram audio search, max ~30 assets, no pagination — [Zernio docs](https://docs.zernio.com/instagram/search-instagram-audio)
- Spotify user-library endpoints (top tracks / recently played) were not named in the Feb 2026 removal list; playlists restricted to owned/collaborative; 5-user cap for dev mode — [migration guide](https://developer.spotify.com/documentation/web-api/tutorials/february-2026-migration-guide)

### Inferences
- Rank = a weighted blend: vibe score (CLAP/feature match) x taste prior (play count/recency) x optional trending boost (Instagram trending IDs). The Audio API's trending list is a Reels feature; the Story music sticker is probably only reachable from the app UI (the other researcher covers this).
- Apple Music user library access via MusicKit user token: not researched.

### Gaps
- Apple MusicKit personal library/recently-played endpoints and Spotify top-tracks/recently-played availability for new apps in 2026 not directly verified. Whether Audio API results can be used for Stories not documented.

## 6. Generative music alternative

### Takeaway
Feasible for short custom backing tracks at low cost (Lyria 3 via Gemini API, ~$0.04 per 30 s clip), but quality/licensing and API availability vary: Suno has no confirmed official public API, Udio has none, and both are mid-licensing transition.

### Cited Findings
- Lyria 3 Clip Preview (30 s) and Lyria 3 Pro Preview (up to ~3 min) in public preview in Gemini API; listed at ~$0.04 and ~$0.08 per song (August 2026, via third-party listings; Google pricing page not reached); single-turn, no iterative editing — [Google blog](https://blog.google/innovation-and-ai/technology/developers-tools/lyria-3-developers/); [OpenRouter](https://openrouter.ai/google/lyria-3-pro-preview); [invideo guide](https://invideo.io/blog/lyria-ai-music-generator/). A Lyria 3.5 doc page also exists — [Google AI docs](https://ai.google.dev/gemini-api/docs/generate-content/music-generation?hl=ko)
- Suno: Warner settlement Nov 2025; licensed v5/v6 models in 2026 with download gating; UMG/Sony litigation ongoing as of Apr 2026; Round Hill lawsuit Aug 2026; developer API described as planned, not confirmed — [Opus Pro Apr 2026](https://www.opus.pro/blog/ai-music-news-april-2026); [DMN Aug 2026](https://www.digitalmusicnews.com/2026/08/06/suno-changes-2026/); [MBW v6](https://musicbusinessworldwide.com/suno-v6-ai-music-models-launch-in-partnership-with-wmg-bmg-and-believe)
- Udio: deals with Universal, Warner (also Merlin, Kobalt per one source); walled-garden restrictions; no official public API per a third-party provider — [DMN Jul 2026](https://www.digitalmusicnews.com/2026/07/17/udio-buydrm-deal-walled-garden/); [Apiframe](https://apiframe.ai/blog/best-ai-music-generation-apis)
- Stable Audio Open: initial non-commercial license; Stability Community License allows commercial use under $1M annual revenue, enterprise license above; check model card — [Stability](https://stability.ai/news/stable-audio-open-research-paper); [HF](https://huggingface.co/stabilityai/stable-audio-open-1.0)

### Inferences
- Generated audio sidesteps catalog licensing and Instagram's sticker, but the output must be mixed into the exported video by the app itself (not an Instagram-native sound), so it loses the "music sticker" social attachment. VLM vibe text can be used directly as the generation prompt. Lyria 3 is likely the lowest-friction API today.

### Gaps
- MusicGen weight license (commonly said to be CC-BY-NC, from memory; I could not confirm), Lyria RealTime, Stable Audio 3 (a May 2026 DMN article exists, not read), and Vertex Lyria pricing not verified. Whether Instagram accepts or labels AI-generated audio in Stories not researched.
