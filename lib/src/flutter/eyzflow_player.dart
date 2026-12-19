import 'dart:async';

import '../core/source.dart';
import '../core/usage_reporter.dart';
import '../end_screen/end_screen.dart';
import '../episodes/episodes.dart';
import '../episodes/episodes_scope.dart';
import '../player/playback_event.dart';
import '../player/player_log.dart';
import '../player/playback_target.dart';
import '../player/watch_progress_recorder.dart';
import '../core/watch_history_store.dart';
import '../recap/recap.dart';
import '../recap/recap_controller.dart';
import '../recap/recap_rules.dart';
import '../videoplayer_feature.dart';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../ads/ad_tag.dart';
import '../cast/cast_backend.dart';
import '../cast/cast_controller.dart';
import '../cast/cast_media.dart';
import '../cast/cast_picker.dart';
import '../cast/cast_track_scope.dart';
import '../player/hls_renditions.dart';
import '../player/player_policy.dart';
import '../player/subtitle_preference_store.dart';
import '../cast/casting_view.dart';
import '../core/analytics/transport.dart';
import '../core/api.dart';
import '../core/device_id.dart';
import '../core/playback_session.dart';
import '../core/player_config.dart';
import '../core/player_license.dart';
import '../l10n/player_language.dart';
import '../l10n/language_names.dart';
import '../l10n/streaming_l10n.dart';
import '../player/player_options.dart';
import '../signals/highlight.dart';
import '../signals/stream_signals.dart';
import 'device_context.dart';
import 'error_view.dart';
import 'playback_coordinator.dart';

typedef EYZFlowPlayerErrorBuilder =
    Widget Function(
      BuildContext context,
      EYZFlowPlayerFailure failure,
      VoidCallback close,
    );

/// The EYZFlow player for Flutter apps: the
/// [VideoplayerFeatureView], with the web player's player key check,
/// stream and device limits, and playback quality analytics around it.
///
/// Fullscreen, like the view it wraps: push it as a route.
///
/// ```dart
/// Navigator.of(context).push(MaterialPageRoute<void>(
///   fullscreenDialog: true,
///   builder: (_) => EYZFlowPlayer(
///     streamId: streamId,
///     title: title,
///     sourceType: EYZFlowFilm(catalogueId),
///     drmAuthorization: 'Bearer $accessToken',
///     storefrontId: storefrontId,
///     playerKey: 'pk_…',
///     isTv: isTv,
///   ),
/// ));
/// ```
class EYZFlowPlayer extends StatefulWidget {
  const EYZFlowPlayer({
    super.key,
    required this.streamId,
    required this.title,
    this.description,
    this.poster,
    this.sourceType,
    this.progressSeconds,
    this.isTv = false,
    this.playerKey,
    this.configId,
    this.config,
    this.drmAuthorization,
    this.storefrontId,
    this.drmParameters = const {},
    this.offerId,
    this.deviceName,
    this.appId,
    this.analytics = true,
    this.watchProgressStore,
    this.saveWatchProgress = true,
    this.language,
    this.preferredAudioLanguage,
    this.preferredSubtitleLanguage,
    this.startBitrate,
    this.keepStartQuality,
    this.onLimitReached,
    this.onLicenseError,
    this.onError,
    this.onReady,
    this.onSignal,
    this.endScreen,
    this.overlayBuilder,
    this.onCloseRequested,
    this.onPlaybackEvent,
    this.errorBuilder,
    this.endpoints = const EYZFlowEndpoints(),
    this.httpClient,
    this.deviceIdStore,
    this.beatSender,
    this.usageSender,
    this.playerBuilder,
    this.castReceiverAppId,
    this.enableCast = true,
    this.castBackend,
    this.debugOperatingSystemOverride,
    this.recap = true,
    this.recapUrl,
    this.recapVideo,
    this.recapSound,
    this.lastWatchedAt,
    this.seasonRecap,
    this.openRecapOnStart = false,
    this.onRecapOpen,
    this.onRecapClose,
    this.episodes,
    this.showEpisodes = true,
    this.onEpisodeChange,
    this.playback = EYZFlowPlayback.full,
    this.highlightMuted = true,
    this.onHighlightEnd,
  });

  /// The stream's id (not the catalogue id).
  final String streamId;
  final String title;
  final String? description;
  final Uri? poster;

  /// [EYZFlowFilm] plays with DRM and a playback session;
  /// [EYZFlowTrailer] (or null) plays without either.
  final EYZFlowSourceType? sourceType;

  /// Where to resume, in seconds.
  final double? progressSeconds;

  /// Whether the host runs as a TV app. Selects the TV route and the
  /// `androidtv` platform.
  final bool isTv;

  /// `pk_…`, from the dashboard's Player → Keys. Without it there is no key
  /// check and no analytics. Each app must be on the key's allowed apps.
  final String? playerKey;

  /// A player config from the dashboard (Player → Configs), `cfg_…`. Loaded
  /// before playback starts (and kept in memory for the app's life); when it
  /// cannot be loaded the player plays with its defaults. Also sent with the
  /// player key check. What applies on which platform: see the README.
  final String? configId;

  /// Inline config, merged over the one [configId] loads: what is given here
  /// wins, as with the web player's `config` prop. Read when playback starts,
  /// except `features.adCountdown` and `ads.countdownSeconds`, which apply
  /// while playing.
  final PlayerConfigOverride? config;

  /// The viewer's `Authorization`, e.g. `Bearer <token>`. Needed for DRM and
  /// playback sessions.
  final String? drmAuthorization;

  /// The storefront the viewer watches on (else the config's
  /// `drm.parameters.storefront_id`). Opens a playback session, so the plan's
  /// stream and device limits apply.
  final String? storefrontId;

  /// Extra DRM access-token parameters, e.g. `{'source': 'internal'}`. Merged
  /// over the config's `drm.parameters`; these win.
  final Map<String, Object?> drmParameters;

  /// The offer (film or episode) [streamId] plays. With [drmAuthorization]
  /// and a storefront, the player reports the seconds the viewer watched for
  /// licensor royalties. Trailers, and a film the end screen picked, report
  /// nothing.
  final String? offerId;

  /// Shown in the viewer's device list, e.g. "Living room TV".
  final String? deviceName;

  /// The app's package name or bundle id for the key check. Read from the
  /// platform when null.
  final String? appId;

  /// False turns beats off even when the key has analytics on.
  final bool analytics;

  /// Where watch progress goes instead of the EYZFlow watch history, e.g. the
  /// app's own backend (films only). Null: with [drmAuthorization] and a
  /// storefront, the player saves to the EYZFlow watch history itself
  /// ([EYZFlowWatchHistoryStore]).
  final WatchProgressStore? watchProgressStore;

