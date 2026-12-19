# eyzflow_player

The EYZFlow video player for Flutter apps, in one package:

- **The player:** fullscreen playback of EYZFlow streams. AVPlay on Samsung
  Tizen TVs, ExoPlayer on Android and Android TV, AVPlayer on iOS; Widevine and
  FairPlay DRM; the TV controls overlay; subtitles and audio tracks; resume and
  watch progress saved to the EYZFlow watch history. How it works:
  [doc/player.md](doc/player.md).
- **The EYZFlow rules around it,** the same as the EYZFlow web
  player:
  - **Player key check:** `POST /v1/player/license`, renewed while playing.
  - **Stream and device limits:** a playback session that opens, heartbeats
    and closes, with `STREAM_LIMIT` / `DEVICE_LIMIT` refusals shown to the
    viewer.
  - **Playback quality analytics:** cumulative beats to `POST /v1/player/beat`
    (startup time, played, paused and stalled time, stalls, seeks, errors).

## Use

```dart
import 'package:eyzflow_player/eyzflow_player.dart';

Navigator.of(context).push(MaterialPageRoute<void>(
  fullscreenDialog: true,
  builder: (_) => EYZFlowPlayer(
    streamId: streamId,                       // not the catalogue id
    title: title,
    sourceType: EYZFlowFilm(catalogueId),     // or EYZFlowTrailer(…)
    progressSeconds: resumeAt,
    isTv: isTv,
    drmAuthorization: 'Bearer $cognitoAccessToken',
    storefrontId: storefront.id,
    drmParameters: const {'source': 'internal'},
    offerId: offer.id,                        // royalties: see below
    playerKey: 'pk_…',                        // optional
    configId: 'cfg_…',                        // optional: dashboard player config
    saveWatchProgress: true,                  // optional: see Watch progress
    watchProgressStore: myWatchHistory,       // optional: the app's own store
    language: 'de',                           // optional: en, de, fr, nl
    preferredAudioLanguage: 'de',             // optional: start in German audio when the stream has it
    preferredSubtitleLanguage: 'de',          // optional: German subtitles from the start, when there
    startBitrate: 20000000,                   // optional: starting quality in bit/s, see Starting quality
    onLimitReached: (limit) => …,             // STREAM_LIMIT, DEVICE_LIMIT, …
    onLicenseError: (error) => …,             // PLAYER_KEY_INVALID, …
    onPlaybackEvent: (event) => …,            // the host's own analytics
  ),
));
```

Pass the viewer's `Authorization` and the storefront, and the player builds the
DRM `access-token` header itself.

`VideoplayerFeatureView(videoSource: …)` is still exported: the player alone,
with no key check, session or beats, and a ready-made `drmAccessHeader`.

### Starting quality

Adaptive streaming starts low and climbs, so short and background videos can
look soft for their first seconds. `startBitrate` (bits per second) tells the
player where to start: `20000000` (20 Mbit/s) starts on the stream's top
quality. Quality keeps adapting to the network afterwards. Without it the
player starts as it does today.

- **Android and Android TV:** ExoPlayer takes `startBitrate` as its bandwidth
  estimate until the first segments are measured (about 2 s or 512 KB of
  video), then measures as usual. Like any estimate it keeps headroom: the
  first quality is the highest that fits in about 70% of it, so give a little
  more than the quality you want to start on.
- **iOS:** AVPlayer starts on the master playlist's first variant. The player
  loads the master playlist, picks the highest variant at or below
  `startBitrate` (the lowest when all are above it), moves it first and plays
  that playlist; media playlists, segments and FairPlay keys load as before.
  When the playlist cannot be loaded within 3 s, AVPlayer starts as usual.
- **Tizen:** AVPlay takes it as `ADAPTIVE_INFO` `STARTBITRATE`, set after the
  stream opens and before it prepares, and adapts from there. The player's
  own ads start the same way when the ad is HLS; an MP4 ad is a single file.
- **Ads on Android and iOS:** Google IMA is told to pick the ad's media file
  at or below `startBitrate` (or the closest one when none is). IMA on iOS
  prefers an ad's HLS file, which adapts on its own, so there this only picks
  the file of ads that have MP4 files only.

On iOS, AVPlayer can still step down before the first frame: it measures the
connection on the small playlist files, reads it as slow and falls back to
the lowest quality. In our tests that happened on everything but fast
connections (about 20 Mbit/s and up). `keepStartQuality: true` stops it, for
short and background videos:

```dart
EYZFlowPlayer(streamId: id, startBitrate: 20000000, keepStartQuality: true)
```

The playlist the player serves then leaves out the qualities below half of
the start one, so AVPlayer has nothing lower to fall back to. If the video
stands still for 3 seconds while it should play (starting, or after a drop in
speed), the player reloads the full playlist at the same position and plays
on at a lower quality. It is off by default because of that pause: on a slow
connection it costs a few seconds before playback goes on. Android ignores
it: ExoPlayer already starts at `startBitrate`. The player config can turn it
on too (`keepStartQuality`, "Keep the starting quality" in the dashboard);
the widget's value wins over it.

A `startBitrate` in the player config (remote or inline) sets it for every
film that plays with that config; the widget's `startBitrate` wins over it.
`NativeVideoPlayerPlaylist` takes `startBitrate` too, for every item, and a
`NativeVideoPlayerPlaylistItem` can set its own. A season recap's episode
moments start at the film's `startBitrate` as well, within the recap's 720p.
The dashboard does not offer the field yet.

### What happens

Before playback, in the web player's order:

1. Reads this device's id (`shared_preferences`, key `eyzflow.deviceId`).
2. With a `playerKey`: the key check, sending the app (`{platform, id}`) in
   place of a web page's Origin. A refusal shows the error screen and calls
   `onLicenseError`. If the check cannot be made, playback goes on without a
   token and without analytics.
