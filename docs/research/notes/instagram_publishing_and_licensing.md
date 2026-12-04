# Instagram Story Publishing and Music Licensing (as of 2026-12-03)

Note on method: findings come from WebFetch of Meta developer docs (summarized by a small model; exact wording not verified verbatim) and WebSearch snippets. Meta docs pages were fetched at the live URLs and carry no page-level "last updated" date, so dates below are changelog entry dates.

## 1. Can the Instagram API publish Stories? Account requirements, limits, specs, unsupported features

### Takeaway
Yes. Stories can be published with media_type=STORIES via Content Publishing, but only for Instagram professional (Business/Creator) accounts; personal accounts have no API path. Music, link, poll and location stickers cannot be added via the API.

### Cited Findings
- Publish a story by creating a container with `media_type=STORIES` on `POST /<IG_USER_ID>/media`; `image_url` for images, `video_url` or resumable upload for video; then `media_publish`. Containers do not take caption, location_id or collaborators ("Not supported for Stories"). — [IG User Media reference](https://developers.facebook.com/docs/instagram-platform/instagram-graph-api/reference/ig-user/media)
- Account requirement: Instagram professional account. Facebook-Login variants require a linked Facebook Page (and Page Publishing Authorization if the Page requires it). Instagram Login variant (launched July 23, 2024, graph.instagram.com) does not require a Page. — [Content Publishing guide](https://developers.facebook.com/docs/instagram-platform/content-publishing); [Changelog](https://developers.facebook.com/docs/instagram-platform/changelog)
- Permissions: Instagram Login = `instagram_business_basic` + `instagram_business_content_publish`; Facebook Login = `instagram_basic` + `instagram_content_publish` + `pages_read_engagement`. Advanced or Standard Access required. — [Content Publishing guide](https://developers.facebook.com/docs/instagram-platform/content-publishing)
- Original 2023 launch post said only Business accounts could publish Stories at launch (v16.0 era); current docs say "professional accounts". — [Meta blog, 2023-05-16](https://developers.facebook.com/blog/post/2023/05/16/introducing-stories-publishing-to-the-content-publishing-api-on-instagram/)
- Rate limit: 100 API-published posts per 24h moving window (carousel = 1), checked via `GET /<IG_ID>/content_publishing_limit`. The same page also says 50/24h in the carousel section; the docs conflict. Whether Stories count toward the cap is not stated. — [Content Publishing guide](https://developers.facebook.com/docs/instagram-platform/content-publishing)
- Image story specs: JPEG only, max 8 MB, sRGB, 9:16 recommended. — [IG User Media reference](https://developers.facebook.com/docs/instagram-platform/instagram-graph-api/reference/ig-user/media)
- Video story specs: MP4/MOV, H.264 or HEVC, AAC audio (48 kHz max, mono/stereo, 128 kbps), 23-60 fps, max width 1920, 3-60 s, max 100 MB, max 25 Mbps VBR, moov atom at front, closed GOP, 4:2:0. Upload is async; poll `status_code` until FINISHED. Media URL must be publicly reachable (or use resumable upload to rupload.facebook.com). — [IG User Media reference](https://developers.facebook.com/docs/instagram-platform/instagram-graph-api/reference/ig-user/media)
- Stickers: link, poll and location stickers are not supported; mentioning users without a sticker is. `user_tags` support on image and video stories added July 9, 2025 (username required, x/y optional for stories). — [IG User Media reference](https://developers.facebook.com/docs/instagram-platform/instagram-graph-api/reference/ig-user/media)
- Stories expire after 24 h and are read via `GET /<ID>/stories`, not `/media`. alt_text not supported for stories. — [IG User Media reference](https://developers.facebook.com/docs/instagram-platform/instagram-graph-api/reference/ig-user/media); [Changelog](https://developers.facebook.com/docs/instagram-platform/changelog)
- Third-party scheduler help pages say the music sticker, links and other stickers cannot be applied via API and must be added in-app. — [Storrito help](https://helpcenter.storrito.com/en/article/is-the-music-sticker-supported-1uyi0s9); [OneUp help](https://help.oneupapp.io/en-us/article/does-oneup-support-adding-music-links-or-stickers-to-instagram-posts-or-stories-1kpogtf)
- Delete endpoint `DELETE /{ig_media_id}` for posts, Reels and stories added Dec 3, 2025 (needs `instagram_manage_contents`). — [Changelog](https://developers.facebook.com/docs/instagram-platform/changelog)
- `is_ai_generated` disclosure parameter added June 22, 2026. — [Changelog](https://developers.facebook.com/docs/instagram-platform/changelog)
- Instagram Basic Display API deprecated Dec 4, 2024; all requests error. It was read-only anyway. TechCrunch and vendor docs report the replacement APIs only work for professional accounts. — [Changelog](https://developers.facebook.com/docs/instagram-platform/changelog); [TechCrunch 2024-12-06](https://techcrunch.com/2024/12/06/instagram-locks-out-developers-of-third-party-consumer-apps)
- App review: Advanced/Standard Access required for the publish permissions. For an app used only on your own account, development-mode with the account as app role holder is commonly used; this is not stated in the fetched docs (see Inferences).

### Inferences
- A hobbyist whose account is Creator or Business can publish their own Stories via a dev-mode app without full App Review (standard practice for Meta apps with role users; not confirmed in fetched text).
- A personal account must convert to Creator (free, reversible) to use the API.
- Image stories must be converted to JPEG, and hosted at a public URL (or video via resumable upload).

### Gaps
- Official docs conflict on 100 vs 50 posts/24h, and do not say if Stories count.
- Docs do not state whether Stories count against the cap, nor whether dev-mode apps skip App Review for Stories specifically.
- I did not find a changelog entry stating the music sticker is unsupported for Stories; absence in the Stories reference plus vendor statements is the evidence.

## 2. Any API to attach Instagram-library music to a Story? Alternatives (manual, share intent, burn-in)

### Takeaway
No for Stories. A music API launched June 1, 2026 but covers Reels only and only Facebook Login apps. Options are: add the Music sticker manually in-app, use the Sharing-to-Stories intent (which opens the editor so the user can add music), or burn audio into the video.

### Cited Findings
- Instagram Audio API launched June 1, 2026 for Facebook Login apps: search/retrieve original sounds and Sound Collection music and attach to Reels at creation; `media_audio_type` field (MUSIC / ORIGINAL_SOUND) added same day. Stories not mentioned. — [Changelog](https://developers.facebook.com/docs/instagram-platform/changelog)
- Stories reference does not mention `audio_name` or audio search; `audio_name` is Reels-only. — [IG User Media reference](https://developers.facebook.com/docs/instagram-platform/instagram-graph-api/reference/ig-user/media)
- Changelog July 30, 2026: `media_url` omitted for video stories with copyrighted or flagged audio, even for the owner. — [Changelog](https://developers.facebook.com/docs/instagram-platform/changelog)
- Sharing to Stories, Android: action `com.instagram.share.ADD_TO_STORY`, extras `source_application`, `interactive_asset_uri`, `top_background_color`, `bottom_background_color`; background via setDataAndType content URI. — [Sharing to Stories](https://developers.facebook.com/docs/instagram-platform/sharing-to-stories)
- Sharing to Stories, iOS: `instagram-stories://share?source_application=<AppID>`, pasteboard keys `com.instagram.sharedSticker.backgroundImage` / `.stickerImage` / background colors; add `instagram-stories` to LSApplicationQueriesSchemes. — [Sharing to Stories](https://developers.facebook.com/docs/instagram-platform/sharing-to-stories)
- Asset limits: background image JPG/PNG min 720x1280 (9:16); background video H.264/H.265/WebM up to 1080p and 20 s (iOS <50 MB recommended); sticker JPG/PNG ~640x480. Facebook App ID required since January 2023. — [Sharing to Stories](https://developers.facebook.com/docs/instagram-platform/sharing-to-stories)
- Page content as fetched does not mention music or an attribution link (attribution/link was not found there; the older docs' attribution-link feature is unconfirmed). — [Sharing to Stories](https://developers.facebook.com/docs/instagram-platform/sharing-to-stories)
- Sharing intent works from a mobile app on a device with Instagram installed, and works for personal accounts (docs do not restrict by account type; user finishes in Instagram's editor where Music sticker is available).
- Burn-in approach: instagrapi's story-with-music helper muxes a track into a video, not the native music sticker. — [aiograpi story guide](https://subzeroid.github.io/aiograpi/dev/usage-guide/story/)

### Inferences
- Best low-risk workflow for personal/hobby: generate 9:16 media locally, deliver to phone (AirDrop/share), user picks Music sticker in the app (best legal footing: Instagram's own licence) and posts.
- Fully automated workflow: ffmpeg image-to-video with royalty-free audio, then Graph API publish (needs Creator/Business account).
- Mobile share intent requires writing a native app; not practical for a folder-based Python pipeline.

### Gaps
- Could not verify via official docs whether the Sharing to Stories attribution link still exists, or whether June 2026 Audio API will extend to Stories/Instagram Login.

## 3. Copyright: burned-in commercial song, muting, takedowns, Business vs personal

### Takeaway
Instagram's licensed library is for personal, non-commercial use; business accounts get restricted access and are steered to the Meta Sound Collection. A burned-in commercial track is subject to fingerprint detection and can be muted or blocked; the API now hides media_url for flagged audio.

### Cited Findings
- Instagram help: library music is intended for personal, non-commercial use; certain business accounts and certain post types have restricted access. Instagram does not publish which. — [Instagram Help](https://help.instagram.com/ipad-app/402084904469945) (via search snippet)
- Guidance: the more full-length recorded tracks in a video, the more likely it is limited (muted/blocked); shorter clips recommended; videos need a visual component. Tracks can become muted if agreements change. — [Instagram Help](https://help.instagram.com/629037417957828) (via search summary; direct fetch returned only the title)
- Meta Sound Collection: ~14,000 royalty-free tracks and sounds, reported to be usable commercially in Reels/Stories/ads; licence reportedly limited to Meta products. Sourced from secondary sites quoting the help center. — [Soundstripe summary](https://www.soundstripe.com/blogs/instagram-music-library); [Lilach Bullock](https://www.lilachbullock.com/meta-sound-collection/)
- Muted posts can show "Audio unavailable"/"Replace audio"; disputes possible. — [Epidemic Sound blog](https://epidemicsound.com/blog/how-to-use-copyright-music-on-instagram)
- API: July 30, 2026 changelog entry that media_url is omitted for video stories with copyrighted or flagged audio. — [Changelog](https://developers.facebook.com/docs/instagram-platform/changelog)
- Third-party editing before upload does not avoid detection or the need for a licence. — [Epidemic Sound blog](https://epidemicsound.com/blog/how-to-use-copyright-music-on-instagram) (single vendor source)

### Inferences
- A personal-use Story with a popular song burned in is likely detectable by audio fingerprinting; outcomes are muted/blocked audio rather than certain takedown, but a rights-holder claim or repeat issues could affect the account. Legal liability exists regardless of detection.
- API-published stories with burned-in commercial audio may lose media_url access and risk mute/limit; in a Business account this is higher risk.

### Gaps
- Rights Manager specifics for Stories, and strike/penalty thresholds, not found in primary sources. Exact Instagram Help text on Sound Collection not read directly.

## 4. Music sources with APIs for burn-in

### Takeaway
Few suitable free options. Epidemic Sound has a self-serve free API tier but with no commercial licence; Jamendo's API is free for non-commercial use; Pixabay Music and YouTube Audio Library have permissive licences but I found no confirmed music API. FMA's API appears shut down. Soundstripe/Artlist are negotiated partner APIs.

### Cited Findings
- Epidemic Sound: free plan with instant API key, full catalogue, limited credits, "no commercial licence, so you can't go live on it"; production requires Partner API agreement. Free-tier music gives end users a personal licence to post anywhere online; paid subscribers via ES Connect get commercial licence. Tracks cacheable up to 60 minutes. — [Epidemic Sound developer docs](https://developers.epidemicsound.com/docs/); [free API blog](https://www.epidemicsound.com/blog/free-api/)
- Epidemic Sound standalone personal licence: one production on personal social channels, one monetised YouTube channel. — [ES Single Track licence PDF](https://www.epidemicsound.com/staticfiles/legacy/20/documents/SingleTrackLicensesV9.pdf)
- Jamendo: API free for non-commercial use; other use needs a quote from licensing@jamendo.com. Each track has its own Creative Commons licence, so non-commercial API use does not clear a track for all uses. Jamendo Licensing sells commercial/social plans (e.g. 12.39 EUR/month listed). 35,000 requests/month claim is unverified. — [Jamendo API terms](https://devportal.jamendo.com/api_terms_of_use); [Jamendo licensing](https://licensing.jamendo.com/en/legal/termsofuse)
- Pixabay: music free for commercial and non-commercial use, attribution optional, cannot resell music files standalone. — [Pixabay FAQ](https://pixabay.com/service/faq/); [Pixabay terms](https://pixabay.com/service/terms/)
- YouTube Audio Library: per-track licence (standard no credit; Creative Commons needs attribution); third-party sources say usable outside YouTube if licence permits. — [YouTube Help](https://support.google.com/youtube/answer/3376882); [Third Chair blog](https://usethirdchair.com/blog/can-you-use-youtube-audio-library-music-on-instagram)
- Free Music Archive: shutdown announced 2018 then rescued; a third-party page says FMA shut its API due to server load. — [TechRadar 2018](https://techradar.com/news/the-free-music-archive-is-shutting-down-due-to-lack-of-funds); [Freedom251](https://freedom251.com/apps/free-music-archive/)
- Soundstripe: API terms (April 12, 2024) prohibit permanent download/caching without written consent; access via partnerships team. — [Soundstripe API terms](https://www.soundstripe.com/api-terms-of-use)
- Artlist: Music API marketed to developers, terms not public; consumer Social licence is 1 channel per platform, Pro 3. — [Artlist API blog](https://artlist.io/blog/your-fast-track-to-better-app-audio-with-the-artlist-music-api/); [Artlist licence](https://help-center.artlist.io/privacy-terms/artlist-license/)

### Inferences
- A simple hobby route: manually curate a folder of Pixabay / YouTube Audio Library / Epidemic Sound subscription tracks, since a "pick a song" step does not need an API. Epidemic Sound free API tier explicitly cannot go live (check whether personal hobby use counts).
- Jamendo: pick only tracks whose CC licence allows the intended use (avoid NC if the account is business/monetised; even a personal account's NC terms are a judgment call).

### Gaps
- Uppbeat and Musicbed: no API or terms found. Pixabay's API (images/videos) docs and whether it exposes music not confirmed. Artlist/Soundstripe pricing not found.

## 5. Unofficial approaches (instagrapi etc.): capability and risk

### Takeaway
instagrapi-style libraries use Instagram's private mobile API and can post Stories (including photo-with-music helpers that mux audio), even to personal accounts. This violates Instagram/Meta terms and carries account restriction and ban risk. Not recommended.

### Cited Findings
- instagrapi/aiograpi docs expose story upload and a "with music" helper that muxes a track into a video; they do not expose the native music sticker. — [aiograpi story guide](https://subzeroid.github.io/aiograpi/dev/usage-guide/story/)
- Meta's policy: Platform APIs are the only allowable means to access data programmatically without written permission; violations apply even if unintentional or unsuccessful; enforcement includes disabling apps and restricting access. — [Meta Automated Data Collection policy](https://developers.facebook.com/documentation/development/terms-and-policies/automated-data-collection.md)
- Instagram Terms of Use bar accessing/collecting information in unauthorized or automated ways. — [Instagram Terms (court-filed copy)](https://www.lb7.uscourts.gov/documents/19-1861URL1Termsofuse.pdf) (older copy; wording may differ)

### Inferences
- Private-API automation risks login challenges, action blocks, or permanent account bans; risk is highest on an account the user cares about. (Common knowledge; no primary source on ban rates found.)

### Gaps
- No primary-source data on actual ban rates, and I did not review current ToS text directly.

## 6. 2024-2026 changes

### Takeaway
Basic Display API ended Dec 4, 2024; Instagram API with Instagram Login launched July 2024; Stories gained user_tags (July 2025); a Reels-only Audio API arrived June 2026.

### Cited Findings
- July 23, 2024: Instagram API with Instagram Login launched (no Facebook Page needed). — [Changelog](https://developers.facebook.com/docs/instagram-platform/changelog)
- Dec 4, 2024: Basic Display API deprecated. — [Changelog](https://developers.facebook.com/docs/instagram-platform/changelog)
- Jan 21, 2025: Insights APIs added to Instagram Login; v1.0 endpoints deprecated (changelog gives conflicting all-version dates, April 21 vs May 20, 2025). — [Changelog](https://developers.facebook.com/docs/instagram-platform/changelog)
- Mar 24, 2025 alt_text; Jul 9, 2025 story user_tags; Dec 3, 2025 delete endpoint and Trial Reels; Apr 22, 2026 paid-partnership label; Jun 1, 2026 Audio API (Reels, Facebook Login); Jun 22, 2026 is_ai_generated and story link_clicks insights; Jul 30, 2026 media_url hidden for flagged-audio stories. — [Changelog](https://developers.facebook.com/docs/instagram-platform/changelog)
- Current API version in docs referenced as v27.0 (upload URL). — [IG User Media reference](https://developers.facebook.com/docs/instagram-platform/instagram-graph-api/reference/ig-user/media)

### Inferences
- Meta's direction is to open music to Reels via Sound Collection, so a Stories equivalent is plausible but unannounced.

### Gaps
- Edits app and any Meta music licensing policy changes in 2024-2026 were not researched; no results gathered.