  /// False saves no watch progress at all: neither to the EYZFlow watch
  /// history nor to [watchProgressStore].
  final bool saveWatchProgress;

  /// The language of the player's own text (`en`, `de`, `fr`, `nl`), e.g.
  /// the storefront's. Null keeps [eyzflowPlayerLanguage]: the one set with
  /// [setEYZFlowPlayerLanguage], else the device's.
  final String? language;

  /// The audio language to start in when the stream has it (BCP 47, e.g.
  /// `de`; `de-DE`, `deu` and `ger` match too); otherwise the player's own
  /// pick. Recap moments play in it as well, and the viewer's audio comes
  /// back when the recap closes. Read when a stream loads; the viewer can
  /// still change the audio.
  final String? preferredAudioLanguage;

  /// Subtitles to show from the start when the stream has them in this
  /// language (BCP 47, e.g. `de`); otherwise the player's own pick. A choice
  /// the viewer made in the player before (remembered on the TV) wins. Also
  /// the recap's first language. Read when a stream loads.
  final String? preferredSubtitleLanguage;

  /// The bitrate playback starts at, in bits per second, e.g. `20000000` to
  /// start background and short videos at the top quality instead of
  /// blurry (Android, Android TV and iOS). Quality still adapts after the
  /// start. Wins over the config's `startBitrate`; null: the config's, else
  /// the native player's own start. Read when a stream loads.
  final int? startBitrate;

  /// With [startBitrate]: on iOS, also leaves the qualities below half of
  /// the start one out of the playlist, so AVPlayer cannot fall back to the
  /// lowest before it has measured the connection, which it otherwise does
  /// on all but fast connections. If playback stands still for 3 seconds,
  /// the player plays on from the full playlist at the same position. Off by
  /// default: on a slow connection the first seconds can stall before that
  /// happens. Suits short and background videos. Android needs none of it:
  /// ExoPlayer starts on [startBitrate] as it is. Wins over the config's
  /// `keepStartQuality`; null: the config's, else off.
  final bool? keepStartQuality;

  final ValueChanged<PlaybackLimitError>? onLimitReached;
  final ValueChanged<PlayerLicenseError>? onLicenseError;

  /// Every failure the viewer sees, as text.
  final ValueChanged<String>? onError;

  /// The player is initialized.
  final VoidCallback? onReady;

  /// Playback entered an intro, recap or credits signal marked on the stream
  /// (Stream → Signals), or left one (null). For example, offer the next
  /// episode when [StreamSignalType.closingCredits] starts. The same as the
  /// [PlaybackSignalStarted] and [PlaybackSignalEnded] events.
  final ValueChanged<StreamSignal?>? onSignal;

  /// The built-in end screen: "Up next" with a countdown and a row of films
  /// you pass, over the closing credits (the video shrunk into a corner) or
  /// after the film. A picked film plays in place, with its own key check,
  /// session and DRM; [EYZFlowEndScreen.onSelect] hears it and can prevent
  /// it. The config's `features.endScreen` and `endScreen` settings apply
  /// where it leaves them out.
  final EYZFlowEndScreen? endScreen;

  /// Your own UI over the player at a signal or after the end, e.g. similar
  /// films at the closing credits. It wins over [endScreen] when it returns a
  /// widget.
  final PlayerOverlayBuilder? overlayBuilder;

  /// Closing; [Navigator.pop] when null.
  final VoidCallback? onCloseRequested;

  /// Every playback event, for the host's own analytics.
  final PlaybackEventCallback? onPlaybackEvent;

  /// Replaces the built-in failure screen.
  final EYZFlowPlayerErrorBuilder? errorBuilder;

  /// Moves the key check, sessions and beats. Stream and DRM licence URLs come
  /// from [EYZFlowSource] and stay on production.
  final EYZFlowEndpoints endpoints;
  final http.Client? httpClient;
  final DeviceIdStore? deviceIdStore;

  /// Replaces the beat upload, e.g. to log beats in a test app.
  final BeatSender? beatSender;

  /// Replaces the royalty report upload, e.g. to log reports in a test app.
  final UsageSender? usageSender;

  /// Replaces the player surface, as [VideoplayerFeatureView.playerBuilder]
  /// does. A test seam.
  final VideoplayerFeaturePlayerBuilder? playerBuilder;

  /// The Cast receiver's app id from the Google Cast console, else the
  /// config's `cast.receiverAppId`, else the EYZFlow receiver
  /// ([defaultCastReceiverAppId], `cast-receiver/`), which adds the DRM access
  /// token so films cast as well as trailers.
  final String? castReceiverAppId;

  /// Offers Chromecast on Android and iOS phones and tablets when a Cast
  /// device is on the network. Never on TV. A config with
  /// `features.chromecast: false` turns it off too.
  final bool enableCast;

  /// Replaces the Chromecast client. A test seam.
  final CastBackend? castBackend;

  /// Forces the operating system (`android`, `ios`, `tizen`). A test seam;
  /// production reads the real platform.
  final String? debugOperatingSystemOverride;

  /// Recap: the story so far as a slideshow, from the stream's
  /// `recaps/index.json` on the stream CDN, in the viewer's language. False
  /// turns it off; so does the config's `features.recap: false`. A stream
  /// without a recap shows no button and logs nothing.
  final bool recap;

  /// The URL of a recap VTT to show instead of the stream's own.
  final Uri? recapUrl;

  /// The recap plays each slide's moment of the film on its photo instead of
  /// the still, from the main stream (Android and iOS). Overrides the
  /// config's `features.recapVideo` (default off). A season recap whose
  /// slides name their episodes (`&s=`) plays those episodes' moments on a
  /// second player on Android phones and tablets; elsewhere, and for older
  /// season recaps, a stream with ads, or a viewer who asked for reduced
  /// motion, the stills stay.
  final bool? recapVideo;

  /// With [recapVideo], whether the film's sound plays quietly under the
  /// moments when the viewer never chose: a speaker button in the recap
  /// toggles it, and the viewer's choice is remembered on the device.
  /// Overrides the config's `features.recapSound` (default off).
  final bool? recapSound;

  /// When the viewer last watched this film. A resume 3 or more days after it
  /// shows the Recap button prominently ("Catch up").
  final DateTime? lastWatchedAt;

  /// A recap of the episodes before (the URL of a recap VTT, e.g. the content
  /// API's `full_film.season_recaps` entry in the viewer's language), offered
  /// at the start of this episode as "Previously".
  final Uri? seasonRecap;

  /// Open the film's recap as soon as the film stands at its start position,
  /// e.g. after a Recap button on the app's film page
  /// ([findEYZFlowRecapOffer]). Only in the first seconds of playback; a
  /// stream without a recap just plays. Closing it plays on.
  final bool openRecapOnStart;