3. With `drmAuthorization` and `storefrontId`: opens a playback session with
   `platform` (`android`, `androidtv`, `ios`, `tizen`) and `X-Device-Id`, for
   a trailer too (it says whether the viewer's plan plays ads, see
   [Ads](#ads)), so trailers count against the plan's stream limit. A limit
   shows the error screen and calls `onLimitReached`. Any other failure
   carries on; the DRM licence request enforces the limits too.
4. For a film: builds the `access-token`: `authorization` plus
   `storefront_id`, `device_id`, `playback_session_id` and `player_token`,
   with any `drmParameters`.

While playing: the token renews after `refresh_after` (a refusal stops playback
only when the organisation enforces), the session heartbeats at the interval
the backend gives (a session ended elsewhere stops playback with
`PLAYBACK_SESSION_ENDED`), and beats go out every heartbeat interval, at once on
the first frame and on errors, and when the app goes to the background. On
close: a final beat and `DELETE` of the session.

Without `playerKey` there is no key check and no beats. Without `storefrontId`
(or `drmAuthorization`) there is no session. A trailer plays without DRM.

### Viewer messages

The player's own copy (controls, playback errors) is localized in en, de, fr
and nl (`EYZFlowPlayer(language:)` or `setEYZFlowPlayerLanguage`, else the
device's language). Track names in the TV audio and subtitle panels come from
a built-in table (Unicode CLDR) in the same language: "Deutsch" for `de`,
`deu`, `ger` or `de_DE`; set `EYZFlowLanguageNames.resolver` to use your own.
The limit and key messages are the web
player's, in English; replace the error screen with `errorBuilder` to show
your own (the failure carries its code).

| Code | Message |
|---|---|
| `STREAM_LIMIT` | You're watching on too many screens. Stop playback on another device to watch here. |
| `DEVICE_LIMIT` | Your plan's device limit is reached. Remove a device in your account to watch here. |
| `DEVICE_REVOKED`, `SESSION_REVOKED` | You were signed out on this device. Sign in again to watch. |
| `PLAYBACK_SESSION_ENDED` | Playback was stopped from another device. |
| `PLAYER_KEY_INVALID` | This player is not set up correctly (invalid player key). |
| `DOMAIN_NOT_ALLOWED`, `APP_NOT_ALLOWED`, … | This video cannot be played in this app. |

### Playback events

`onPlaybackEvent` reports what playback does: ready, started, paused, resumed,
seeked, buffering started/ended, error, audio/subtitle track changed, ad break
started/ended, completed, closed. The beats are computed from them; a host can also send them
to its own analytics. Rules and limits: [doc/player.md](doc/player.md#playback-events).

### Errors

`onEYZFlowPlayerError` receives every error the player handles on its own,
with what it was doing (`startup failed`, `licence check failed`, …), the raw
error and its stack trace. Set it once at start-up to send them to your error
tracker; the package imports none. The raw error may hold URLs or server
responses, so redact it on the way out. `onError` on the widget is different:
it gives the text of a failure the viewer sees.

```dart
onEYZFlowPlayerError = (what, error, stackTrace) =>
    tracker.capture(error, stackTrace, message: what);
```

### Chromecast and AirPlay

On Android and iOS phones and tablets, a **Cast** button appears once a
Chromecast is found on the Wi-Fi: inside the native controls on Android (it
fades with them), top right on iOS. Picking a TV hands the film over at the
phone's position; the phone shows the poster, "Playing on …", play/pause, a
seek bar and **Stop casting**, which hands playback back at the TV's position.
The TV selects the phone’s current audio and subtitle languages when matching
tracks are available. Subtitles turned off on the phone stay off on the TV.
The casting screen’s Audio and Subtitles panels switch tracks on the TV.
Audio labels show 5.1, 7.1 and AD when the receiver identifies the rendition.
When casting ends, the phone resumes with the TV’s last reported languages
where available, including subtitles off. If the receiver disconnects before
confirming a selection, the phone restores its outgoing choices. Long track
lists scroll, and disconnecting closes any open casting panel.
Closing the player stops the TV too. If the TV refuses the film, the phone
says so and plays on.

While the TV plays, the playback session keeps heartbeating (the film counts
as the phone's one stream: the TV's licence request carries the phone's
`device_id` and `playback_session_id`), beats keep counting played, paused and
stalled time, `onPlaybackEvent` reports the TV's states, and watch progress is
recorded. The cast clock holds its position during buffering and while a seek
awaits the next receiver status.

**Films need the EYZFlow Cast receiver** (`cast-receiver/`): Google's standard
receiver cannot add the DRM `access-token` to licence requests. EYZFlow hosts
it at `https://stream.eyzflow.com/cast/index.html` as app id `A534F914`, which
the player uses when neither `castReceiverAppId` nor the config's
`cast.receiverAppId` names another receiver. See
[cast-receiver/README.md](cast-receiver/README.md).

**AirPlay** is the iPhone's own: Apple's player controls show the AirPlay
button, and FairPlay keys for the Apple TV are requested by the phone.

Casting uses the Chromecast client in our copy of the native player (CASTV2
over the local network, no Google Cast SDK). Turn it off with
`enableCast: false`, or with `features.chromecast: false` in a player config.

### Ads

On Android, Android TV, iOS and Tizen the player plays ads from the player config:
`features.ads` on **and** a non-empty `ads.adTagUrl` (a VAST or VMAP tag).
Otherwise no ad request is made at all.

For a storefront viewer (`drmAuthorization` and `storefrontId`) the plan
decides too: the playback session, answered before the player loads, says
whether the plan plays ads for the title (`ads`: true when the plan requires
ads or the product is AVOD or FAST). `ads: false` plays no ads at all, no
pre-roll and no mid-rolls at the markers. When the session says nothing (no
session, an older backend, a failed request), the config decides as above.
The session's `ad_targeting` (e.g. `plan=basic-ads`, `access=svod`) is added
to the tag's `cust_params`; a key the tag already sets there keeps the tag's
value. A plan with ads cannot turn on ads the config has off.

On Android, Android TV and iOS ads play through Google IMA
(`interactive_media_ads`), which shows the ad, its countdown, the skip button
when the ad allows one, and the click-through. There is no IMA for Tizen, so
there the player reads the tag itself and plays the ads in AVPlay:

- VAST 2–4 inline and wrapper ads (up to 5 wrappers in a row), ad pods in
  their sequence, and a VMAP's breaks (`start`, `end`, a time or a
  percentage). Linear ads only: companion, overlay and VPAID creatives are
  skipped. Of an ad's media files it plays an MP4 (the tallest up to 1080p),
  else HLS.
- The impression, `start`, quartile, `complete`, `skip` and `progress`
  tracking URLs, and the error URLs with `[ERRORCODE]` (e.g. 303 no ad, 402
  media timeout, 403 no media a TV plays, 405 media failed).
- On screen: "Ad 1 of 2 · 0:12" over the ad and, for an ad with a
  `skipoffset`, "Skip in 3" and then a Skip button that takes the remote's
  focus, so OK skips. Back leaves the player as from the controls. No
  click-through on a TV.
- An ad that does not start within 10 s, stalls for 10 s or fails is
  reported and the next one plays.

When ads play follows the ad break markers on the stream (dashboard: Stream →
Signals → Ad break), which the backend writes into the manifests as SCTE-35.
The player reads them from the HLS playlist it loads (`EXT-X-DATERANGE`), the
same rules as the web player:

- **Stream with markers: the markers win.** A marker at the start is a
  pre-roll; every other marker is a mid-roll, requested from the tag when
  playback reaches it, and played once. A marker passed by seeking (or by
  resuming further on) does not play. A VMAP tag's own schedule is dropped
  after each break: at a marker only its pre-roll plays, so a VMAP without one
  gives no ad there. **Streams with markers need a VAST tag.**
- **Stream without markers: the tag decides.** It is requested once before the
  content starts: a VAST gives a pre-roll, a VMAP its own pre-roll, mid-rolls
  and post-roll.
- Android: the pre-roll plays before the film's player loads, and during a
  mid-roll the film's player lets go of its video decoder (it reloads at the
  same position afterwards). TVs often have one hardware decoder, and while
  the film holds it the ad shows no picture, only IMA's countdown. iOS loads
  the film while the pre-roll plays.
- Tizen: the pre-roll plays before the film's player is created, and for a
  mid-roll or post-roll the film's player is paused and deactivated (its
  video decoder freed, PlusPlayer `Deactivate`) before the ad's own player
  starts, and activated again after the break.
- At a break the content waits until the ad starts, or until it turns out
  there is none (empty or failed tag, ad blocker, no answer within 12 s):
  then it plays on, with no error.
- During an ad the player's controls are hidden and out of reach (on Android
  TV the remote cannot focus or seek them), the iOS Cast button is hidden, and
  playback analytics leave the ad time out: no played, paused or startup time.
  `onPlaybackEvent` reports `PlaybackAdBreakStarted` and
  `PlaybackAdBreakEnded` around it.
