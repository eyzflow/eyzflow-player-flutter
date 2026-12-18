## Unreleased

- Highlight only (EYF-1106): `EYZFlowPlayer(playback:
  EYZFlowPlayback.highlight)` plays only the stream's highlight, the most
  catchy part marked in Stream → Signals, e.g. as a muted preview, as the web
  player 0.21.0 does. It starts there, the seek bar covers only the
  highlight, and at its end playback pauses (`onHighlightEnd`); Play starts
  it again, and with `features.loop` it starts again by itself. It starts
  muted (`highlightMuted`, default true); the viewer turns the sound on with
  a speaker button on phones and tablets, or "Turn sound on" (OK) on TV.
  No ads, skip buttons, recap, end screen, Up next, episode controls,
  Chromecast or AirPlay, and no watch progress or watched seconds. On phones
  and tablets the highlight has its own controls in place of the native
  ones. A stream without a highlight plays like any other. Changing
  `playback` reloads the stream. `VideoplayerFeatureView` takes it as
  `PlayerOptions.highlight` (`PlayerHighlight`).
- `StreamSignalType` now includes `highlight`. Apps with an exhaustive switch
  over it need a case (`onSignal` never reports it).
- `VideoplaybackSession.startAt` opens playback at a given position instead
  of the source's resume position; `PlayerControls.thumbnailOffset` moves
  the seek bar's thumbnails.

## 0.16.2

- Android video shows on devices that stacked Flutter over it (EYF-1046):
  the video surface is now a media overlay, above Flutter's own surface and
  still below the window, so the controls keep drawing over it. On a Fire TV
  Stick on Fire OS 6, backdrops and DRM films played with sound over a black
  picture.

## 0.16.1

- TV remote (EYF-1042): with the controls hidden, OK (and Enter) only brings
  them back, on Play/Pause; it no longer pauses the film on the same press.
  A second OK pauses. A skip or recap button shown over the video still
  takes OK, media Play/Pause keys still toggle at once, and
  `features.controls: false` still plays and pauses on OK.

## 0.16.0

- Backdrops start at the starting quality too (EYF-1003):
  `EYZFlowBackdropController` and `EYZFlowBackdropController.url` take
  `startBitrate` and `keepStartQuality`, as the widget does. Android starts
  ExoPlayer's estimate there, iOS starts AVPlayer on the highest quality at
  or below it (with `keepStartQuality`, leaving out the ones below half of it
  until the picture stands still for 3 seconds), and Tizen passes it to AVPlay
  for HLS. The backdrop does not read the player config.
- `EYZFlowBackdropVideo.open` takes `startBitrate` and `keepStartQuality`:
  a fake passed through `video` needs the two parameters.

## 0.15.0

- Starting quality (EYF-1003): `startBitrate` (bits per second), on the
  widget or in the player config, sets where adaptive playback starts, so
  short and background videos no longer open blurry. The widget's value wins
  over the config's. Android and Android TV start ExoPlayer at that bandwidth
  estimate until the first segments are measured; iOS loads the master
  playlist and starts on the highest variant at or below it; Tizen passes it
  to AVPlay as its start bitrate, for the film and for HLS ads. On Android
  and iOS, IMA picks the ad's media file at or below it.
  `NativeVideoPlayerPlaylist` and `NativeVideoPlayerPlaylistItem` take
  `startBitrate` too, and a season recap's episode moments start at it,
  within the recap's 720p. Quality keeps adapting afterwards.
- `keepStartQuality` on the widget (iOS, off by default): with
  `startBitrate`, the served playlist leaves out the qualities below half of
  the start one, so AVPlayer cannot fall back to the lowest before its first
  frame, which it does on all but fast connections. When the video stands
  still for 3 seconds while it should play, the full playlist is reloaded at
  the same position. Also read from the player config
  (`PlayerConfig.keepStartQuality`, `PlayerConfigOverride.keepStartQuality`);
  the widget's value wins. New: `PlayerOptions.keepStartQuality`,
  `hlsStartVariant(floor:)`, `startQualityFloor`, `startFloorPatience`.