  /// The viewer opened the recap (the film pauses).
  final ValueChanged<RecapOpened>? onRecapOpen;

  /// The viewer closed the recap; the film plays on.
  final VoidCallback? onRecapClose;

  /// The series' episodes, for the Next episode button, the Episodes panel
  /// and the end screen's "Up next" (EYF-557). Null: on a film
  /// ([EYZFlowFilm]) with a storefront, the player finds them itself from
  /// the content API (the episode's series, then its episodes, with the
  /// viewer's watch progress when [drmAuthorization] is known).
  final List<EYZFlowEpisode>? episodes;

  /// False turns the episode controls off.
  final bool showEpisodes;

  /// The viewer picked another episode (Next episode, the Episodes panel,
  /// "Up next"). Without [EYZFlowEpisodeChange.preventDefault] the player
  /// plays it in place, from the viewer's saved position, as if the app had
  /// passed its stream, catalogue entry and offer: watch progress and
  /// royalties go to it and its season recap is offered. Update your route
  /// here; when you then pass another [streamId], yours wins.
  final ValueChanged<EYZFlowEpisodeChange>? onEpisodeChange;

  /// [EYZFlowPlayback.highlight] plays only the stream's highlight, its most
  /// catchy part (marked in Stream → Signals), e.g. as a muted preview: from
  /// its start (or [progressSeconds] when that is inside it) to its end, with
  /// the seek bar covering only the highlight. At its end playback pauses
  /// ([onHighlightEnd]); Play starts the highlight again, and with the
  /// config's `features.loop` it starts again by itself. It starts muted
  /// ([highlightMuted]); the viewer can turn the sound on. No ads, skip
  /// buttons, recap, end screen, Up next, episode controls, Chromecast or
  /// AirPlay, and no watch progress or watched seconds (royalties) are
  /// saved. Callbacks and playback events report positions in the film, not
  /// on the highlight's seek bar. The highlight is read from the stream's
  /// manifest before playback starts; a stream without one (or whose
  /// manifest cannot be read) plays like any other. Changing it reloads the
  /// stream. Default [EYZFlowPlayback.full].
  final EYZFlowPlayback playback;

  /// With [EYZFlowPlayback.highlight]: start the highlight muted. Default
  /// true; the viewer can always turn the sound on. Read when the stream
  /// loads.
  final bool highlightMuted;

  /// With [EYZFlowPlayback.highlight]: the highlight played to its end and
  /// paused there (not when looping). Once each time it gets there.
  final VoidCallback? onHighlightEnd;

  @override
  State<EYZFlowPlayer> createState() => _EYZFlowPlayerState();
}

class _EYZFlowPlayerState extends State<EYZFlowPlayer> {
  PlaybackCoordinator? _coordinator;
  http.Client? _ownedClient;
  WatchProgressRecorder? _recorder;
  EYZFlowSource? _source;
  late final AppLifecycleListener _lifecycle;

  /// Chromecast, on phones and tablets.
  EYZFlowCastController? _cast;

  /// Bumped to mount a fresh player, e.g. when casting hands playback back.
  var _playerGeneration = 0;
  CastPlayerState? _castPlayerState;

  /// The audio and subtitle languages the viewer picked on the phone, carried
  /// to the TV when casting starts.
  String? _audioLanguage;
  String? _subtitleLanguage;
  bool _subtitlesOff = false;
  VideoplaybackTracks? _phoneTracks;
  CastPlayback? _lastTracksOnTv;
  bool _restoreAfterCast = false;

  VoidCallback _attachPhoneTracks(VideoplaybackTracks tracks) {
    _phoneTracks = tracks;
    if (_restoreAfterCast) {
      _restoreAfterCast = false;
      unawaited(_restorePhoneTracks(tracks));
    }
    return () {
      if (identical(_phoneTracks, tracks)) _phoneTracks = null;
    };
  }

  Future<void> _restorePhoneTracks(VideoplaybackTracks phone) async {
    bool current() => mounted && identical(_phoneTracks, phone);
    try {
      if (_audioLanguage != null) {
        final audio = await phone.audioTracks();
        if (!current()) return;
        final matches = audio.where(
          (t) =>
              EYZFlowLanguageNames.sameBaseLanguage(_audioLanguage, t.language),
        );
        if (matches.isNotEmpty &&
            !matches.any((t) => t.trackId == phone.selectedAudioTrackId)) {
          await phone.selectAudioTrack(matches.first.trackId);
        }
      }
      if (!current()) return;
      if (_subtitlesOff) {
        // Off on the TV is Off here too, where the forced track in the
        // audio's language still plays.
        final text = await phone.textTracks();
        final audio = await phone.audioTracks();
        if (!current()) return;
        final forced = forcedTrackFor(
          [
            for (final t in text)
              if (t.forced) t,
          ],
          audio,
          phone.selectedAudioTrackId,
        );
        await phone.selectTextTrack(forced?.trackId);
      } else if (_subtitleLanguage != null) {
        final text = await phone.textTracks();
        if (!current()) return;
        final matches = text.where(
          (t) =>
              !t.forced &&
              EYZFlowLanguageNames.sameBaseLanguage(
                _subtitleLanguage,
                t.language,
              ),
        );
        if (matches.isNotEmpty &&
            !matches.any((t) => t.trackId == phone.selectedTextTrackId)) {
          await phone.selectTextTrack(matches.first.trackId);
        }
      }
    } on Object catch (error) {
      debugPrint('[eyzflow-cast] restoring phone tracks failed: $error');
    }
  }

  var _closing = false;

  /// The config playback started with: [EYZFlowPlayer.configId]'s, under the
  /// inline [EYZFlowPlayer.config].
  PlayerConfig _config = PlayerConfig.defaults;

  /// The storefront playback started with: [EYZFlowPlayer.storefrontId],
  /// else the config's `drm.parameters.storefront_id`.
  String? _storefrontId;

  /// A film the end screen picked: it plays in place of `widget.streamId`
  /// until the app passes another one.
  EYZFlowEndScreenItem? _picked;

  /// An episode the viewer picked: it plays in place of `widget.streamId`,
  /// as if the app had passed it, until the app passes another stream.
  ({EYZFlowEpisode episode, double? startTime})? _episodePick;

  /// The app's own stream plays (not a pick).
  bool get _own => _picked == null && _episodePick == null;

  String get _streamId =>
      _episodePick?.episode.streamId ?? _picked?.streamId ?? widget.streamId;