- No ads start while the video plays on AirPlay or a Chromecast. When casting
  hands playback back, the pre-roll and the breaks already played do not play
  again.
- **Countdown before a mid-roll** (`features.adCountdown`, on when missing):
  a small corner notice, "Ad in 5" … "Ad in 1", for the last seconds before a
  mid-roll: `ads.countdownSeconds` long (whole seconds, 1–30; missing or not a
  number means 5, others are rounded and clamped), in the player's language (en, de, fr, nl; English otherwise). It
  counts down to the stream's markers, else to a VMAP's mid-roll cue points
  (never a pre-roll or post-roll). A marker passed by seeking counts down
  again when playback nears it later; a VMAP cue point played through does
  not after a rewind. It hides while paused, buffering or seeking, during an
  ad, on AirPlay, and once the viewer seeks past the break. It takes no touch
  or focus; on Android TV it stays up while the overlay is hidden.
  `false` turns it off; an inline `config` change to either field applies
  without reloading the stream.

Host setup for ads: see step 7 under [Host setup](#host-setup). The example app
has an **Ad tag URL** field to try a tag without a config (Google's sample
tags: <https://developers.google.com/interactive-media-ads/docs/sdks/html5/client-side/tags>).

### Player configs

`configId` loads a player config from the dashboard (Player → Configs) with
`GET {api}/v1/player-configs/{configId}`, as the web player does. The endpoint
is public (no auth) and the backend caches it for 60 s; the player keeps each
loaded config in memory for the life of the app. It is loaded before the key
check and playback start, and the player waits at most 5 s for it: an
unknown id, an error or no network plays with the player's defaults and shows
nothing to the viewer.

`config: PlayerConfigOverride(…)` is the web player's inline `config` prop:
what it gives wins over the remote config. Theme and features merge field by
field, `cast` and `ads` replace the remote ones, `drm.parameters` merge.
`drmParameters`, `storefrontId` and `castReceiverAppId` given in code win over
the config's.

What each field does on each app route (phones are the native controls on
Android and iOS; Android TV and Tizen use the player's own TV overlay):

| Field | Phones | Android TV | Tizen |
|---|---|---|---|
| `theme.accentColor` | – | focused control, seek bar and knob, playing track row | same |
| `theme.textColor` | skip button text | title, times, icons, track rows, skip button fill | same |
| `theme.backgroundColor` | – | audio/subtitle panel, thumbnail card, skip button text | same |
| `theme.controlsBarColor` | skip button | shade behind the controls | same |
| `theme.borderRadius` (px) | skip button | track rows, skip button | same |
| `features.controls` | – (the native controls hold Close) | false: no overlay; Back closes, OK plays/pauses, left/right and media keys skip | same |
| `features.autoHideControls` | – | false: the overlay stays up | same |
| `features.captions` | – (the native menu offers subtitles) | false: no subtitles, none offered | same |
| `features.loop` | yes | yes | – (AVPlay's player cannot loop) |
| `features.chromecast` | false: no Cast button | (TVs never cast) | (TVs never cast) |
| `features.airplay` | iOS: false keeps the video off AirPlay | – | – |
| `features.pip` | Android: false turns picture-in-picture off (iOS has none) | (off on TV) | – |
| `cast.receiverAppId` | the receiver films cast to, when `castReceiverAppId` is not set | – | – |
| `features.ads`, `ads.adTagUrl` | ads through Google IMA, see [Ads](#ads) | same | ads played by the player itself, see [Ads](#ads) |
| `features.adCountdown` | false: no "Ad in 5" notice before a mid-roll | same | same |
| `ads.countdownSeconds` | the notice's length, 1–30 s (default 5) | same | same |
| `features.skipButtons` | false: no "Skip intro / recap / credits" button (the signal events still come) | same | same |
| `skipButtonTypes.*` | `intro`, `recap`, `openingCredits`, `closingCredits`: which signals get a skip button (default: all but closing credits) | same | same |
| `features.endScreen`, `endScreen.*` | false: no end screen; `autoplaySeconds` (0–30), `showAt` (`credits`/`end`), `shrinkVideo`, `secondsBeforeEnd` (0–120, without closing credits) tune it | same | same |
| `features.recap` | false: no recap (on when missing), see [Recap](#recap) | same | same |
| `features.recapVideo` | true: each slide plays its moment of the film (off when missing) | same | – (stills) |
| `features.recapSound` | true: the moments play with sound at 30% unless the viewer turned it off (off when missing) | same | – |
| `drm.parameters` | into the DRM `access-token`; `storefront_id` also opens the playback session | same | same |
| `startBitrate` | the starting quality in bit/s, see [Starting quality](#starting-quality) | same | same |
| `watchProgress.completedPercent` | from this share of the film on (50–100, default 95; 100: only the end) its watch progress is saved as completed | same | same |

Not honoured anywhere in the apps:

- `features.autoPlay`: the app player opens on the viewer's Watch tap and
  always starts.
- `features.muted`: no app route has an unmute control (Media3's controls,
  the TV overlay), so a muted film would stay silent.
- `features.qualitySelector`: the app players have no quality menu.
- `cast.androidReceiverCompatible`, `cast.autoJoinPolicy`: options of the
  web Cast SDK.
- `isProtected`: the source type decides (`EYZFlowFilm` plays with DRM).

Without a config (or when it cannot be loaded) the TV overlay keeps its own
white-on-black look; the dashboard's default purple applies only when a
config is loaded or an inline `theme` is given. The backend stores no `drm`
section today, so `drm.parameters` (and a storefront in it) come only from an
inline config.

`PlayerConfigClient`, `PlayerConfig` and `mergePlayerConfig` are exported for
hosts that want the config themselves (`lib/src/core/player_config.dart`).

### Headless

The pieces are exported for hosts that drive playback themselves:
`PlayerLicenseClient` / `PlayerLicenseSession`, `PlaybackSessionClient`,
`buildAccessToken`, `BeatCollector` / `BeatTransport` / `HttpBeatSender`,
`PlaybackEventAdapter` and `PlaybackCoordinator`. The code under
`lib/src/core` imports no Flutter.

## Backdrop

`EYZFlowBackdropController` plays a stream inline behind a page: a trailer
behind a title page, or a looping clip behind a welcome screen. It has no
controls, takes no touch, focus or remote input, and records no playback
session, analytics, watch progress or royalties. The player key is still
checked when you pass one; a refused key ends in `failed`, and a check that
could not be made plays on.

```dart
final backdrop = EYZFlowBackdropController(
  streamId: trailerStreamId,
  playerKey: 'pk_…',
  configId: 'cfg_…', // a config with controls, ads and Cast off
  muted: true,
  loop: false,
)..start();

// Behind your page, over its artwork:
EYZFlowBackdropView(controller: backdrop);

backdrop.pause();          // e.g. scrolled away
backdrop.play();
backdrop.setMuted(false);  // your page's sound button
await backdrop.close();    // leaving the page
```

A clip that is not an EYZFlow stream (an MP4 or another HLS host) plays
through `EYZFlowBackdropController.url(uri, loop: true)`, with no key check.

Pass `startBitrate` (bits per second, e.g. `20000000`) to open at the top
quality instead of blurry, as on the full player (see Starting quality). On
iOS, add `keepStartQuality: true` so AVPlayer cannot drop to the lowest
quality before its first frame; a backdrop that stands still for 3 seconds
then plays on from the full playlist. The backdrop does not read the player
config, so set both here.

`status` is `starting`, `playing`, `paused`, `ended` or `failed`; keep your
artwork until it plays. The view stays transparent until then and fades in.

- **Android and iOS** use a bare native player with no picture-in-picture, no
  media session and no route of its own. The view crops the video to fill its
  box. On Android a muted player takes no audio focus, so another app's music
  keeps playing; unmuting asks for focus.
- **Tizen** uses AVPlay. The picture is a hardware plane, so it keeps the
  video's shape inside the box and does not fade. Only one AVPlay player runs
  at a time: await `close()` before opening the full player. AVPlay cannot
  loop, so a `loop` backdrop ends there like any other. AVPlay takes a volume
  only once playing, so a muted backdrop is muted right after it starts.

Tests can pass a fake `EYZFlowBackdropVideo` through the `video` parameter.

## Highlight only

The highlight is a stream's most catchy part, marked in the dashboard
(Stream → Signals) and carried in the stream's manifest like the intro and
credits. `playback: EYZFlowPlayback.highlight` plays only that part, e.g. as a
preview:

```dart
EYZFlowPlayer(
  streamId: streamId,
  title: title,
  sourceType: EYZFlowTrailer(streamId), // or EYZFlowFilm(catalogueId)
  playerKey: 'pk_…',
  playback: EYZFlowPlayback.highlight,
  onHighlightEnd: () => showFullFilmButton(),
)
```

- The player reads the stream's manifest before playback starts. With a
  highlight there, it starts at the highlight's start (or at
  `progressSeconds` when that is already inside it), and the seek bar covers
  only the highlight: 0:00 to its length.
- At the highlight's end playback pauses and `onHighlightEnd` fires; Play
  starts the highlight again. With the config's `features.loop` it starts
  again by itself (also on Tizen, whose player cannot loop a whole film).
  Playback that ends up before the highlight (a seek from outside the
  player's controls) goes back to its start.
- It starts muted; `highlightMuted: false` starts it with sound. On phones and
  tablets the viewer turns the sound on with the speaker button, which stays
  up while muted. On TV a "Turn sound on" pill sits where the Recap button
  would (OK turns the sound on while the controls are hidden; a button in the
  controls' bottom row does the same), and the remote's volume up or mute key
  turns it on too, on TVs that pass those keys to the app.
- No ads, skip buttons, recap, end screen, Up next, episode controls,
  Chromecast or AirPlay, and no watch progress or watched seconds
  (royalties) are saved. Beats still go to analytics.
- `onPlaybackEvent`, `onSignal` and the other callbacks report positions in
  the film, not on the highlight's seek bar. The highlight itself is never
  a signal: `onSignal` never gets it and it has no skip button. An intro
  inside the highlight is still reported, without a button.
- **Phones and tablets** show the highlight's own controls instead of the
  native ones (Media3, AVKit): play / pause, the seek bar over the highlight
  and the sound button, with the player's Close button. No subtitles menu,
  picture-in-picture or AirPlay there. **TV** (Android TV and Tizen) keeps
  its controls overlay, whose seek bar, skips and thumbnails cover the
  highlight.
- A stream without a highlight, or whose manifest cannot be read, plays like
  any other: with sound, ads, skip buttons and saved progress. So does a film
  the end screen or the episode controls picked.
- Changing `playback` on a mounted player reloads the stream from its start
  position. `highlightMuted` is read when the stream loads; `onHighlightEnd`
  is the widget's current one.

`VideoplayerFeatureView` takes the same through
`PlayerOptions.highlight` (`PlayerHighlight(signal, muted:, onEnd:)`), for
hosts that read the manifest themselves.

## End screen

Pass the films; the player shows them Netflix-style at the closing credits
(the video shrinks into a corner) or after the film, counts down to the next
stream and plays a picked one in place:

```dart
EYZFlowPlayer(
  streamId: episode.streamId,
  title: episode.title,
  endScreen: EYZFlowEndScreen(
    nextUp: EYZFlowEndScreenItem(streamId: next.streamId, title: next.title, poster: next.poster),
    items: [
      for (final f in similar)
        EYZFlowEndScreenItem(streamId: f.streamId, title: f.title, poster: f.poster, duration: f.length),
    ],
    onSelect: (selection) => router.replaceWatch(selection.item.streamId),
  ),
)
```

`onSelect` can call `preventDefault()` to handle the pick itself.
`itemBuilder` draws a film your way, `title` renames the row, and the
config's theme styles it. On TV it takes the remote's focus. For a layout of
your own, `overlayBuilder` is asked at each signal and after the end, and
wins when it returns a widget. See [doc/player.md](doc/player.md#end-screen-and-overlays).

## Episodes

On an episode, the player lets the viewer move through the series (EYF-557):

- **Next episode:** a button among the control bar's buttons (Media3's bottom
  bar on Android, under Cast and Recap on iOS, the TV bottom row). On TV,
  focusing it shows the next episode's card: "S1 E4", its title, picture and
  a line of its story.
- **Episodes:** a button that opens a panel over the right of the player
  while the film plays on: the seasons as tabs, each episode with its
  picture, number, length, the viewer's progress and its story, the one
  playing marked "Now playing". Tap an episode to play it; the close button,
  a tap beside it or Back closes it. On a TV remote, focus starts on the
  episode playing, Up and Down move through the list (Up from the first
  reaches the season tabs and the close button), Left and Right switch
  seasons on the tabs, OK plays, Back (Android TV) or Return (Tizen) closes.
- **Up next:** at the closing credits, the end screen offers the next episode
  with its countdown when the app passes no `endScreen.nextUp` (the end
  screen's other settings and the config apply). The last episode has none.
- **Where the episodes come from:** on a film (`EYZFlowFilm(catalogueId)`,
  the episode's catalogue entry) with a storefront (`storefrontId`, or the
  config's `drm.parameters.storefront_id`), the player reads the episode's
  series from the content API (`catalogues/:id`), then all its episodes
  (`catalogues/:series/hierarchy?content_type=3`): each one's full film,
  picture, text in `preferredSubtitleLanguage` / `preferredAudioLanguage` /
  `language`, length, and with the viewer's `drmAuthorization` their watch
  progress (a token the storefront does not know is dropped and the list
  read without it). Titles like "Ballroom - S01E03" lose the series title
  and the code, so the player shows "S1 E3" and "Episode 3". Or pass
  `episodes:` yourself (`loadEYZFlowSeriesEpisodes` builds the list the same
  way); `showEpisodes: false` turns it all off. A trailer, a film, or a
  player without a storefront shows nothing.
- **Switching:** the picked episode plays in place, from the viewer's saved
  position (from the start when finished, barely started or in its last
  30 s), as if the app had passed its stream, catalogue entry and offer:
  watch progress and royalties go to it, and its season recap ("Previously")
  is offered. `onEpisodeChange` hears it first with its `source` (`next`,
  `panel`, `upNext`): update your route there, or call `preventDefault()`
  and handle it yourself (e.g. an episode the viewer still has to buy). When
  you then pass another `streamId`, yours wins.
- Texts in en, de, fr and nl.

```dart
EYZFlowPlayer(
  streamId: episode.streamId,
  title: episode.title,
  sourceType: EYZFlowFilm(episode.catalogueId),
  storefrontId: storefrontId,
  drmAuthorization: 'Bearer $accessToken',
  onEpisodeChange: (change) {
    if (!viewerOwns(change.episode)) {
      change.preventDefault();
      router.showOffer(change.episode.catalogueId);
    }
  },
)
```

## Recap

A recap catches the viewer up on the film so far: a slideshow of stills, each
with a title and a few lines, made in the dashboard (Stream → AI Recaps). The
player finds it by itself at `{streamId}/recaps/index.json` on the stream CDN
and offers it with a Recap icon among the control bar's buttons: in Media3's
bottom bar on Android, under the Cast button over AVKit's controls on iOS, in
the bottom row beside audio and subtitles on TV. Right after a resume, or at
the start of an episode, a Recap button also shows over the video for a short
while, shaped like the Skip intro button.

```dart
EYZFlowPlayer(
  streamId: film.streamId,
  title: film.title,
  progressSeconds: progress.seconds,
  lastWatchedAt: progress.lastWatchedAt, // "Catch up" after 3+ days
  seasonRecap: episode.seasonRecapUrl,    // content API full_film.season_recaps, viewer's language
  recapVideo: true,                       // else the config's features.recapVideo
  onRecapOpen: (recap) => log('recap ${recap.language}, ${recap.slides} slides'),
  onRecapClose: () => log('recap closed'),
)
```

- **When:** only where it helps, and never spoiling:

  | Moment | Control bar icon | Button over the video |
  | --- | --- | --- |
  | Film not started, or less than 5 minutes in | No | No |
  | 5 minutes in, with at least 2 slides up to there | Yes | No |
  | Resuming there (`progressSeconds` > 0), first 20 seconds | Yes | Yes ("Recap") |
  | Resuming 3 or more days after `lastWatchedAt`, first 20 seconds | Yes | Yes, prominently ("Catch up") |
  | Start of an episode with a `seasonRecap` (first 5 minutes) | Yes ("Previously") | First 20 seconds, prominently |
  | Film finished (the end, the end screen) | No | No |
  | No recap, during an ad, while casting, under the app's overlay | No | No |
  | A skip button showing | Yes | No |

  On TV the button over the video holds the remote's focus while the controls
  are hidden, so OK opens the recap (the skip button wins when both apply).
- **Length:** the slides about what the viewer has already seen, at most 12.
  With more, every slide from the last 15 minutes stays and the rest are the
  earlier slides that matter most (`&p=`), in film order.
- **Showing it:** it pauses the film and plays the slides over it as a photo
  stack: each photo lands from the side the slideshow travels, drifts, and
  moves back in the stack when the next one lands; a blurred glow of the
  picture tints the background, the title and text sit bottom left, progress
  segments run on top, no slide numbers. Each slide moves on after its cue
  length. Back, play/pause, Next and "Continue watching" sit at the bottom,
  close in the header; closing plays the film on.
- **Remote and keyboard** (Android TV, Tizen, a keyboard): the recap opens
  with no button focused, so the arrows step straight away.

  | Key | On the slideshow | In the button row |
  | --- | --- | --- |
  | Left / Right | previous / next slide | moves between the buttons |
  | OK / Enter | pause / resume | presses the button |
  | Down | into the button row | – |
  | Up | – | back to stepping |
  | Back (Android TV), Return (Tizen), Esc | closes the recap, the film plays on | back to stepping |
  | Play/Pause, Fast-forward, Rewind | pause / resume, next, previous | same |

  On Tizen, Return arrives as Esc and Samsung's Play/Pause, Fast-forward and
  Rewind keys as the media keys (flutter-tizen's key map); Android TV sends
  Back both as a key and as a route pop, and one press counts once. With the platform's reduced motion (Android's "Remove
  animations", iOS's Reduce Motion) nothing moves.
- **Video (Android, iOS, Android TV):** `recapVideo` (or
  `features.recapVideo`, off by default) plays each slide's moment of the film
  on its photo instead of the still: from the main stream on the film's own
  player, starting at the slide's `#t`, for the slide's length plus a second,
  never within a second of the viewer's position. The still shows first and
  gives way once a frame of the moment plays. The surface is moved onto the
  photo, not transformed (platform views do not follow transforms), so the
  front photo rests untilted under it. Quality is capped at 720p meanwhile;
  closing puts the film back where the viewer was, with its volume. The
  moments play in `preferredAudioLanguage` when the stream has it, and the
  viewer's own audio comes back when the recap closes. While a
  moment plays nothing counts as watching: no watch progress, beats,
  royalty seconds, signals, `onPlaybackEvent` or ad breaks. Stills stay for a
  slide without its own `#t`, a stream with ads, reduced motion and Tizen. The next moment is not preloaded: Media3 and AVPlayer
  buffer only around the playhead and keep no cache another request could
  warm, so the still covers the seek.
  - **Sound:** off unless `recapSound` (or `features.recapSound`) says
    otherwise. When on, the film plays at 30% under the text, fading in over
    0.6 s when a moment appears and out over its last 0.6 s. A speaker button
    in the recap's header toggles it; the viewer's choice is kept on the
    device (`SharedPreferences`, `eyzflow-recap-sound`) and wins over the
    default.
  - **Season recap (Android phones and tablets):** a season recap's
    slide that names its episode (`#t=252.5&s=<stream id>`, written by the
    backend since EYF-542) plays that episode's moment on its photo, from a
    second, muted native player that loads the episode's stream: its licence
    is asked with the film's DRM access token (the viewer's authorization) at
    that episode's licence servers, at most 720p, with no playback session,
    analytics, watch progress or royalties. The film stays paused at the
    viewer's position. A slide whose episode does not play (no licence for
    this viewer, an error, no frame within 5 s) keeps its still and the recap
    goes on. Android TV and Tizen keep stills: TVs often have one secure
    decoder, which the paused film holds, and AVPlay has one video plane.
    iOS keeps stills too until a second AVPlayer with FairPlay has been
    tried on a device.
    Season recaps written before EYF-542 name no episode and show stills.
- **Language:** the viewer's remembered subtitle choice in the player, then
  `preferredSubtitleLanguage`, then `preferredAudioLanguage`, then the
  player's `language`, then the device's
  languages, else the first one listed. The recap's buttons follow the
  recap's own language (en, de, fr, nl).
- **None:** a stream without a recap (a 404, anything that cannot be read)
  shows no button and logs nothing. `recap: false` or `features.recap: false`
  turn it off; `recapUrl` reads that VTT instead of the stream's own.
- **Format:** WebVTT whose cue times are the slideshow's clock. Line 1 of a
  cue is the image path relative to the VTT, with `#t=<seconds>` for the film
  moment (a slide without one goes with the slide before it) and optionally
  `&p=<1-3>` for how much it matters and, in a season recap, `&s=<stream id>`
  for the episode the moment is in; line 2 the title; the rest the text. It
  is read on its own and never given to the player, so subtitles are not
  affected.

### A Recap button on your film page

`findEYZFlowRecapOffer` says whether the film's recap is worth offering
before playback, by the same rules (5 minutes in with at least 2 slides,
prominently 3 or more days after the last watch, never for a finished film).
It fetches nothing under 5 minutes. The button opens the player with
`openRecapOnStart: true`: the recap opens as soon as the film stands at its
start position, and closing it plays on.

```dart
final offer = await findEYZFlowRecapOffer(
  streamId: film.streamId,
  position: progress.seconds,
  completed: progress.completed,
  lastWatchedAt: progress.lastWatchedAt,
  languages: [appLanguage],
);
// null: no button. offer.prominent: "Catch up".
```

`loadEYZFlowRecap` (the loader), `parseRecapVtt`, `condenseRecapSlides`,
`recapOffer` and the other rules are exported too (`lib/src/recap/`).

## Layout

```
lib/eyzflow_player.dart      the public API
lib/src/videoplayer_feature.dart, bloc/, player/, l10n/
                             the player
lib/src/core/                key check, sessions, access token, beats, player
                             configs (pure Dart)
lib/src/flutter/             EYZFlowPlayer, the coordinator, the error screen
lib/src/native/, android/, ios/
                             the native player for Android and iOS, based on
                             better_native_video_player (MIT, see
                             THIRD_PARTY_LICENSE_better_native_video_player)
doc/player.md                how the player works
example/                     loader app
```

The package has no dependency on any EYZFlow app code: the app passes in what
it owns (the viewer's token, the storefront, and optionally its own watch
progress store).

### Watch progress

The player saves the viewer's place in a film for "Continue watching" itself:
every 10 seconds while it plays, at once on a pause, when playback stops, and
as completed at the end. With an `EYZFlowFilm` source (its catalogue id),
`drmAuthorization` and a storefront (`storefrontId`, else the config's
`drm.parameters.storefront_id`), it sends them to the EYZFlow watch history:

```
PUT /v1/content/storefront/{storefrontId}/watch-history
Authorization: <drmAuthorization>
{"catalogue_id": "…", "progress_seconds": 612, "completed": false, "offer_id": "…"}
```

`progress_seconds` is whole seconds; `offer_id` goes along when the app passes
`offerId`. Without the viewer's authorization or a storefront nothing is sent.
Trailers save nothing, and neither does a film the end screen picked unless
its item names the film's catalogue id (`sourceType: EYZFlowFilm(…)`).

A save counts as completed once the position reaches the config's
`watchProgress.completedPercent` of the film (50–100, default 95; 100 means
only the end itself), and always when the film plays to its end. Nothing is
saved until playback reaches the start position, so a resume never writes 0
over the viewer's place. A film opened and closed straight away saves nothing:
the first save is never one at 0 seconds that is not completed, so it does not
show in "Continue watching".

An app that keeps its own watch history passes a `WatchProgressStore`, which
replaces the EYZFlow watch history:

```dart
final class MyWatchHistory implements WatchProgressStore {
  @override
  Future<void> save({
    required String catalogueId,
    required double progressSeconds,
    required bool completed,
  }) => api.saveProgress(catalogueId, progressSeconds, completed);
}

EYZFlowPlayer(…, watchProgressStore: MyWatchHistory());
```

`saveWatchProgress: false` saves nothing at all, to either store. An app that
saved progress itself through the EYZFlow API before should drop that code, or
pass `saveWatchProgress: false`, so it is not saved twice.
`EYZFlowWatchHistoryStore` is exported for hosts that drive
`VideoplayerFeatureView` themselves.

A failed save is logged and never interrupts playback.

### Royalties

Licensor royalties are counted from the seconds viewers watch. With
`offerId` (the film or episode played), `drmAuthorization` and a storefront,
the player reports them itself to
`POST /v1/content/storefront/{storefrontId}/playback-events`: every 30
seconds while the film plays, at once on a pause, at the end and when the app
goes to the background, and a last time when the player closes. Only time
spent playing the film counts: not ads, pauses, seeks or stalls. Each report
carries the seconds since the previous one (at most 120) and one session id
per playback; seconds a report could not deliver go with the next one. The
film's catalogue id goes with it.

Trailers, and a film the end screen picked, report nothing. It works with or
without a player key and analytics, on every platform (Tizen included). An
app that sends these events itself should stop once it passes `offerId`, or
the seconds are counted twice. `usageSender` replaces the upload, e.g. to log
reports in a test app.

## Host setup

1. Optionally set the player's language (`EYZFlowPlayer(language:)`, or
   `setEYZFlowPlayerLanguage` before building a `VideoplayerFeatureView`);
   without it the device's language is used when the player has it.
2. Pass `isTv`. The package does not detect the form factor. On Android it
   picks the D-pad overlay and the `androidtv` platform; Tizen always plays
   through AVPlay.
3. Android: forward the activity lifecycle and picture-in-picture callbacks to
   `com.eyzflow.player.playback.AndroidPlaybackHost` (see
   `example/android/.../MainActivity.kt`). The native player only plays while the host reports the activity
   visible. `minSdk` 25 and the `INTERNET` permission; a leanback launcher
   entry for Android TV.
4. Tizen: the `internet` and `drmplay` privileges in `tizen-manifest.xml`, and
   a partner-signed certificate for DRM. Add `shared_preferences_tizen` and
   `package_info_plus_tizen` (or pass `deviceIdStore` and `appId`); without
   them the device id lasts for the process only, so the device limit counts
   the TV again after each restart.
5. iOS: deployment target 15.0, and for finding Chromecasts these Info.plist
   keys (iOS asks the viewer for local network access on the first scan):

   ```xml
   <key>NSLocalNetworkUsageDescription</key>
   <string>Finds Chromecast devices on your Wi-Fi so you can watch on your TV.</string>
   <key>NSBonjourServices</key>
   <array><string>_googlecast._tcp</string></array>
   ```

   Android needs nothing extra: the multicast permission comes with the
   package.
6. Player key from an app: add each app to the key's "Allowed apps"
   as platform plus package name; matching is exact, so the Android TV build
   needs its own `androidtv` entry next to `android`.
7. Ads (Google IMA): Android apps need core library desugaring, as in
   `example/android/app/build.gradle.kts` (the `ACCESS_NETWORK_STATE`
   permission IMA wants comes with the package):

   ```kotlin
   android {
       compileOptions { isCoreLibraryDesugaringEnabled = true }
   }
   dependencies {
       coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
   }
   ```

   Without it the Android build fails, whether ads are used or not. iOS needs
   nothing extra.

`endpoints` moves the key check, sessions and beats (for a dev backend). Stream
and DRM licence URLs come from `EYZFlowSource` and stay on production, so a dev
session id would not match the production licence gate.

## Known limits (v1)

- No bitrate, quality switch or dropped frame figures: the native players do
  not report them yet. Beats send `null` and 0.
- The position between state changes is estimated (last reported position plus
  time played), because the players report a position only with each event.
- The player token in the DRM header is the one from the start of playback:
  the native players take headers once. VOD licences are requested at start.
- Track changes made in the phone's native controls are not reported.
- Player configs: the fields and routes marked "–" in
  [Player configs](#player-configs) are not honoured, and nothing re-reads a
  config while a film plays. The theme and the AirPlay switch are not tried on
  a device yet.
- Casting: subtitles and audio tracks cannot be switched from the phone while
  the TV plays (the TV plays the default tracks), and a phone that leaves the
  Wi-Fi loses control of the TV. Not tested on a real Chromecast yet.
- FairPlay (iPhone, AirPlay) was rewritten to Apple's standard flow and is not
  tested on a device yet.
- Limit and key messages are English only.
- Ads: tried with Google's sample VAST and VMAP tags on an iPhone (pre-roll,
  mid-roll, post-roll) and a Philips Android TV (pre-roll, mid-roll); not on
  an Android phone, and not with ad break markers (no stream had any yet).
  After an Android mid-roll the film rebuffers for a few seconds. On Android
  TV the skip button may not be reachable with the remote (IMA's own view;
  the plugin has no TV focus handling); the sample ads were not skippable.
  There is no "ad in 5 s" notice before a mid-roll. The marker's planned pod length is not sent to the ad server: the
  tag decides the pod. Companion and overlay (non-linear) ads are not handled.
  While a VMAP on a stream without markers waits for its next break, IMA's
  container stays over the content (it lets touches through).
- Ads on Tizen: covered by tests only, not tried on a Samsung TV yet. Whether
  every model hands the decoder to the ad's player after the film's player is
  deactivated, and gets it back, is the thing to check on hardware; a model
  that refuses fails the ad (reported with 405) and resumes the film.

## Develop

Needs Flutter ≥ 3.41.9.

```sh
flutter pub get
flutter analyze
flutter test

cd example
flutter run                     # Android phone/tablet, Android TV, iOS
flutter-tizen run -d <device>   # Samsung TV
```

After editing an ARB file in `lib/src/l10n`, run `flutter gen-l10n` and commit
`lib/src/l10n/generated`.

The example app plays a stream with a bearer token, storefront and optional
player key, and logs every playback event, beat, limit and refusal.

## Licence

MIT, see `LICENSE`. The native player for Android and iOS (`lib/src/native`,
`android/`, `ios/`) is based on
[better_native_video_player](https://pub.dev/packages/better_native_video_player),
also MIT: `THIRD_PARTY_LICENSE_better_native_video_player`.