## 0.14.0

- Backdrop (EYF-1004): `EYZFlowBackdropController` and `EYZFlowBackdropView`
  play a stream inline behind a page (a title page's trailer, a welcome
  screen's clip) with no controls, input, session, analytics or watch
  progress. The player key is still checked. Android and iOS use a bare
  native player, Tizen uses AVPlay, which cannot loop, so a looping backdrop
  ends there. `EYZFlowBackdropController.url` plays any clip by URL (HLS or
  MP4) without a key check.
- Android: a player at volume 0 holds no audio focus, so a muted preview no
  longer pauses another app's audio. Sound asks for focus again.

## 0.13.0

- Errors (EYF-954): set `onEYZFlowPlayerError` to send the errors the player
  handles on its own to your error tracker (Sentry, Crashlytics, …), with
  what it was doing and the raw error and stack trace. Startup and playback
  failures, DRM licence transport, tracks, ads, recaps and watch progress
  report there, and so do the key check, the playback session and the device
  id, which before only printed, a startup timeout, which was logged
  without its error, and a player config that could not be loaded. The device log is unchanged: raw errors
  still never reach it.
- Player config (EYF-618): a config that fails or takes longer than the 5 s
  playback waits for is asked for once more in the background, and its theme
  is applied to the controls when it arrives. Before, the controls kept the
  player's own white look for the whole session, e.g. on an Android TV with a
  slow first request. Features such as ads still come only from a config
  loaded before playback starts. A failed config load is now logged
  (`debugPrint`) instead of failing silently.

## 0.12.1

- Recap on TV (EYF-537): the remote reaches Continue watching again. Right
  from Play or Next jumped back to the slideshow behind the buttons, which
  can hold focus and sat "to the right" of them, so Continue watching could
  not be focused with the D-pad (slide recaps and the season recap video
  alike). The slideshow is now left out of left/right movement; Up, Back and
  opening the recap still focus it.

## 0.12.0

- Episodes (EYF-559, from web player 0.14.0, EYF-557): on an episode
  (`EYZFlowFilm(catalogueId)` with a storefront) the player finds the
  series' episodes in the content API, or takes `episodes:`. A Next episode
  button (on TV with the next episode's card while focused) and an Episodes
  panel with season tabs, pictures, lengths, progress and the episode
  playing marked; on phones both sit in the native controls (Media3's bottom
  bar, under Cast and Recap on iOS), on Android TV and Tizen in the bottom
  row, driven by the D-pad. The end screen's Up next is the next episode
  when the app names none. A picked episode plays in place from the viewer's
  saved position with its own offer, watch progress and season recap;
  `onEpisodeChange` hears it first and can prevent it.
  `loadEYZFlowSeriesEpisodes` is exported. Texts in en, de, fr and nl.
- Season recap video (EYF-542): with recap video on, a season recap's slides
  that name their episode (`&s=<stream id>`) play that episode's moment on a
  second, muted native player (720p, licensed with the viewer's
  authorization, no session, analytics, watch progress or royalties). The
  still stays when it fails or shows no frame within 5 s. Android phones and
  tablets; Android TV, Tizen and (until tried on a device) iOS keep stills.

## 0.11.0

- `EYZFlowPlayer(preferredAudioLanguage:, preferredSubtitleLanguage:)`
  (EYF-539), as in the web and iOS players: the film starts in the app's
  audio language and with its subtitles when the stream has them (`de`,
  `de-DE`, `deu` and `ger` all match), on Android, iOS, Android TV and Tizen.
  A subtitle choice the viewer made in the player before still wins, as does
  what the TV played when casting hands back; the viewer can still switch.
  Neither counts as the viewer's choice: nothing is remembered, no track
  event is reported.
- Recap video moments play in `preferredAudioLanguage`; the viewer's own
  audio comes back when the recap closes. The recap's language now also
  follows both options, after the viewer's remembered subtitle choice.

## 0.10.0

- Recap (EYF-537, from web player 0.13.0): a stream's recap from
  `recaps/index.json` on the stream CDN (or `recapUrl`, or `seasonRecap` for
  the episodes before) shows as a photo-stack slideshow over the paused film:
  photos land, drift and move back in the stack, a glow of the picture tints
  the background, title and text bottom left, progress segments on top, no
  slide numbers. At most 12 slides, only up to the viewer's position. A Recap
  icon sits among the control bar's buttons (Media3's bottom bar, under Cast
  on iOS, the TV bottom row) wherever a recap helps, and a button shaped like
  Skip intro shows over the video for 20 s after a resume (prominently after
  `lastWatchedAt` 3+ days ago) or at an episode's start with a season recap.
  The Recap icon is a clock with a back arrow, as in the web player; after a
  long break the button says "Catch up". Texts in en, de, fr and nl.
- Recap on TV remotes (Android TV, Tizen): Left and Right step through the
  slides, OK pauses, Down moves to the buttons and Up or Back returns, Back
  (Return on Tizen) closes the recap and the film plays on. The recap opens
  with no button focused.
- Recap with video (`recapVideo`, `features.recapVideo`, off by default;
  Android, iOS, Android TV): each slide plays its moment of the film on its
  photo from the main stream, capped at 720p, never past the viewer's
  position. Watch progress, beats, royalty seconds, signals, playback events
  and ads are held meanwhile; closing goes back to where the viewer was.
  Sound (`recapSound`, `features.recapSound`, off by default) at 30% with
  fades, a speaker toggle the device remembers.
- `onRecapOpen`, `onRecapClose`, `openRecapOnStart`, and
  `findEYZFlowRecapOffer` for a Recap button on the app's film page;
  `loadEYZFlowRecap` and the recap rules are exported.
- Config: `features.recap` (on when missing), `features.recapVideo` and
  `features.recapSound` (off when missing).
- Example app: builds with current Flutter (Gradle 9.3.1, Android Gradle
  Plugin 9.1.1); `EYZFLOW_START_AT`, `EYZFLOW_DRM_AUTHORIZATION`,
  `EYZFLOW_RECAP_URL` and `EYZFLOW_RECAP_VIDEO` defines and recap fields.

## 0.9.2

- Forced subtitles (EYF-520): forced tracks now play whenever full
  subtitles are off: at the start, after the viewer picks Off, and in the
  new language after an audio switch. 0.9.1 only took them out of the menu,
  so their lines (a sign, a scene in another language) never showed. Picking
  full subtitles replaces them. Tizen draws them too.
- Casting (EYF-520): the subtitle menu while casting no longer lists the
  TV's forced tracks (DASH role `forced-subtitle`); Off on the TV, and the
  phone's Off or a language the TV lacks, play the forced track in the TV's
  audio language.

## 0.9.1

- Subtitles (EYF-520): forced subtitle tracks (HLS `FORCED=YES`, only the
  lines in another language) are no longer offered in the subtitle menu or
  picked for a remembered language. Android and iOS report the flag from the
  player; on Tizen it is read from the master playlist.
- Skip intro (EYF-520): on Android a skip lands on the end of the intro,
  recap or credits instead of a keyframe up to a few seconds before it, and
  the button no longer comes back while the player is still landing.

## 0.9.0

- TV controls, new design (EYF-517): on Android TV and Tizen the title sits
  top left; the seek bar, elapsed and remaining time, and one row of round
  buttons (back 15, play/pause, forward 15 on the left; audio and subtitles
  on the right) sit at the bottom. The seek bar has a glowing knob that
  takes a ring when focused, and its preview is a rounded card with the
  time. Audio and subtitle panels are a floating card; the TV skip button
  is a light pill with the OK key. Colours still come from the config's
  theme.
- TV remote (EYF-517): Up and Down now walk back button, seek bar, bottom
  row. Play/pause is still where focus starts and where it lands entering
  the bottom row.
- Tizen (EYF-517): the controls, track panels, skip button, ad screen,
  "Ad in 5" notice and end screen are no longer drawn at half size; they
  cover the same share of the screen as on Android TV.
- New "Remaining" text in en/de/fr/nl.

## 0.8.4

- Android TV play/pause (EYF-513): the play/pause button no longer shows
  Play for a moment after each seek. It follows the viewer's intent; only a
  pause, the end of the film or an error turns it to Play.

## 0.8.3

- TV seeking (EYF-511): while the viewer seeks with the seek bar or FF/RW,
  the back, play/pause and forward buttons in the middle fade out so the
  frame they are looking for is clear, and come back once the seek is made.
  Pressing the middle back or forward button itself keeps them up.
- TV start (EYF-512): a film opens without the controls overlay, and
  without play/pause flipping from Play to Pause; only the spinner shows
  while it loads. The first key press brings the controls up on
  play/pause. With `autoHideControls: false` they are up from the start,
  as before.

## 0.8.2

- Seek thumbnails (EYF-505): every sprite of a film's thumbnail track now
  downloads once, as soon as the track loads, and stays for that film, so
  seeking no longer fetches images and previews show without a wait. Only a
  few sprites are decoded at a time, to keep memory low on TVs. Each tile is
  cut out of its sprite pixel for pixel, so the thin line from the tile above
  (or beside it) no longer shows on the preview.
- TV seek bar (EYF-506): OK on the focused seek bar plays and pauses. After
  Left or Right, OK seeks to the previewed point at once instead of waiting
  for the skip delay, and leaves play/pause as it was.

## 0.8.1

- Cast button on iOS (EYF-495): the button no longer sits on AVKit's top bar
  over the volume control. It is now a native round button, the same size as
  AVKit's, under the trailing end of that bar and lined up with the volume
  button, in portrait, landscape and on iPad. It follows AVKit when the bar
  moves with the safe area (after a rotation). Hidden during ad breaks, as
  before; iOS 15 and later. Android's Cast button is unchanged.

## 0.8.0

- Watch progress (EYF-493): the player saves the viewer's place in a film to
  the EYZFlow watch history itself
  (`PUT /v1/content/storefront/{storefrontId}/watch-history`), with the
  viewer's `drmAuthorization`, the storefront and `offerId`, so apps no longer
  need their own `WatchProgressStore`. An app's own `watchProgressStore` still
  replaces it; `saveWatchProgress: false` saves nothing. Without the viewer's
  authorization or a storefront nothing is sent. New: `EYZFlowWatchHistoryStore`.
- A save counts as completed once the position reaches the player config's new
  `watchProgress.completedPercent` of the film (50–100, default 95; 100 means
  only the end), not only at the very end. `WatchProgressRecorder.report` and
  `checkpoint` take an optional `duration` for it.
- A film opened and closed straight away no longer shows in "Continue
  watching": the first save is never one at 0 seconds that is not completed.
  The same save twice in a row is sent once.

## 0.7.1

- Chromecast tracks (EYF-480): the phone's audio and subtitle languages are
  sent to the TV once it plays. Sent while it still loaded, they were lost
  because the receiver goes back to its default tracks when the film starts.
  Stopping while the TV still loads keeps the phone's own choice.

## 0.7.0

- Chromecast tracks (EYF-480): casting starts the TV with the phone's audio and
  subtitle languages, and subtitles turned off on the phone stay off. The
  casting screen has Audio and Subtitles panels that switch tracks on the TV
  (with 5.1, 7.1 and AD labels where the receiver names them), and changes made
  with the TV's own remote menu show on the phone. When casting ends, the phone
  resumes with the TV's last languages. The cast clock and watch progress move
  between the receiver's reports and hold while it buffers or seeks.
- Cast receiver (EYF-476): on a TV with a remote, Up or Menu opens a Subtitles /
  Audio menu over the film (`cast-receiver/index.html`, hosted at
  `https://stream.eyzflow.com/cast/index.html`; not part of the package).

## 0.6.3

- Chromecast (EYF-479): with no `castReceiverAppId` and no `cast.receiverAppId`
  in the player config, films now cast through the EYZFlow receiver
  (`A534F914`) instead of offering no Cast, and trailers no longer go to
  Google's default receiver. An app or config that names its own receiver
  keeps it. Matches the web player 0.9.1.

## 0.6.2

- Subtitles on Tizen (EYF-467): the controls' bottom bar no longer covers the
  subtitles. While the controls show, the subtitles move up above the progress
  bar and track buttons, and drop back when they hide.

## 0.6.1

- Playback sessions (EYF-466): the heartbeat and the close no longer send
  `Content-Type: application/json` without a body. The API refused them (400),
  so sessions went stale and a closed player kept counting against the plan's
  stream limit.

## 0.6.0

- Removed (EYF-225): the deprecated `Eyzflow…` aliases from 0.5.0
  (`EyzflowPlayer`, `EyzflowSource`, `setEyzflowPlayerLanguage` and the
  rest). Use the `EYZFlow…` names.
- Ads on Tizen (EYF-216). There is no IMA for Tizen, so the player reads the
  config's ad tag itself and plays the ads in AVPlay, with the same rules as
  the other platforms: the stream's ad break markers, the viewer's plan, the
  "Ad in 5" countdown, and ad breaks in the playback events.
  - VAST 2–4 inline and wrapper ads, ad pods, and VMAP pre-rolls, mid-rolls
    and post-rolls; MP4 (up to 1080p) or HLS media.
  - Impression, quartile, complete, skip, progress and error tracking.
  - "Ad 1 of 2 · 0:12" over the ad and a Skip button for skippable ads,
    reachable with the remote.
  - The film's player hands its video decoder to the ad's player for a
    mid-roll or post-roll, and the pre-roll plays before the film loads.
  - New dependency: `xml`.
- Skip buttons on Tizen (EYF-214): after OK on "Skip intro" (or recap,
  credits) the button no longer comes back for a few seconds. AVPlay reports
  the skip's target as soon as the seek is sent, then the old position until
  PlusPlayer lands; a skipped signal now stays dismissed until two position
  reports in a row are past the target.

## 0.5.1

- Royalty usage (EYF-231): with `offerId`, `drmAuthorization` and a
  storefront, a film reports the seconds the viewer watched to
  `playback-events` for licensor royalties: every 30 s while playing, on a
  pause, at the end, when the app goes to the background and when the player
  closes. Ads, pauses, seeks and stalls don't count, and it works with or
  without a player key. `PlaybackCoordinatorConfig` takes `offerId` and
  `catalogueId`; `UsageReporter`, `HttpUsageSender` and `usageSender` are
  public.

## 0.5.0

- Renamed (EYF-225): every public `Eyzflow…` name is now spelled `EYZFlow…`
  to match the product, e.g. `EYZFlowPlayer`, `EYZFlowSource`, `EYZFlowFilm`,
  `EYZFlowEndpoints`, `EYZFlowPlayerStatus` and `setEYZFlowPlayerLanguage`.
  The old names still work as deprecated aliases and are removed in 0.6.0.
  The package name `eyzflow_player` is unchanged. The native plugin classes
  are now `EYZFlowPlayerPlugin`; Flutter regenerates the registrant on the
  next build.

## 0.4.0

- Skip intro, recap and credits (EYF-214). The signals marked on a stream
  (Stream → Signals) are read from its HLS playlist, on every route. While
  playback is in one, a "Skip intro", "Skip recap" or "Skip credits" button
  shows: tapped on phones and tablets; on TV it holds focus while the
  controls are hidden, so OK skips. `features.skipButtons: false` hides it.
  The button takes the config's theme. Text in en, de, fr and nl.
- New playback events `PlaybackSignalStarted` and `PlaybackSignalEnded`, and
  `EYZFlowPlayer.onSignal`, for offering the next episode at the closing
  credits. `PlaybackEvent` is sealed: an exhaustive `switch` over it needs
  the two new cases.
- The stream's playlist is now read once per playback for its markers even
  without ads; `loadHlsAdBreaks` is replaced by `loadHlsMarkers`.
- `skipButtonTypes` (EYF-223): the skip button per signal type, from the
  player config or inline. By default intro, recap and opening credits; no
  "Skip credits" over the closing credits unless `closingCredits: true`.
- An end screen (EYF-222): `EYZFlowPlayer.endScreen` shows "Up next" with a
  countdown and a row of films the app passes, at the closing credits (the
  video shrunk into a corner) or after the film; a picked film plays in
  place with its own key check, session and DRM (`onSelect` can prevent it).
  On TV it takes the remote's focus. A stream without a closing credits
  signal gets it `secondsBeforeEnd` seconds before the end (default 20). The
  config's `features.endScreen` and `endScreen` settings apply.
  `overlayBuilder` draws the app's own UI instead. When it appears in native
  full screen the player leaves full screen, and at the end of the film it
  stays open on the end screen. Texts in en, de, fr and nl.

## 0.3.0

- Ads follow the viewer's plan (EYF-210). The playback session's `ads` and
  `ad_targeting` (`PlaybackSession.ads`, `PlaybackSession.adTargeting`) are
  read before the player loads: `ads: false` makes no ad request at all, and
  `ad_targeting` is added to the tag's `cust_params` (a key the tag already
  sets keeps the tag's value). Without an answer the config decides, as
  before. `EyzflowPlayerReady` has the new `planAds` and `adTargeting` fields,
  and `PlayerOptions.withAds()` swaps the ads once the plan has answered.
- Playback sessions now open for clear streams too, whenever
  `drmAuthorization` and a storefront are given, so a plan's stream limit
  counts trailers. A host that passes them for trailers can now get
  `onLimitReached` there.
- A countdown before each mid-roll (EYF-208): a corner notice, "Ad in 5" …
  "Ad in 1", for the stream's ad break markers, else a VMAP tag's mid-roll
  cue points (never a pre-roll or post-roll). In en, de, fr and nl. It hides
  while paused or seeking, during an ad, on AirPlay and once the break is
  seeked past. It takes no touch or focus; on Android TV it stays up while the
  controls are hidden.
  - `features.adCountdown` (`PlayerFeatures.adCountdown`) switches it; missing
    means on.
  - `ads.countdownSeconds` (`PlayerAdsConfig.countdownSeconds`) sets its
    length, 1–30 s, default 5 (`adCountdownLength()` rounds and clamps).
  - Both apply from an inline `config` change without reloading the stream
    (`PlayerOptions.adCountdown`, `adCountdownSeconds`, `withAdCountdown()`).
- `PlayerFeatures.toJson()` and `PlayerAdsConfig.toJson()` now include
  `adCountdown` and `countdownSeconds`.

## 0.2.0

- Ads from the player config (`features.ads`, `ads.adTagUrl`) on Android,
  Android TV and iOS, through Google IMA (`interactive_media_ads`). Ad breaks
  follow the stream's SCTE-35 markers; streams without markers follow the tag.
  See the README's Ads section.
- `PlaybackAdBreakStarted` and `PlaybackAdBreakEnded` playback events; a
  host's exhaustive `switch` over `PlaybackEvent` needs the two new cases.
- `BeatCollector.beginAd` / `endAd`: ad time is left out of the beats.
- Android apps need core library desugaring for IMA (README, Host setup).

## 0.1.0

First release.

- `EyzflowPlayer`: full-screen playback of EYZFlow streams on Android, Android
  TV, iOS and Samsung Tizen TVs, with Widevine and FairPlay DRM, subtitles,
  audio tracks, resume and watch progress (`WatchProgressStore`).
- The EYZFlow rules around playback: the player key check, playback sessions
  for stream and device limits, and playback quality analytics.
- Player configs from the dashboard (`configId`) with inline overrides.
- Chromecast on phones and tablets through the EYZFlow Cast receiver, and
  AirPlay on iOS.
- TV controls for remotes: fast seeking with thumbnail previews, audio and
  subtitle panels with built-in language names (en, de, fr, nl).
- Headless clients for the key check, playback sessions and analytics.