  EYZFlowSourceType? get _sourceType {
    final EYZFlowEpisode? episode = _episodePick?.episode;
    if (episode != null) return EYZFlowFilm(episode.catalogueId);
    final EYZFlowEndScreenItem? picked = _picked;
    if (picked == null) return widget.sourceType;
    return picked.sourceType ??
        (widget.sourceType is EYZFlowFilm
            ? EYZFlowFilm(picked.streamId)
            : EYZFlowTrailer(picked.streamId));
  }

  bool get _isProtected => _sourceType is EYZFlowFilm;

  /// Plays an end screen item in place: a new key check, session and DRM.
  void _pick(EYZFlowEndScreenItem item) {
    if (!mounted) return;
    if (item.data case _UpNextEpisode(:final episode)) {
      _playEpisode(episode, EYZFlowEpisodeSource.upNext);
      return;
    }
    setState(() {
      _picked = item;
      _episodePick = null;
    });
    _stop();
    unawaited(_start());
  }

  /// The series found for the app's episode, by storefront, catalogue entry
  /// and language.
  ({String key, EYZFlowSeries series})? _foundSeries;
  String? _seriesKey;

  /// The episodes text language: the app's subtitle, audio, then player
  /// language.
  String? get _episodesLanguage =>
      widget.preferredSubtitleLanguage ??
      widget.preferredAudioLanguage ??
      widget.language;

  /// Finds the app's episode's series once per storefront, episode and
  /// language; the token is read once per series.
  void _findSeries(http.Client client) {
    final w = widget;
    final EYZFlowSourceType? type = w.sourceType;
    final String? storefrontId = _storefrontId;
    if (!w.showEpisodes ||
        _highlight != null ||
        w.episodes != null ||
        type is! EYZFlowFilm ||
        storefrontId == null ||
        storefrontId.isEmpty) {
      return;
    }
    final String key =
        '$storefrontId|${type.catalogueId}|${_episodesLanguage ?? ''}';
    if (key == _seriesKey) return;
    _seriesKey = key;
    unawaited(
      loadEYZFlowSeriesEpisodes(
        storefrontId: storefrontId,
        catalogueId: type.catalogueId,
        authorization: w.drmAuthorization,
        language: _episodesLanguage,
        client: client,
        endpoints: w.endpoints,
      ).then((EYZFlowSeries? series) {
        if (!mounted || series == null || _seriesKey != key) return;
        setState(() => _foundSeries = (key: key, series: series));
      }),
    );
  }

  /// The series' episodes in viewing order: the app's, else the ones found.
  List<EYZFlowEpisode> get _seriesEpisodes {
    final w = widget;
    if (!w.showEpisodes || _highlight != null || w.sourceType is! EYZFlowFilm) {
      return const <EYZFlowEpisode>[];
    }
    final List<EYZFlowEpisode>? own = w.episodes;
    if (own != null) {
      if (!identical(own, _sortedFrom)) {
        _sortedFrom = own;
        _sorted = sortEpisodes(own);
      }
      return _sorted;
    }
    final found = _foundSeries;
    return found != null && found.key == _seriesKey
        ? found.series.episodes
        : const <EYZFlowEpisode>[];
  }

  List<EYZFlowEpisode>? _sortedFrom;
  List<EYZFlowEpisode> _sorted = const <EYZFlowEpisode>[];

  String? get _seriesTitle {
    if (widget.episodes != null) return null;
    final found = _foundSeries;
    return found != null && found.key == _seriesKey ? found.series.title : null;
  }

  EpisodeNeighbours _neighbours() => _picked != null
      ? noEpisodeNeighbours
      : episodeNeighbours(
          _seriesEpisodes,
          catalogueId: _sourceType?.catalogueId,
          streamId: _streamId,
        );

  /// The viewer picked [episode]: the app hears it first, then it plays in
  /// place from the viewer's position (unless the app prevented it).
  void _playEpisode(EYZFlowEpisode episode, EYZFlowEpisodeSource source) {
    if (!mounted) return;
    final EYZFlowEpisodeChange change = EYZFlowEpisodeChange(
      episode,
      source: source,
    );
    widget.onEpisodeChange?.call(change);
    if (change.isPrevented || !mounted) return;
    setState(() {
      _episodePick = (episode: episode, startTime: episodeStartTime(episode));
      _picked = null;
    });
    _stop();
    unawaited(_start());
  }

  EpisodesScopeData _episodesScope() => EpisodesScopeData(
    episodes: _seriesEpisodes,
    neighbours: _neighbours(),
    seriesTitle: _seriesTitle,
    language: _episodesLanguage,
    onPlay: _playEpisode,
  );

  /// The end screen built last, kept while what it is made of stays, so the
  /// overlay layer is not told of a new one on every build.
  ({
    EYZFlowEndScreen? own,
    EYZFlowEpisode next,
    String? language,
    EYZFlowEndScreen screen,
  })?
  _endScreenCache;

  /// The end screen's "Up next" is the next episode when the app names none.
  EYZFlowEndScreen? _endScreen(EpisodeNeighbours neighbours) {
    final EYZFlowEndScreen? own = widget.endScreen;
    final EYZFlowEpisode? next = neighbours.next;
    if (next == null || own?.nextUp != null || own?.enabled == false) {
      return own;
    }
    final cache = _endScreenCache;
    if (cache != null &&
        identical(cache.own, own) &&
        cache.next == next &&
        cache.language == _episodesLanguage) {
      return cache.screen;
    }
    final EYZFlowEndScreen screen = _buildEndScreen(own, next);
    _endScreenCache = (
      own: own,
      next: next,
      language: _episodesLanguage,
      screen: screen,
    );
    return screen;
  }

  EYZFlowEndScreen _buildEndScreen(EYZFlowEndScreen? own, EYZFlowEpisode next) {
    final labels = episodeLabels(_episodesLanguage);
    final String title = episodeDisplayTitle(next, labels);
    final void Function(EndScreenSelection)? onSelect = own?.onSelect;
    return EYZFlowEndScreen(
      items: own?.items ?? const <EYZFlowEndScreenItem>[],
      nextUp: EYZFlowEndScreenItem(
        streamId: next.streamId,
        title: title.isEmpty ? episodeBadge(next) : title,
        poster: next.image,
        description: next.description,
        duration: next.duration,
        badge: episodeBadge(next),
        sourceType: EYZFlowFilm(next.catalogueId),
        data: _UpNextEpisode(next),
      ),
      autoplaySeconds: own?.autoplaySeconds,
      title: own?.title,
      showAt: own?.showAt,
      shrinkVideo: own?.shrinkVideo,
      secondsBeforeEnd: own?.secondsBeforeEnd,
      // The episode is the player's: `onEpisodeChange` hears it, not the
      // app's end screen handler.
      onSelect: onSelect == null
          ? null
          : (EndScreenSelection selection) {
              if (selection.item.data is! _UpNextEpisode) onSelect(selection);
            },
      itemBuilder: own?.itemBuilder,
    );
  }

  PlayerOptions _options = const PlayerOptions();

  /// The recaps found for the stream playing.
  EYZFlowRecap? _filmRecap;
  EYZFlowRecap? _seasonRecap;
  var _recapRun = 0;
  late final DateTime _loadedAt = DateTime.now();

  /// The config [EYZFlowPlayer.configId] loaded, if any.
  PlayerConfig? _remoteConfig;

  /// The stream's highlight, while only the highlight plays
  /// ([EYZFlowPlayer.playback]); null plays the whole stream.
  StreamSignal? _highlight;

  void _onHighlightEnd() => widget.onHighlightEnd?.call();

  /// The highlight of [streamId]'s manifest, or null when it has none or the
  /// manifest cannot be read.
  Future<StreamSignal?> _findHighlight(
    http.Client client,
    String streamId,
  ) async {
    final HlsMarkers markers = await loadHlsMarkers(
      client,
      EYZFlowSource(id: streamId, title: '').hlsStreamUrl,
    );
    return highlightIn(markers.signals);
  }

  /// The receiver films cast to: the widget's, else the config's.
  String? get _castReceiverAppId =>
      widget.castReceiverAppId ?? _config.castReceiverAppId;

  @override
  void initState() {
    super.initState();
    final String? language = widget.language;
    if (language != null) setEYZFlowPlayerLanguage(language);
    _lifecycle = AppLifecycleListener(
      onHide: () => _coordinator?.onBackgrounded(),
    );
    unawaited(_start());
  }

  @override
  void didUpdateWidget(EYZFlowPlayer old) {
    super.didUpdateWidget(old);
    final w = widget;
    // The app took up what the player picked (e.g. `onEpisodeChange`
    // updated its route): the stream playing goes on, no second start.
    final bool adopted =
        w.streamId != old.streamId &&
        (_picked != null || _episodePick != null) &&
        w.streamId == _streamId;
    if (w.streamId != old.streamId) {
      _picked = null;
      _episodePick = null;
    }
    if (adopted &&
        w.playerKey == old.playerKey &&
        w.drmAuthorization == old.drmAuthorization &&
        w.storefrontId == old.storefrontId &&
        w.configId == old.configId) {
      return;
    }
    if (w.streamId != old.streamId ||
        w.playerKey != old.playerKey ||
        w.drmAuthorization != old.drmAuthorization ||
        w.storefrontId != old.storefrontId ||
        w.offerId != old.offerId ||
        w.configId != old.configId ||
        w.sourceType != old.sourceType ||
        // From the start position, as the web player does.
        w.playback != old.playback) {
      _stop();
      unawaited(_start());
    } else if (w.config?.features?.adCountdown !=
            old.config?.features?.adCountdown ||
        w.config?.ads?.countdownSeconds != old.config?.ads?.countdownSeconds) {
      // The ad countdown switches, or changes length, while playing; the
      // stream plays on.
      final PlayerConfig config = mergePlayerConfig(
        _remoteConfig ?? PlayerConfig.defaults,
        w.config,
      );
      setState(() {
        _config = config;
        _options = _options.withAdCountdown(
          config.features.adCountdown,
          config.adCountdownSeconds,
        );
      });
    }
  }

  /// Sets Chromecast up, or tears it down, as the widget and config allow:
  /// phones and tablets only.
  void _setUpCast(bool enabled) {
    if (!enabled || widget.isTv) {
      final cast = _cast;
      _cast = null;
      cast?.removeListener(_onCastChanged);
      cast?.dispose();
      return;
    }
    if (_cast != null) return;
    final platform = resolvePlayerPlatform(
      isTv: false,
      os: widget.debugOperatingSystemOverride,
    );
    if (platform == PlayerPlatform.android || platform == PlayerPlatform.ios) {
      _cast = EYZFlowCastController(
        backend: widget.castBackend ?? const NativeCastBackend(),
        onPlayback: _onCastPlayback,
        onEnded: _onCastEnded,
      )..addListener(_onCastChanged);
    }
  }

  /// Bumped by each [_start], so a slower earlier one gives way.
  var _startRun = 0;

  /// The config, or null when it could not be loaded in time; the failure is
  /// logged and reaches [onEYZFlowPlayerError], so a wrong look is not a
  /// silent mystery.
  Future<PlayerConfig?> _loadConfig(
    PlayerConfigClient configs,
    String configId,
  ) async {
    try {
      return await configs.fetch(configId);
    } on PlayerConfigException catch (error, stackTrace) {
      logPlayback(
        'config load failed; starting with the defaults',
        error: error,
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  /// How long the second try for a config gets, in the background: playback
  /// has already started, so it can afford a slow network.
  static const Duration _lateConfigTimeout = Duration(seconds: 30);

  /// Asks for the config once more after [_start] gave up on it, and applies
  /// its theme to the controls when it arrives. Only the theme: features
  /// such as ads were set when playback started and stay as they are.
  Future<void> _applyLateTheme(
    int run,
    http.Client client,
    String configId,
  ) async {
    final PlayerConfig remote;
    try {
      remote = await PlayerConfigClient(
        client: client,
        endpoints: widget.endpoints,
        timeout: _lateConfigTimeout,
      ).fetch(configId);
    } on PlayerConfigException catch (error, stackTrace) {
      logPlayback(
        'late config load failed; keeping the default look',
        error: error,
        stackTrace: stackTrace,
      );
      return;
    }
    if (!mounted || run != _startRun) return;
    final PlayerConfig config = mergePlayerConfig(remote, widget.config);
    setState(() {
      _options = _options.withControlsTheme(
        PlayerControlsTheme.fromPlayerTheme(config.theme),
      );
    });
  }

  Future<void> _start() async {
    final int run = ++_startRun;
    _lastTracksOnTv = null;
    _restoreAfterCast = false;
    _audioLanguage = null;
    _subtitleLanguage = null;
    _subtitlesOff = false;
    final w = widget;
    final PlayerPlatform? platform = resolvePlayerPlatform(
      isTv: w.isTv,
      os: w.debugOperatingSystemOverride,
    );
    final http.Client client = w.httpClient ?? (_ownedClient ??= http.Client());
    final String? configId = w.configId;
    // Side by side: neither needs the other.
    final bool hasConfigId = configId != null && configId.isNotEmpty;
    final Future<PlayerConfig?> remoteConfig = hasConfigId
        ? _loadConfig(
            PlayerConfigClient(client: client, endpoints: w.endpoints),
            configId,
          )
        : Future<PlayerConfig?>.value();
    final Future<String?> appIdLookup = (w.playerKey == null)
        ? Future<String?>.value()
        : (w.appId != null ? Future.value(w.appId) : readAppId());
    // Only the highlight of the app's own stream: a picked film or episode
    // plays in full. Read before playback starts, so ads, watch progress,
    // royalties and the start position can follow it.
    final Future<StreamSignal?> highlightLookup =
        w.playback == EYZFlowPlayback.highlight && _own
        ? _findHighlight(client, _streamId)
        : Future<StreamSignal?>.value();
    final PlayerConfig? remote = await remoteConfig;
    final String? appId = await appIdLookup;
    final StreamSignal? highlight = await highlightLookup;
    if (!mounted || run != _startRun) return;
    _highlight = highlight;
    _remoteConfig = remote;
    final PlayerConfig config = mergePlayerConfig(
      remote ?? PlayerConfig.defaults,
      w.config,
    );
    _config = config;
    // The dashboard's theme, or an inline one. Without either the overlay
    // keeps its own look rather than the web player's default purple.
    _options =
        PlayerOptions.fromConfig(
          config,
          applyTheme: remote != null || w.config?.theme != null,
        ).withPreferredLanguages(
          audio: w.preferredAudioLanguage,
          subtitles: w.preferredSubtitleLanguage,
        );
    if (w.startBitrate != null || w.keepStartQuality != null) {
      _options = _options.withStartBitrate(
        w.startBitrate ?? _options.startBitrate,
        keepStartQuality: w.keepStartQuality,
      );
    }
    if (highlight != null) {
      _options = _options.withHighlight(
        PlayerHighlight(
          highlight,
          muted: w.highlightMuted,
          onEnd: _onHighlightEnd,
        ),
      );
    }
    // Playback does not wait any longer, but the config's look still
    // matters: ask again and dress the controls in it when it comes.
    if (remote == null && hasConfigId) {
      unawaited(_applyLateTheme(run, client, configId));
    }
    // The TV would play the whole film: no casting a highlight.
    _setUpCast(w.enableCast && config.features.chromecast && highlight == null);
    unawaited(_loadRecaps(client));
    final String? storefrontId = w.storefrontId ?? config.drm?.storefrontId;
    _storefrontId = storefrontId;
    _findSeries(client);
    final coordinator = PlaybackCoordinator(
      config: PlaybackCoordinatorConfig(
        streamId: _streamId,
        isProtected: _isProtected,
        playerKey: w.playerKey,
        configId: w.configId,
        drmAuthorization: w.drmAuthorization,
        storefrontId: storefrontId,
        drmParameters: {...?config.drm?.parameters, ...w.drmParameters},
        deviceName: w.deviceName,
        platform: platform,
        app: platform != null && appId != null
            ? PlayerApp(platform: platform, id: appId)
            : null,
        analytics: w.analytics,
        // A film the end screen picked is another offer: it reports nothing.
        // A picked episode reports to its own. A highlight is a preview: no
        // watched seconds.
        offerId: !_isProtected || _picked != null || highlight != null
            ? null
            : _episodePick != null
            ? _episodePick!.episode.offerId
            : w.offerId,
        catalogueId: _sourceType?.catalogueId,
      ),
      licenseClient: PlayerLicenseClient(
        client: client,
        endpoints: w.endpoints,
      ),
      sessionClient: PlaybackSessionClient(
        client: client,
        endpoints: w.endpoints,
      ),
      beatSender:
          w.beatSender ??
          HttpBeatSender(client: client, endpoints: w.endpoints).call,
      usageSender:
          w.usageSender ??
          HttpUsageSender(client: client, endpoints: w.endpoints).call,
      deviceIdStore: w.deviceIdStore ?? SharedPreferencesDeviceIdStore(),
      onLimitReached: (error) => widget.onLimitReached?.call(error),
      onLicenseError: (error) => widget.onLicenseError?.call(error),
      onError: (message) => widget.onError?.call(message),
    )..addListener(_onStatus);
    setState(() {
      _coordinator = coordinator;
      _source = null;
      _recorder = null;
    });
    await coordinator.start();
  }

  /// Loads the stream's recap (and the season recap) quietly: a failure means
  /// no recap. A custom URL and the season recap belong to the app's stream,
  /// not to one the end screen picked; a picked episode brings its own
  /// season recap.
  Future<void> _loadRecaps(http.Client client) async {
    final int run = ++_recapRun;
    setState(() {
      _filmRecap = null;
      _seasonRecap = null;
    });
    final w = widget;
    if (!w.recap || !_config.features.recap || _highlight != null) return;
    final bool own = _own;
    final List<String> languages = recapLanguages(<String?>[
      // The viewer's subtitle language in the player, the app's subtitle
      // and audio languages (as on iOS and the web), then the player's (the
      // app's) language.
      getSubtitlePreferenceStoreOrNull()?.languageCode,
      w.preferredSubtitleLanguage,
      w.preferredAudioLanguage,
      w.language,
    ]);
    final Future<EYZFlowRecap?> film = loadEYZFlowRecap(
      streamId: _streamId,
      url: own ? w.recapUrl : null,
      languages: languages,
      client: client,
    );
    final EYZFlowEpisode? episode = _episodePick?.episode;
    final Uri? seasonUrl = episode != null
        ? episodeSeasonRecap(episode, languages)
        : own
        ? w.seasonRecap
        : null;
    final Future<EYZFlowRecap?> season = seasonUrl == null
        ? Future<EYZFlowRecap?>.value()
        : loadEYZFlowRecap(
            streamId: _streamId,
            url: seasonUrl,
            languages: languages,
            client: client,
          );
    final EYZFlowRecap? filmRecap = await film;
    final EYZFlowRecap? seasonRecap = await season;
    if (!mounted || run != _recapRun) return;
    setState(() {
      _filmRecap = filmRecap;
      _seasonRecap = seasonRecap;
    });
  }

  RecapScopeData _recapScope() {
    final w = widget;
    final bool own = _own;
    final double? start = _episodePick != null
        ? _episodePick!.startTime
        : own
        ? w.progressSeconds
        : null;
    // Only a film resumes; a trailer always starts at the beginning.
    final bool resumed = _isProtected && (start ?? 0) > 0;
    return RecapScopeData(
      film: _filmRecap,
      season: _seasonRecap,
      video: w.recapVideo ?? _config.features.recapVideo,
      sound: w.recapSound ?? _config.features.recapSound,
      resumed: resumed,
      resumedAfterBreak:
          own && resumed && isLongRecapBreak(w.lastWatchedAt, _loadedAt),
      language: w.language,
      openOnStart: own && w.openRecapOnStart,
      onOpen: _onRecapOpen,
      onClose: _onRecapClose,
    );
  }

  void _onRecapOpen(RecapOpened opened) => widget.onRecapOpen?.call(opened);

  void _onRecapClose() => widget.onRecapClose?.call();

  void _onStatus() {
    final coordinator = _coordinator;
    if (coordinator == null || !mounted) return;
    if (coordinator.status case EYZFlowPlayerReady(
      :final drmAccessHeader,
      :final planAds,
      :final adTargeting,
    )) {
      final w = widget;
      final EYZFlowEpisode? episode = _episodePick?.episode;
      final source = episode != null
          ? EYZFlowSource(
              id: _streamId,
              title: _episodeTitle(episode),
              description: episode.description,
              poster: episode.image,
              drmAccessHeader: drmAccessHeader,
              sourceType: _sourceType,
              progressSeconds: _episodePick!.startTime,
            )
          : EYZFlowSource(
              id: _streamId,
              title: _picked?.title ?? w.title,
              description: _picked != null
                  ? _picked!.description
                  : w.description,
              poster: _picked != null ? _picked!.poster : w.poster,
              drmAccessHeader: drmAccessHeader,
              sourceType: _sourceType,
              progressSeconds: _picked != null ? null : w.progressSeconds,
            );
      final store = _watchProgressStore();
      final firstReady = _source == null;
      if (firstReady) {
        // The session has answered before the player mounts, so before the
        // pre-roll's request: a plan without ads requests none at all.
        final String? adTag = planAdTag(
          _config.adTagUrl,
          planAds: planAds,
          targeting: adTargeting,
        );
        // No ads while only the highlight plays (a preview).
        _options = _options.withAds(
          adTag == null || _highlight != null
              ? null
              : PlayerAds(adTagUrl: adTag),
        );
      }
      _source = source;
      if (firstReady) unawaited(_cast?.scan());
      _recorder = store != null && _isProtected && _highlight == null
          ? WatchProgressRecorder(
              store: store,
              target: VideoplayerSourceTarget(source),
              completedPercent: _config.watchProgressCompletedPercent,
            )
          : null;
    }
    setState(() {});
  }

  /// A picked episode's title over the player: "Ballroom · S1 E4", else
  /// "S1 E4 Title".
  String _episodeTitle(EYZFlowEpisode episode) {
    final String badge = episodeBadge(episode);
    final String? series = _seriesTitle;
    if (series != null && series.isNotEmpty) {
      return badge.isEmpty ? series : '$series · $badge';
    }
    final String title = episodeDisplayTitle(
      episode,
      episodeLabels(_episodesLanguage),
    );
    final String joined = '$badge $title'.trim();
    return joined.isEmpty ? widget.title : joined;
  }

  /// Where watch progress goes: the app's store, else the EYZFlow watch
  /// history when the viewer's authorization and a storefront are known.
  /// A film the end screen picked goes to the watch history only when the
  /// app gave its catalogue id ([EYZFlowEndScreenItem.sourceType]), and
  /// without the offer, which is the app's film's.
  WatchProgressStore? _watchProgressStore() {
    final w = widget;
    if (!w.saveWatchProgress) return null;
    final WatchProgressStore? own = w.watchProgressStore;
    if (own != null) return own;
    final String? authorization = w.drmAuthorization;
    final String? storefrontId = _storefrontId;
    final EYZFlowEndScreenItem? picked = _picked;
    if (authorization == null ||
        authorization.isEmpty ||
        storefrontId == null ||
        storefrontId.isEmpty ||
        (picked != null && picked.sourceType is! EYZFlowFilm)) {
      return null;
    }
    return EYZFlowWatchHistoryStore(
      storefrontId: storefrontId,
      authorization: authorization,
      offerId: _episodePick != null
          ? _episodePick!.episode.offerId
          : picked == null
          ? w.offerId
          : null,
      client: w.httpClient ?? (_ownedClient ??= http.Client()),
      endpoints: w.endpoints,
    );
  }

  void _onEvent(PlaybackEvent event) {
    if (event is PlaybackAudioTrackChanged) _audioLanguage = event.language;
    if (event is PlaybackSubtitleTrackChanged) {
      _subtitleLanguage = event.language;
      _subtitlesOff = event.language == null;
    }
    _coordinator?.onPlaybackEvent(event);
    if (event is PlaybackReady) widget.onReady?.call();
    if (event is PlaybackSignalEnded) widget.onSignal?.call(null);
    if (event is PlaybackSignalStarted) widget.onSignal?.call(event.signal);
    widget.onPlaybackEvent?.call(event);
  }

  /// Whether to show the Cast button: a TV was found.
  bool get _castAvailable {
    final cast = _cast;
    return cast != null && cast.devices.isNotEmpty;
  }

  void _onCastChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _onCastRequested(Duration position) async {
    final cast = _cast;
    final source = _source;
    if (cast == null || source == null || cast.isCasting) return;
    final run = _startRun;
    final target = await showCastPicker(context, cast);
    if (target == null || !mounted || run != _startRun) return;
    final tracks = _phoneTracks;
    final store = getSubtitlePreferenceStoreOrNull();
    var audio = _audioLanguage;
    var subtitles = _subtitleLanguage;
    var off =
        _subtitlesOff ||
        (subtitles == null &&
            store?.hasPreference == true &&
            store?.languageCode == null);
    if (tracks != null) {
      final audioTracks = await tracks.audioTracks();
      final textTracks = await tracks.textTracks();
      if (!mounted || run != _startRun || !identical(tracks, _phoneTracks)) {
        return;
      }
      audio =
          audioTracks
              .where((t) => t.trackId == tracks.selectedAudioTrackId)
              .firstOrNull
              ?.language ??
          audio;
      if (textTracks.isNotEmpty) {
        // A forced track playing means subtitles are off.
        final selected = textTracks
            .where((t) => t.trackId == tracks.selectedTextTrackId && !t.forced)
            .firstOrNull;
        subtitles = selected?.language;
        off = selected == null;
      }
    }
    // The phone stops: the player unmounts as the casting screen takes over.
    _onEvent(PlaybackPaused(sourceId: source.id, position: position));
    _castPlayerState = null;
    _lastTracksOnTv = null;
    _audioLanguage = audio;
    _subtitleLanguage = subtitles;
    _subtitlesOff = off;
    await cast.cast(
      target,
      castMediaFor(
        source,
        startAt: position,
        accessHeader: source.drmAccessHeader,
      ),
      appId: _castReceiverAppId ?? defaultCastReceiverAppId,
      audioLanguage: audio,
      subtitleLanguage: subtitles,
      subtitlesOff: off,
    );
  }

  /// The TV's states, as the phone player would report them: they feed the
  /// beats and the host's events, and the TV's position is watch progress.
  void _onCastPlayback(CastPlayback playback) {
    final source = _source;
    if (source == null) return;
    // While the TV loads it reports its default tracks, not the viewer's:
    // stopping then keeps the phone's own choice.
    final bool onScreen =
        playback.state == CastPlayerState.playing ||
        playback.state == CastPlayerState.paused;
    if (onScreen && playback.hasActiveTrackIds && playback.tracks.isNotEmpty) {
      _lastTracksOnTv = playback;
    }
    final previous = _castPlayerState;
    _castPlayerState = playback.state;
    _recorder?.report(playback.position, duration: playback.duration);
    if (previous == playback.state) return;
    final position = playback.position;
    final duration = playback.duration;
    final String id = source.id;
    if (previous == CastPlayerState.buffering) {
      _onEvent(
        PlaybackBufferingEnded(
          sourceId: id,
          position: position,
          duration: duration,
        ),
      );
    }
    switch (playback.state) {
      case CastPlayerState.playing:
        _onEvent(
          PlaybackResumed(sourceId: id, position: position, duration: duration),
        );
      case CastPlayerState.paused:
        _onEvent(
          PlaybackPaused(sourceId: id, position: position, duration: duration),
        );
      case CastPlayerState.buffering:
        _onEvent(
          PlaybackBufferingStarted(
            sourceId: id,
            position: position,
            duration: duration,
          ),
        );
      case CastPlayerState.idle:
        break;
    }
  }

  void _onCastEnded(CastEndReason reason, Duration position) {
    final source = _source;
    if (source == null || !mounted) return;
    final target = switch (_cast?.state) {
      CastFailed(:final target) => target,
      _ => null,
    };
    if (reason == CastEndReason.finished) {
      _onEvent(PlaybackCompleted(sourceId: source.id, position: position));
      _recorder?.finish();
      _close();
      return;
    }
    if (reason == CastEndReason.failed && target != null) {
      final message = streamingL10n.castFailed(target.name);
      _onEvent(
        PlaybackError(
          sourceId: source.id,
          position: position,
          message: message,
        ),
      );
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(message)));
    }
    _recorder?.checkpoint(position);
    if (_closing) return;
    final report = _lastTracksOnTv;
    if (report != null) {
      final active = report.tracks.where(
        (t) => report.activeTrackIds.contains(t.id),
      );
      _audioLanguage =
          active
              .where((t) => t.kind == CastTrackKind.audio)
              .firstOrNull
              ?.language ??
          _audioLanguage;
      if (report.tracks.any((t) => t.kind == CastTrackKind.subtitles)) {
        // A forced track on the TV means its subtitles were off.
        final text = active
            .where((t) => t.kind == CastTrackKind.subtitles && t.isOffered)
            .firstOrNull;
        _subtitleLanguage = text?.language;
        _subtitlesOff = text == null;
      }
    }
    _restoreAfterCast = true;
    // The phone takes over where the TV was.
    setState(() {
      _source = EYZFlowSource(
        id: source.id,
        title: source.title,
        description: source.description,
        poster: source.poster,
        drmAccessHeader: source.drmAccessHeader,
        sourceType: source.sourceType,
        progressSeconds: position.inMilliseconds / 1000,
      );
      _playerGeneration += 1;
    });
  }

  Future<void> _closeWhileCasting() async {
    _closing = true;
    await _cast?.stop();
    if (mounted) _close();
  }

  void _close() {
    final handler = widget.onCloseRequested;
    if (handler != null) {
      handler();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  void _stop() {
    final coordinator = _coordinator;
    _coordinator = null;
    coordinator?.removeListener(_onStatus);
    coordinator?.dispose();
    final recorder = _recorder;
    _recorder = null;
    if (recorder != null) unawaited(recorder.flush());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    final cast = _cast;
    _cast = null;
    cast?.removeListener(_onCastChanged);
    cast?.dispose();
    _stop();
    // After the coordinator's final beat and session close are under way.
    final client = _ownedClient;
    if (client != null) {
      Future<void>.delayed(const Duration(seconds: 10), client.close);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final coordinator = _coordinator;
    final status = coordinator?.status ?? const EYZFlowPlayerLoading();
    switch (status) {
      case EYZFlowPlayerLoading():
        return const _Loading();
      case EYZFlowPlayerFailed(:final failure):
        return widget.errorBuilder?.call(context, failure, _close) ??
            EYZFlowErrorView(
              message: failure.message,
              isTv: widget.isTv,
              onClose: _close,
            );
      case EYZFlowPlayerReady():
        final source = _source;
        if (source == null) return const _Loading();
        final cast = _cast;
        if (cast != null && cast.isCasting) {
          return CastingView(
            cast: cast,
            title: source.title,
            poster: source.poster,
            onClose: _closeWhileCasting,
            theme: _options.controlsTheme,
          );
        }
        final EpisodesScopeData episodes = _episodesScope();
        // Only the highlight plays: no end screen, no app overlay.
        final bool highlight = _highlight != null;
        final EYZFlowEndScreen? endScreen = highlight
            ? null
            : _endScreen(episodes.neighbours);
        return PlayerOverlayScope(
          settings: EndScreenSettings.resolve(_config, endScreen),
          endScreen: endScreen,
          overlayBuilder: highlight ? null : widget.overlayBuilder,
          onPick: _pick,
          child: CastTrackScope(
            attach: _attachPhoneTracks,
            child: RecapScope(
              data: _recapScope(),
              child: EpisodesScope(
                data: episodes,
                child: VideoplayerFeatureView(
                  key: ValueKey((coordinator, _playerGeneration)),
                  videoSource: source,
                  isTv: widget.isTv,
                  watchProgressRecorder: _recorder,
                  onCloseRequested: _close,
                  onPlaybackEvent: _onEvent,
                  playerBuilder: widget.playerBuilder,
                  debugOperatingSystemOverride:
                      widget.debugOperatingSystemOverride,
                  castAvailable: _castAvailable,
                  onCastRequested: _onCastRequested,
                  options: _options,
                ),
              ),
            ),
          ),
        );
    }
  }
}

/// Marks the end screen's "Up next" as the next episode.
@immutable
final class _UpNextEpisode {
  const _UpNextEpisode(this.episode);

  final EYZFlowEpisode episode;

  @override
  bool operator ==(Object other) =>
      other is _UpNextEpisode && other.episode == episode;

  @override
  int get hashCode => episode.hashCode;
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Scaffold(
    backgroundColor: Colors.black,
    body: Center(child: CircularProgressIndicator(color: Colors.white)),
  );
}
