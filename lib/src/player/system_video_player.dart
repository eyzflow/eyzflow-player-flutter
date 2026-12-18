import 'dart:async';

import '../ads/ad_breaks.dart';
import '../ads/ad_countdown.dart';
import '../ads/ad_scheduler.dart';
import '../ads/ima_ad_driver.dart';
import '../native/native_video_player.dart';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kDebugMode;
import 'package:flutter/scheduler.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:http/http.dart' as http;

import '../core/source.dart';
import '../cast/cast_track_scope.dart';

import '../bloc/player_controls_bloc.dart';
import '../bloc/videoplayer_feature_bloc.dart';
import '../end_screen/end_screen.dart' show PlayerOverlayControls;
import '../end_screen/end_screen_view.dart';
import '../episodes/episodes.dart';
import '../episodes/episodes_panel.dart';
import '../episodes/episodes_scope.dart';
import '../recap/recap_controller.dart';
import '../recap/recap_moments.dart';
import '../recap/recap_rules.dart';
import '../recap/recap_slideshow.dart';
import '../signals/highlight.dart';
import '../signals/stream_signals.dart';
import 'ad_countdown_notice.dart';
import 'highlight_playback.dart';
import 'hls_renditions.dart';
import 'playback_event.dart';
import 'playback_event_emitter.dart';
import 'playback_target.dart';
import 'player_chrome.dart';
import 'player_controls.dart';
import 'player_log.dart';
import 'player_options.dart';
import 'recap_episode_player.dart';
import 'player_policy.dart';
import 'skip_signal_button.dart';
import '../native/src/services/hls_start_variant.dart';
import 'system_drm_config.dart';
import 'preferred_languages.dart';
import 'subtitle_preference_store.dart';
import 'system_player_tracks.dart';
import 'watch_progress_recorder.dart';
import '../l10n/streaming_l10n.dart';
import 'player_loading_indicator.dart';

var _nextSystemPlayerId = 0;

typedef _ListenerBinding = ({
  StreamSubscription<Duration> position,
  void Function(PlayerActivityEvent) activity,
});

/// Android and iOS play through this widget: a DRM-capable native player
/// with its own system controls. There is no custom overlay here — unlike
/// Tizen, the plugin's native UI already covers play/pause/scrub/track
/// selection, so nothing is extracted from or adapted out of
/// `PlayerControls`, which is deliberately remote/focus-shaped.
class SystemVideoPlayer extends StatefulWidget {
  const SystemVideoPlayer({
    super.key,
    required this.target,
    this.createController,
    this.watchProgressRecorder,
    this.onPlaybackEvent,
    this.useSharedOverlay = false,
    this.castAvailable = false,
    this.onCastRequested,
    this.options = const PlayerOptions(),
    this.createAdDriver,
    this.loadAdBreaks,
    this.loadSignals,
    this.loadStartVariant,
  });

  final VideoplayerTarget target;
  final VideoplaybackControllerFactory? createController;

  /// Replaces Google IMA. A test seam.
  final AdDriver Function(SystemPlayerAdHooks hooks)? createAdDriver;

  /// Replaces reading the ad break markers from the manifest. A test seam.
  final Future<List<AdBreak>> Function(Uri master)? loadAdBreaks;

  /// Replaces reading the intro, recap and credits signals from the manifest.
  /// A test seam.
  final Future<List<StreamSignal>> Function(Uri master)? loadSignals;

  /// Replaces loading the master playlist for `startBitrate` on iOS. A test
  /// seam.
  final Future<HlsStartVariant?> Function(Uri master, int startBitrate)?
  loadStartVariant;

  /// Records what the viewer watched. Absent in previews and tests, and for
  /// a trailer, which is not something a viewer resumes.
  final WatchProgressRecorder? watchProgressRecorder;

  /// Hears what playback does, for the host's analytics. Absent, nothing is
  /// observed and the player behaves exactly as it did without it.
  ///
  /// With the native controls (phones and tablets) a seek is inferred from
  /// the position jumping, and an audio or subtitle switch is not reported at
  /// all: the plugin's native UI makes both without telling Dart. With the
  /// shared overlay (Android TV) both come from the overlay itself.
  final PlaybackEventCallback? onPlaybackEvent;

  /// Renders the shared [PlayerControls] overlay instead of the plugin's
  /// native UI. True on Android TV, where the native controls are touch-shaped
  /// and unreachable by D-pad; false on phones and tablets, where the native
  /// UI is the better one.
  final bool useSharedOverlay;

  /// Shows a Cast button with the native controls: inside Media3's controls
  /// on Android (it fades with them), under the trailing end of AVKit's top
  /// bar on iOS. The host sets it once it found a Cast device. Never with
  /// [useSharedOverlay].
  final bool castAvailable;

  /// A tap on the Cast button, with the playback position. Playback goes on;
  /// the host decides what casting means.
  final void Function(Duration position)? onCastRequested;

  /// A player config's features (and, with [useSharedOverlay], its theme).
  /// Read when the native player is created.
  final PlayerOptions options;

  bool get _showsCast => castAvailable && !useSharedOverlay;

  @override
  State<SystemVideoPlayer> createState() => _SystemVideoPlayerState();
}

class _SystemVideoPlayerState extends State<SystemVideoPlayer> {
  VideoplaybackSession? _session;
  WatchProgressRecorder? _sessionRecorder;

  /// One per session, so a replaced target closes its own sequence and the
  /// next one starts clean.
  PlaybackEventEmitter? _events;
  NativeVideoPlayerController? _nativeController;
  var _request = 0;
  StreamSubscription<AndroidPlaybackEvent>? _androidEvents;
  StreamSubscription<bool>? _pipEvents;
  StreamSubscription<Duration>? _castRequests;
  StreamSubscription<void>? _recapRequests;
  StreamSubscription<EpisodeButtonRequest>? _episodeRequests;

  /// The series' episodes around the one playing (EYF-557); null on a film.
  EpisodesScopeData? _episodes;

  /// The Episodes panel is open.
  bool _episodesOpen = false;

  /// Ads for the current session, when the config has an ad tag.
  AdBreakScheduler? _ads;
  ImaAdDriver? _imaDriver;
  var _finishing = false;

  /// Seconds (the countdown's length … 1) until the next mid-roll while its
  /// notice shows.
  final ValueNotifier<int?> _adCountdown = ValueNotifier<int?>(null);
  VideoplaybackValue? _lastValue;
  Duration? _countdownPosition;

  /// The intro, recap or credits signal playback is in.
  final SignalTracker _signals = SignalTracker();

  /// Where playback is, for the overlay layer (end screen, app overlay).
  final ValueNotifier<PlaybackFacts> _facts = ValueNotifier<PlaybackFacts>(
    const PlaybackFacts(),
  );

  /// Whether the overlay layer shows something: the skip button stays away.
  final PlayerOverlayState _overlay = PlayerOverlayState();

  /// The recap: whether one is offered, and the one open.
  late final RecapController _recap = RecapController(
    host: _SystemRecapHost(this),
    reducedMotion: _reducedMotion,
  )..addListener(_onRecapChanged);

  /// The open recap's slideshow state.
  RecapShow? _recapShow;

  /// While a recap moment plays: nothing counts as watching.
  bool _recapHeld = false;

  /// The recap's moments of the film, on this player (recap with video).
  late final RecapMoments _recapMoments = RecapMoments(
    controller: () => _playback,
    hold: _holdForRecap,
    volume: () => _nativeController?.volume ?? 1,
    setVolume: (double volume) =>
        _nativeController?.setVolume(volume) ?? Future<void>.value(),
    capQuality: _capRecapQuality,
    seekExact: (Duration position) {
      final VideoplaybackController? playback = _playback;
      if (playback == null) return Future<void>.value();
      return playback is _SystemPlayerController
          ? playback.seekNotBefore(position)
          : playback.seekTo(position);
    },
  );

  /// A season recap's moments from the episodes it names, on a second
  /// player (phones and tablets; TVs show stills).
  late final RecapEpisodePlayer _recapEpisodes = RecapEpisodePlayer(
    drmConfigFor: _episodeDrmConfig,
    newId: () => _nextSystemPlayerId++,
    startBitrate: () => widget.options.startBitrate,
  )..addListener(_onRecapEpisodesChanged);

  void _onRecapEpisodesChanged() {
    if (mounted) setState(() {});
  }

  /// An episode's licence, asked with the film's access token (the viewer's
  /// authorization and the player's parameters) at that episode's licence
  /// servers. Clear for a trailer.
  Map<String, dynamic>? _episodeDrmConfig(String streamId) {
    final String? header = switch (widget.target) {
      VideoplayerSourceTarget(:final source) => source.drmAccessHeader,
      VideoplayerTrailerTarget() => null,
    };
    if (header == null) return null;
    return systemDrmConfigForTarget(
      VideoplayerSourceTarget(
        EYZFlowSource(
          id: streamId,
          title: '',
          drmAccessHeader: header,
          sourceType: EYZFlowFilm(streamId),
        ),
      ),
      isIOS: defaultTargetPlatform == TargetPlatform.iOS,
    );
  }

  /// Where the film's surface stays while a season recap plays its episodes'
  /// moments on the second player: out of sight.
  static final ValueNotifier<Rect?> _filmAway = ValueNotifier<Rect?>(
    const Rect.fromLTWH(-20000, 0, 1280, 720),
  );

  /// The TV's Recap button over the video, focusable while the controls are
  /// hidden.
  final FocusNode _recapOfferNode = FocusNode(debugLabel: 'recap.offer');

  /// Only the highlight plays ([PlayerOptions.highlight]).
  PlayerHighlight? get _highlight => widget.options.highlight;

  /// The plugin's native controls: on phones and tablets, except while only
  /// the highlight plays, which has its own ([HighlightControls]) so its
  /// seek bar can cover only the highlight.
  bool get _nativeControls => !widget.useSharedOverlay && _highlight == null;

  /// Keeps playback in the highlight, for the session playing now.
  HighlightGuard? _guard;

  /// The film's controller as the highlight's controls see it.
  HighlightPlaybackController? _highlightPlayback;

  /// The highlight plays without sound.
  final ValueNotifier<bool> _muted = ValueNotifier<bool>(false);

  void _onMutedChanged() {
    if (mounted) setState(() {});
  }

  /// Turns the highlight's sound off or on.
  void _setMuted(bool muted) {
    _muted.value = muted;
    unawaited(
      _nativeController?.setVolume(muted ? 0 : 1) ?? Future<void>.value(),
    );
  }

  /// The highlight's view of [playback], made once per controller.
  HighlightPlaybackController? _highlightView(
    VideoplaybackController playback,
  ) {
    final PlayerHighlight? highlight = _highlight;
    if (highlight == null) return null;
    final HighlightPlaybackController? current = _highlightPlayback;
    if (current != null && identical(current.inner, playback)) return current;
    return _highlightPlayback = HighlightPlaybackController(
      playback,
      tracks: _playbackTracks,
      highlight: highlight.signal,
      guard: _guard,
    );
  }

  @override
  void initState() {
    super.initState();
    _overlay.addListener(_onOverlayChanged);
    _signals.addListener(_feedRecap);
    _muted.addListener(_onMutedChanged);
    unawaited(_start());
  }

  /// The view's shared Close button, told to step aside while the recap
  /// covers the screen.
  ValueNotifier<bool>? _chromeCover;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _chromeCover = PlayerChromeCover.maybeOf(context);
    _recap.scope = RecapScope.maybeOf(context);
    final EpisodesScopeData? episodes = EpisodesScope.maybeOf(context);
    if (episodes != _episodes) {
      _episodes = episodes;
      if (_episodesOpen && !(episodes?.hasPanel ?? false)) {
        _episodesOpen = false;
        _coverChrome();
      }
      _syncEpisodeButtons();
    }
  }

  /// Opens the Episodes panel over the film, which plays on. Not over the
  /// recap, the end screen or an ad.
  void _openEpisodes() {
    if (!mounted ||
        _episodesOpen ||
        _highlight != null ||
        !(_episodes?.hasPanel ?? false) ||
        _recap.isOpen ||
        _overlay.active ||
        (_ads?.inBreak ?? false)) {
      return;
    }
    final NativeVideoPlayerController? native = _nativeController;
    // AVKit's and Android's native full screen cover everything Flutter
    // draws, and the native controls would sit over the panel.
    if (native != null && native.isFullScreen) {
      unawaited(native.exitFullScreen());
    }
    if (_nativeControls) {
      unawaited(native?.setShowNativeControls(false));
    }
    setState(() => _episodesOpen = true);
    _coverChrome();
    _syncCastButton();
  }

  void _closeEpisodes() {
    if (!mounted || !_episodesOpen) return;
    setState(() => _episodesOpen = false);
    if (_nativeControls && !_recap.isOpen) {
      unawaited(_nativeController?.setShowNativeControls(true));
    }
    _coverChrome();
    _syncCastButton();
  }

  /// The viewer picked an episode in the panel.
  void _pickEpisode(EYZFlowEpisode episode) {
    final EpisodesScopeData? episodes = _episodes;
    _closeEpisodes();
    episodes?.onPlay(episode, EYZFlowEpisodeSource.panel);
  }

  /// The view's shared Close button steps aside while the recap or the
  /// Episodes panel covers the screen. Not during a build.
  void _coverChrome() {
    final ValueNotifier<bool>? cover = _chromeCover;
    final bool covered = _recap.isOpen || _episodesOpen;
    scheduleMicrotask(() {
      try {
        cover?.value = covered;
      } on FlutterError {
        // The view went away with the player.
      }
    });
  }

  /// The Next episode and Episodes buttons in the native controls (phones
  /// and tablets): away while the recap, the panel, the end screen or the
  /// app's overlay is up.
  void _syncEpisodeButtons() {
    if (!_nativeControls) return;
    final NativeVideoPlayerController? native = _nativeController;
    final EpisodesScopeData? episodes = _episodes;
    if (native == null) return;
    final bool shown =
        episodes != null &&
        !_recap.isOpen &&
        !_episodesOpen &&
        !_overlay.active &&
        !(_ads?.inBreak ?? false);
    final labels = episodes?.labels;
    unawaited(
      native.setEpisodeButtons(
        next: shown && episodes.next != null ? labels!.nextEpisode : null,
        episodes: shown && episodes.hasPanel ? labels!.episodes : null,
      ),
    );
  }

  /// Holds playback reporting for the recap's moments, or lets it go. The
  /// reporting sees the film paused at the viewer's position first, so not a
  /// second of the moments counts as watched, whenever the player's own
  /// pause report comes.
  void _holdForRecap(bool held) {
    if (held && !_recapHeld) {
      final Duration at = Duration(
        milliseconds: (_recap.viewerPosition * 1000).round(),
      );
      _events?.tick(
        VideoplaybackValue(
          position: at,
          duration: _playback?.value.duration,
          isPaused: true,
        ),
      );
      _checkpoint(at);
    }
    if (held != _recapHeld) unawaited(_recapAudio(held));
    _recapHeld = held;
  }

  /// The recap's moments play in the app's audio language; the viewer's own
  /// audio comes back when they end. Straight on the player: not the viewer
  /// switching, so no track event.
  Future<void> _recapAudio(bool held) async {
    final VideoplaybackTracks? tracks = _playbackTracks;
    final String? language = widget.options.preferredAudioLanguage;
    if (tracks == null) return;
    try {
      if (held) {
        if (language == null) return;
        final int? before = await selectAudioLanguage(tracks, language);
        if (!identical(tracks, _playbackTracks)) return;
        if (_recapHeld) {
          _audioBeforeRecap = before;
        } else if (before != null) {
          // The recap closed while the audio switched.
          await tracks.selectAudioTrack(before);
        }
      } else {
        final int? before = _audioBeforeRecap;
        _audioBeforeRecap = null;
        if (before != null) await tracks.selectAudioTrack(before);
      }
    } on Object catch (error) {
      logPlayback('recap audio failed', error: error);
    }
  }

  bool _reducedMotion() {
    final features =
        WidgetsBinding.instance.platformDispatcher.accessibilityFeatures;
    return features.disableAnimations ||
        features.reduceMotion ||
        (mounted && (MediaQuery.maybeDisableAnimationsOf(context) ?? false));
  }

  /// What the recap needs to know to offer itself, from the latest facts.
  void _feedRecap() {
    if (!mounted || _recapHeld) return;
    final PlaybackFacts facts = _facts.value;
    final StreamSignal? signal = _signals.value;
    final NativeVideoPlayerController? native = _nativeController;
    _recap.update(
      position: facts.position == null
          ? null
          : facts.position!.inMilliseconds / 1000,
      playing: facts.playing,
      finished: facts.atEnd,
      blocked:
          (_ads?.inBreak ?? false) ||
          (_ads?.adPlaying ?? false) ||
          _overlay.active ||
          (native?.isAirplayConnected ?? false) ||
          (native?.isPipEnabled ?? false) ||
          // Only the highlight plays: a preview, no recap.
          _highlight != null ||
          // The TV overlay switched off: nowhere to offer it.
          (widget.useSharedOverlay && !widget.options.controls),
      skipShowing:
          widget.options.skipButtons &&
          !_overlay.active &&
          signal != null &&
          widget.options.skipButtonTypes.allows(signal.type),
      ads: widget.options.ads != null,
    );
  }

  void _onRecapChanged() {
    if (!mounted) return;
    final RecapSession? session = _recap.session;
    if (session == null && _recapShow != null) {
      _recapShow!.dispose();
      _recapShow = null;
    } else if (session != null && !identical(_recapShow?.session, session)) {
      _recapShow?.dispose();
      _recapShow = RecapShow(session: session, sound: session.sound);
    }
    _syncRecapButton();
    // The recap takes over from the Episodes panel.
    if (_recap.isOpen) _episodesOpen = false;
    // Not during a build: the view rebuilds its Close button on it.
    _coverChrome();
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  /// The Recap icon in the native control bar (phones and tablets).
  void _syncRecapButton() {
    if (!_nativeControls) return;
    final NativeVideoPlayerController? native = _nativeController;
    if (native == null) return;
    final RecapOffer? offer = _recap.offer;
    unawaited(
      native.setRecapButtonVisible(
        offer != null && !_recap.isOpen,
        label: offer == null ? null : _recap.labelsFor(offer).tooltip,
      ),
    );
  }

  void _recapWillOpen() {
    final NativeVideoPlayerController? native = _nativeController;
    if (native != null && native.isFullScreen) {
      unawaited(native.exitFullScreen());
    }
    if (_nativeControls) {
      unawaited(native?.setShowNativeControls(false));
    }
    _syncCastButton();
  }

  void _recapDidClose() {
    if (_nativeControls) {
      unawaited(_nativeController?.setShowNativeControls(true));
    }
    _syncCastButton();
    _feedRecap();
  }

  /// Caps the picture at 720p while the recap plays moments, or lifts it.
  Future<void> _capRecapQuality(bool capped) async {
    final NativeVideoPlayerController? native = _nativeController;
    if (native == null) return;
    try {
      await native.setQuality(
        capped
            ? const NativeVideoPlayerQuality(
                label: 'Recap',
                url: '',
                width: recapVideoMaxHeight * 16 ~/ 9,
                height: recapVideoMaxHeight,
              )
            : NativeVideoPlayerQuality.auto(),
      );
    } on Object catch (error) {
      // Not HLS, or the platform cannot cap: the moments play as they are.
      logPlayback('recap quality cap failed', error: error);
    }
  }

  void _onOverlayChanged() {
    if (!mounted) return;
    setState(() {});
    _syncCastButton();
    _feedRecap();
    // AVKit's (and Android's) native full screen covers everything Flutter
    // draws: the end screen or the app's overlay would show behind it. Leave
    // it, so the viewer sees them.
    final NativeVideoPlayerController? native = _nativeController;
    if (_overlay.active && native != null && native.isFullScreen) {
      unawaited(native.exitFullScreen());
    }
  }

  void _checkpoint([Duration? position]) {
    final recorder = _sessionRecorder;
    // During a recap moment the film stands elsewhere: the viewer's own
    // position is what counts.
    if (_recapHeld) {
      position = Duration(milliseconds: (_recap.viewerPosition * 1000).round());
    }
    final latest =
        position ??
        _nativeController?.currentPosition ??
        _playback?.value.position;
    if (latest != null && (_session?.canRecordPosition(latest) ?? false)) {
      recorder?.checkpoint(latest);
    }
    if (recorder != null) unawaited(recorder.flush());
  }

  VoidCallback? _detachCastTracks;

  void _retireNative() {
    _detachCastTracks?.call();
    _detachCastTracks = null;
    _checkpoint();
    unawaited(_androidEvents?.cancel());
    unawaited(_pipEvents?.cancel());
    unawaited(_castRequests?.cancel());
    unawaited(_recapRequests?.cancel());
    unawaited(_episodeRequests?.cancel());
    _episodeRequests = null;
    _androidEvents = null;
    _pipEvents = null;
    _castRequests = null;
    _recapRequests = null;
    final native = _nativeController;
    _nativeController = null;
    if (native != null) {
      unawaited(native.setAndroidPlayerRouteActive(false));
      // Unblock a pending platform mount before awaiting session disposal.
      final playback = _playback;
      if (playback is _SystemPlayerController) unawaited(playback.dispose());
      unawaited(native.dispose());
    }
  }

  /// The controller the session created, captured generically so the overlay
  /// works on both the real Android path and the test-injected path.
  VideoplaybackController? _playback;
  VideoplaybackTracks? _playbackTracks;
  PlayerControlsBloc? _controlsBloc;
  var _tickBridged = false;
  var _tracksRequested = false;

  /// Done once the session started in the app's languages; the overlay
  /// reads the tracks only then, so its menu shows what plays.
  Completer<void> _languagesSelected = Completer<void>();

  /// The audio the viewer had before the recap's moments switched to the
  /// app's audio language; switched back when the recap closes.
  int? _audioBeforeRecap;

  @override
  void didUpdateWidget(SystemVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _events?.onEvent = widget.onPlaybackEvent;
    if (oldWidget._showsCast != widget._showsCast) _syncCastButton();
    // useSharedOverlay is captured in the controller's `showNativeControls`
    // when it is built, so a flip needs a new controller: reusing the old one
    // would leave the plugin's native controls live underneath the shared
    // overlay, or strip them with nothing in their place.
    if (oldWidget.target != widget.target ||
        oldWidget.useSharedOverlay != widget.useSharedOverlay) {
      unawaited(_replace(++_request));
    }
  }

  /// Ends the current session's event sequence.
  ///
  /// A microtask later, not now: this runs from `dispose` and
  /// `didUpdateWidget`, where the widget tree is locked, and a host callback
  /// that rebuilds anything — the example's on-screen log does — would
  /// assert. The session being retired may still tick in between; those
  /// ticks belong to the same sequence and still precede the close.
  void _closeEvents() {
    final PlaybackEventEmitter? events = _events;
    _events = null;
    if (events != null) scheduleMicrotask(events.close);
  }

  Future<void> _replace(int request) async {
    _closeEvents();
    _disposeAds();
    _retireNative();
    final VideoplaybackSession? retiredSession = _session;
    await retiredSession?.dispose();
    if (!mounted ||
        request != _request ||
        !identical(_session, retiredSession)) {
      return;
    }
    _session = null;
    _nativeController = null;
    unawaited(_controlsBloc?.close() ?? Future<void>.value());
    _controlsBloc = null;
    _playback = null;
    _playbackTracks = null;
    _tickBridged = false;
    _tracksRequested = false;
    _languagesSelected = Completer<void>();
    _audioBeforeRecap = null;
    await _start();
  }

  Future<void> _start() async {
    // A highlight is a preview: no watch progress.
    final WatchProgressRecorder? recorder = widget.options.highlight == null
        ? widget.watchProgressRecorder
        : null;
    _sessionRecorder = recorder;
    _finishing = false;
    final PlaybackEventEmitter events = PlaybackEventEmitter(
      sourceId: switch (widget.target) {
        VideoplayerTrailerTarget(:final source) => source.id,
        VideoplayerSourceTarget(:final source) => source.id,
      },
      onEvent: widget.onPlaybackEvent,
    );
    _events = events;
    final Future<HlsMarkers> markers = _loadMarkers(
      _masterPlaylist(widget.target),
    );
    _signals
      ..onStarted = events.signalStarted
      ..onEnded = events.signalEnded
      ..position(null)
      ..signals = const <StreamSignal>[];
    _facts.value = const PlaybackFacts();
    _recap.abandon();
    _recap.reset();
    unawaited(
      markers.then((HlsMarkers found) {
        if (mounted && identical(_events, events)) {
          _signals.signals = found.signals;
        }
      }),
    );
    final PlayerHighlight? highlight = _highlight;
    _highlightPlayback = null;
    _muted.value = false;
    final HighlightGuard? guard = _guard = highlight == null
        ? null
        : HighlightGuard(
            highlight: highlight.signal,
            seek: (Duration position) {
              final VideoplaybackController? playback = _playback;
              if (playback == null) return;
              _signals.seeked(position);
              unawaited(
                playback is _SystemPlayerController
                    ? playback.seekNotBefore(position)
                    : playback.seekTo(position),
              );
            },
            pause: () => unawaited(_playback?.pause() ?? Future<void>.value()),
            play: () => unawaited(_playback?.play() ?? Future<void>.value()),
            loop: widget.options.loop,
            // The app's callback as it is now.
            onEnd: () => widget.options.highlight?.onEnd?.call(),
          );
    final AdBreakScheduler? ads = _setUpAds(events, markers);
    final VideoplaybackSession session = VideoplaybackSession(
      target: widget.target,
      // Only the highlight: from its start, unless the start position is
      // already inside it.
      startAt: highlight == null
          ? null
          : highlightStartAt(
              highlight.signal,
              resumePositionFor(widget.target),
            ),
      createController: _createAndCaptureController,
      onFinished: _finished,
      onFailure: _fail,
      onProgress: recorder == null
          ? null
          : (Duration position, Duration duration) {
              if (_recapHeld) return;
              recorder.report(position, duration: duration);
            },
      onInitialized: (VideoplaybackValue value) {
        // Before the first play, so not a sound of it is heard.
        if (highlight != null && highlight.muted) _setMuted(true);
        events.ready(position: value.position, duration: value.duration);
      },
      onValue: (VideoplaybackValue value) {
        // A recap moment plays: no events, ads, signals or end screen.
        if (_recapHeld) return;
        events.tick(value);
        final Duration? position = value.position;
        guard?.value(
          position: position,
          playing: value.isPlaying,
          paused: value.isPaused,
          completed: value.isCompleted,
        );
        if (ads != null && position != null && !value.isCompleted) {
          ads.contentPosition(position);
        }
        _updateAdCountdown(value);
        _signals.position(value.isCompleted ? null : position);
        _facts.value = PlaybackFacts(
          position: position,
          duration: value.duration,
          playing: value.isPlaying,
          ended: value.isCompleted,
        );
        _feedRecap();
      },
      // Android: the pre-roll plays before the content player loads (below).
      beforePlay: _prerollBeforeLoad ? null : ads?.beforeContent,
    );
    _session = session;
    if (ads != null && _prerollBeforeLoad) {
      // TVs (and some phones) have one hardware video decoder: while the
      // content player holds it, IMA's ad player gets none and shows a black
      // picture under its countdown. So the pre-roll plays first.
      await ads.beforeContent();
      if (!mounted || !identical(_session, session)) return;
    }
    await session.start();
    if (!mounted || !identical(_session, session)) return;
    final tracks = _playbackTracks;
    if (tracks != null) await _selectPreferredLanguages(tracks);
    if (!mounted || !identical(_session, session)) return;
    if (!widget.useSharedOverlay && tracks != null) {
      _detachCastTracks = context
          .getInheritedWidgetOfExactType<CastTrackScope>()
          ?.attach(tracks);
    }
    // Overlay mode needs a rebuild once the controller exists: unlike the
    // native-controls path, nothing else calls setState on the injected-
    // controller path, so the overlay would never be built.
    // So do the highlight's own controls.
    if ((widget.useSharedOverlay || _highlight != null) &&
        mounted &&
        identical(_session, session)) {
      setState(() {});
    }
  }

  /// The app's audio and subtitle languages, before the overlay reads the
  /// tracks and before a track handed back from Cast is restored (which
  /// wins). The subtitles only when subtitles are on and, under the TV
  /// overlay, the viewer has not picked any in the player before (the
  /// overlay applies that choice; the native controls never do).
  Future<void> _selectPreferredLanguages(VideoplaybackTracks tracks) async {
    final PlayerOptions options = widget.options;
    final bool viewerPicked =
        widget.useSharedOverlay &&
        (getSubtitlePreferenceStoreOrNull()?.hasPreference ?? false);
    try {
      await selectPreferredLanguages(
        tracks,
        audio: options.preferredAudioLanguage,
        subtitles: options.captions && !viewerPicked
            ? options.preferredSubtitleLanguage
            : null,
      );
    } on Object catch (error) {
      logPlayback('preferred languages failed', error: error);
    } finally {
      if (!_languagesSelected.isCompleted) _languagesSelected.complete();
    }
  }

  bool get _prerollBeforeLoad =>
      defaultTargetPlatform == TargetPlatform.android;

  /// The ads scheduler for a new session, or null without an ad tag. The
  /// markers are read from the manifest while the player starts.
  AdBreakScheduler? _setUpAds(
    PlaybackEventEmitter events,
    Future<HlsMarkers> markers,
  ) {
    _disposeAds();
    final PlayerAds? ads = widget.options.ads;
    // No ads while only the highlight plays (a preview).
    if (ads == null || _highlight != null) return null;
    final SystemPlayerAdHooks hooks = SystemPlayerAdHooks(
      adTagUrl: ads.adTagUrl,
      pauseContent: () => unawaited(_pauseForAd()),
      resumeContent: () => unawaited(_resumeAfterAd()),
      contentDuration: () => _playback?.value.duration,
      scheduler: () => _ads!,
    );
    final AdDriver driver;
    final AdDriver Function(SystemPlayerAdHooks)? create =
        widget.createAdDriver;
    if (create != null) {
      driver = create(hooks);
    } else {
      final ImaAdDriver ima = _imaDriver = ImaAdDriver(
        adTagUrl: hooks.adTagUrl,
        onPauseContent: hooks.pauseContent,
        onResumeContent: hooks.resumeContent,
        contentDuration: hooks.contentDuration,
        adBitrateKbps: imaAdBitrateKbps(widget.options.startBitrate),
      );
      driver = ima;
    }
    final AdBreakScheduler scheduler = AdBreakScheduler(
      ads: ads,
      driver: driver,
      onBreakStarted: events.adBreakStarted,
      onBreakEnded: events.adBreakEnded,
      // On AirPlay the video plays on the TV: no ads start then.
      suppressed: () => _nativeController?.isAirplayConnected ?? false,
    )..addListener(_onAdsChanged);
    _imaDriver?.scheduler = scheduler;
    _ads = scheduler;
    final Uri master = _masterPlaylist(widget.target);
    unawaited(
      ads.loadMarkers(() async {
        final Future<List<AdBreak>> Function(Uri)? load = widget.loadAdBreaks;
        if (load != null) return load(master);
        return (await markers).adBreaks;
      }),
    );
    return scheduler;
  }

  /// The stream's ad break markers and signals, read once per session from
  /// the playlist the native player loads.
  Future<HlsMarkers> _loadMarkers(Uri master) async {
    final Future<List<StreamSignal>> Function(Uri)? loadSignals =
        widget.loadSignals;
    if (loadSignals != null) {
      return (adBreaks: const <AdBreak>[], signals: await loadSignals(master));
    }
    final http.Client client = http.Client();
    try {
      return await loadHlsMarkers(client, master);
    } finally {
      client.close();
    }
  }

  /// Jumps to the end of the signal playback is in (the end of the content
  /// at most, which ends it).
  void _skipSignal() {
    final StreamSignal? signal = _signals.value;
    final VideoplaybackController? playback = _playback;
    if (signal == null || playback == null || (_ads?.inBreak ?? false)) {
      return;
    }
    final Duration? duration = playback.value.duration;
    final Duration target = duration != null && signal.end > duration
        ? duration
        : signal.end;
    _events?.seeked(playback.value.position ?? signal.start, target);
    _signals.skipped(signal, target);
    unawaited(
      playback is _SystemPlayerController
          ? playback.seekNotBefore(target)
          : playback.seekTo(target),
    );
  }

  /// The content stops for a mid-roll. On Android its player also lets go
  /// of the video decoder: on a TV with one, IMA's ad would have no picture.
  Future<void> _pauseForAd() async {
    final VideoplaybackController? playback = _playback;
    if (playback is _SystemPlayerController && _prerollBeforeLoad) {
      await playback.controller.releaseForAd();
    } else {
      await playback?.pause();
    }
  }

  Future<void> _resumeAfterAd() async {
    final VideoplaybackController? playback = _playback;
    if (playback is _SystemPlayerController && _prerollBeforeLoad) {
      await playback.controller.restoreAfterAd();
    }
    await playback?.play();
  }

  void _onAdsChanged() {
    if (mounted) setState(() {});
    _syncCastButton();
    _feedRecap();
    _updateAdCountdown(_lastValue, jumped: false);
  }

  /// The native Cast button: once a Cast device is found. On iOS, where it
  /// sits in the video, it is hidden during an ad break (as AVKit's controls
  /// are) and while the end screen or the app's overlay is up (they can
  /// shrink the video into a corner).
  bool get _castButtonShown =>
      widget._showsCast &&
      _highlight == null &&
      !_recap.isOpen &&
      !_episodesOpen &&
      !(defaultTargetPlatform == TargetPlatform.iOS &&
          ((_ads?.inBreak ?? false) || _overlay.active));

  void _syncCastButton() {
    unawaited(_nativeController?.setCastButtonVisible(_castButtonShown));
    _syncEpisodeButtons();
  }

  /// The notice before a mid-roll, from the latest position report. Hidden
  /// while paused or buffering, when the position jumped (a seek: the native
  /// controls do not report one otherwise), while scrubbing on TV, during an
  /// ad break and on AirPlay. A break seeked past is behind the position, so
  /// it has no notice.
  void _updateAdCountdown(VideoplaybackValue? value, {bool? jumped}) {
    final AdBreakScheduler? ads = _ads;
    _lastValue = value;
    final Duration? position = value?.position;
    final Duration? previous = _countdownPosition;
    if (jumped == null) _countdownPosition = position;
    final bool seeked =
        jumped ??
        (position != null &&
            previous != null &&
            (position < previous || position - previous > maxPlayStep));
    final PlayerControlsBloc? bloc = _controlsBloc;
    final bool scrubbing =
        bloc != null &&
        !bloc.isClosed &&
        (bloc.state.isScrubbing || bloc.state.isPreviewing);
    _adCountdown.value = ads == null || value == null
        ? null
        : adCountdownFor(
            enabled: widget.options.adCountdown,
            playing:
                value.isPlaying &&
                !value.isBuffering &&
                !value.isCompleted &&
                !seeked &&
                !scrubbing,
            inBreak: ads.inBreak || ads.adPlaying,
            remote: _nativeController?.isAirplayConnected ?? false,
            position: position,
            starts: ads.upcomingMidrolls,
            length: widget.options.adCountdownSeconds,
          );
  }

  void _disposeAds() {
    final AdBreakScheduler? ads = _ads;
    _adCountdown.value = null;
    _lastValue = null;
    _countdownPosition = null;
    _ads = null;
    _imaDriver = null;
    ads?.removeListener(_onAdsChanged);
    ads?.dispose();
  }

  Future<VideoplaybackController> _createAndCaptureController(
    VideoplayerTarget target,
  ) async {
    final VideoplaybackController controller =
        await (widget.createController ?? _createSystemController)(target);
    _playback = controller;
    // The cast is not redundant: the ternary's static type is the LUB of the
    // promoted type and Null, which drops back to VideoplaybackController?.
    _playbackTracks = controller is VideoplaybackTracks
        ? controller as VideoplaybackTracks
        : null;
    return controller;
  }

  Future<VideoplaybackController> _createSystemController(
    VideoplayerTarget target,
  ) async {
    final EYZFlowSource source = switch (target) {
      VideoplayerTrailerTarget(:final source) => source,
      VideoplayerSourceTarget(:final source) => source,
    };
    final bool isIOS = defaultTargetPlatform == TargetPlatform.iOS;
    final PlayerOptions options = widget.options;
    final Map<String, dynamic>? drmConfig = systemDrmConfigForTarget(
      target,
      isIOS: isIOS,
    );
    if (kDebugMode) {
      logPlayback(
        'source.prepare url=${source.hlsStreamUrl} (hls, '
        'drm ${drmConfig?['type'] ?? 'none'})',
      );
    }
    final NativeVideoPlayerController nativeController =
        NativeVideoPlayerController(
          id: _nextSystemPlayerId++,
          showNativeControls: _nativeControls,
          androidFullscreenRoute: !isIOS && _nativeControls,
          androidCloseLabel: streamingL10n.closePlayer,
          androidCastLabel: streamingL10n.castTo,
          allowsPictureInPicture:
              !isIOS && _nativeControls && options.pictureInPicture,
          canStartPictureInPictureAutomatically:
              !isIOS && _nativeControls && options.pictureInPicture,
          // The highlight loops itself (see [HighlightGuard]): the native
          // loop would play the whole film.
          enableLooping: options.loop && _highlight == null,
          // No AirPlay for a highlight: the TV would play the whole film.
          allowsExternalPlayback: options.airPlay && _highlight == null,
          mediaInfo: NativeVideoPlayerMediaInfo(
            title: source.title,
            artworkUrl: source.poster?.toString(),
          ),
        );
    // Load-bearing: NativeVideoPlayerController.initialize() (below, in
    // _SystemPlayerController.initialize) blocks on a platform-view-creation
    // callback that only fires once NativeVideoPlayer is mounted. This
    // setState mounts it before VideoplaybackSession goes on to await
    // initialize() -- do not move this into _start()/gate it behind a
    // "ready" flag, that reintroduces the deadlock fixed in a9c4adeb (no
    // test catches it: the fake controllers used in tests have no
    // platform-view dependency).
    if (mounted) {
      setState(() => _nativeController = nativeController);
    } else {
      _nativeController = nativeController;
    }
    _androidEvents = nativeController.androidPlaybackEvents.listen((event) {
      if (!mounted || !identical(_nativeController, nativeController)) return;
      _checkpoint(event.position);
      if (event.closed) {
        context.read<VideoplayerFeatureBloc>().add(
          const VideoplayerFeaturePlaybackFinished(),
        );
      }
    });
    _castRequests = nativeController.castRequests.listen((position) {
      if (!mounted || !identical(_nativeController, nativeController)) return;
      widget.onCastRequested?.call(position);
    });
    if (widget._showsCast) {
      unawaited(nativeController.setCastButtonVisible(_castButtonShown));
    }
    _recapRequests = nativeController.recapRequests.listen((_) {
      if (!mounted || !identical(_nativeController, nativeController)) return;
      final RecapOffer? offer = _recap.offer;
      if (offer != null) unawaited(_recap.open(offer.kind));
    });
    _episodeRequests = nativeController.episodeRequests.listen((request) {
      if (!mounted || !identical(_nativeController, nativeController)) return;
      switch (request) {
        case EpisodeButtonRequest.next:
          _episodes?.playNext();
        case EpisodeButtonRequest.episodes:
          _openEpisodes();
      }
    });
    _syncEpisodeButtons();
    _pipEvents = nativeController.isPipEnabledStream.listen((enabled) {
      if (!mounted || !identical(_nativeController, nativeController)) return;
      context.read<VideoplayerFeatureBloc>().add(
        VideoplayerFeaturePictureInPictureChanged(enabled),
      );
    });
    return _SystemPlayerController(
      nativeController,
      url: source.hlsStreamUrl.toString(),
      drmConfig: drmConfig,
      startBitrate: validStartBitrate(widget.options.startBitrate),
      keepStartQuality: widget.options.keepStartQuality,
      loadStartVariant: widget.loadStartVariant,
    );
  }

  void _finished() {
    // A highlight that runs to the film's end ends there: [HighlightGuard]
    // pauses it, and the player stays.
    if (_highlight != null) return;
    // Recorded before the bloc tears the session down, so the completion is
    // written even though the view is about to go away.
    _sessionRecorder?.finish();
    final AdBreakScheduler? ads = _ads;
    if (ads == null) {
      _closeUnlessEndScreen();
      return;
    }
    // A VMAP's post-roll plays before the player closes.
    if (_finishing) return;
    _finishing = true;
    unawaited(ads.contentCompleted().whenComplete(_closeUnlessEndScreen));
  }

  /// At the end of the film: the player stays on the end screen when there is
  /// one; it closes from there (Close, Back, or a picked film).
  void _closeUnlessEndScreen() {
    if (mounted && endScreenAtTheEnd(context)) return;
    _close();
  }

  void _close() {
    if (mounted) {
      context.read<VideoplayerFeatureBloc>().add(
        const VideoplayerFeaturePlaybackFinished(),
      );
    }
  }

  void _fail(String message) {
    // A startup timeout or a load that threw never reaches a tick, so the
    // failure is reported from here; one a tick already reported is not
    // repeated.
    _events?.error(message);
    unawaited(_nativeController?.setAndroidPlayerRouteActive(false));
    _checkpoint();
    if (mounted) {
      context.read<VideoplayerFeatureBloc>().add(
        VideoplayerFeatureSourceFailed(message),
      );
    }
  }

  @override
  void dispose() {
    _request++;
    final ValueNotifier<bool>? cover = _chromeCover;
    scheduleMicrotask(() {
      try {
        cover?.value = false;
      } on FlutterError {
        // The view went away with the player.
      }
    });
    _recap.removeListener(_onRecapChanged);
    _recap.dispose();
    _recapEpisodes.removeListener(_onRecapEpisodesChanged);
    _recapEpisodes.dispose();
    _recapShow?.dispose();
    _recapShow = null;
    _recapOfferNode.dispose();
    _signals.removeListener(_feedRecap);
    _signals.dispose();
    _overlay.removeListener(_onOverlayChanged);
    _overlay.dispose();
    _facts.dispose();
    _muted.dispose();
    _disposeAds();
    _closeEvents();
    _retireNative();
    unawaited(_session?.dispose() ?? Future<void>.value());
    unawaited(_controlsBloc?.close() ?? Future<void>.value());
    // Independently of the session's disposal chain above: if we're torn
    // down before the native side's first activity event arrives,
    // VideoplaybackSession awaits a startup future that never resolves, so
    // its own call to controller.dispose() (and therefore
    // nativeController.dispose()) is never reached. Disposing the raw
    // controller here guarantees the native player, its event-channel
    // subscription, and its WidgetsBinding observer are cleaned up either
    // way. NativeVideoPlayerController.dispose() is _isDisposed-guarded and
    // idempotent, so this is safe even when the session's own path succeeds.
    unawaited(_nativeController?.dispose());
    _adCountdown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final NativeVideoPlayerController? controller = _nativeController;
    // Keyed by controller id: NativeVideoPlayer caches its platform view for
    // the life of its State and ignores a controller change in its own
    // didUpdateWidget, so without this key a target-change swap (see
    // _replace) would reuse the old platform view and the new controller's
    // initialize() would hang waiting for onPlatformViewCreated.
    final Widget surface = controller == null
        // In overlay mode a test-injected controller has no platform view, so
        // a black fill stands in — the same shape as the Tizen path.
        ? (widget.useSharedOverlay
              ? const ColoredBox(color: Colors.black)
              : const Center(child: PlayerLoadingIndicator()))
        : SizedBox.expand(
            child: NativeVideoPlayer(
              key: ValueKey<int>(controller.id),
              controller: controller,
            ),
          );

    final bool inAdBreak = _ads?.inBreak ?? false;
    // The surface with the end screen or the app's overlay over it; it can
    // shrink the surface into a corner. Always present, so the platform view
    // keeps its place in the tree.
    final RecapShow? show = _recapShow;
    final bool episodeMoments = show != null && show.session.episodes;
    final Widget layered = PlayerOverlayLayer(
      surface: surface,
      // Recap with video: the backdrop under the surface, which lies on the
      // front photo. A season recap's episode moments play on the second
      // player there instead, and the film stays out of sight.
      below: show != null && show.session.video
          ? episodeMoments
                ? _episodeMomentsLayer(show)
                : RecapBackdrop(show: show, theme: widget.options.controlsTheme)
          : null,
      surfaceRect: episodeMoments ? _filmAway : show?.surfaceRect,
      signal: _signals,
      facts: _facts,
      inAdBreak: inAdBreak,
      state: _overlay,
      theme: widget.options.controlsTheme,
      remote: widget.useSharedOverlay,
      controls: PlayerOverlayControls(
        skip: _skipSignal,
        seek: (Duration position) {
          _signals.seeked(position);
          unawaited(_playback?.seekTo(position) ?? Future<void>.value());
        },
        play: () => unawaited(_playback?.play() ?? Future<void>.value()),
        pause: () => unawaited(_playback?.pause() ?? Future<void>.value()),
        dismiss: () {},
      ),
    );
    // Over the controls: during an ad break it takes the input.
    final Widget? adLayer = switch ((_ads, _imaDriver)) {
      (final AdBreakScheduler ads, final ImaAdDriver driver) => AdLayer(
        scheduler: ads,
        driver: driver,
      ),
      _ => null,
    };
    // Over the video and the controls, never focusable: on TV it stays up
    // while the controls are hidden. Switched off without a reload.
    final bool skipButtons =
        widget.options.skipButtons && !_overlay.active && _highlight == null;
    final Widget? countdown = _ads != null && widget.options.adCountdown
        ? AdCountdownNotice(
            seconds: _adCountdown,
            liftedBy: skipButtons ? _signals : null,
          )
        : null;

    final Widget? slideshow = show == null
        ? null
        : RecapSlideshow(
            key: ValueKey<RecapShow>(show),
            show: show,
            onClose: () => unawaited(_recap.close()),
            moments: _recap.sessionMoments,
            theme: widget.options.controlsTheme,
            remote: widget.useSharedOverlay,
            viewerPosition: _recap.viewerPosition,
            onSoundChanged: _recap.soundChanged,
          );
    final RecapOffer? offer = _recap.offer;
    final Widget? recapButton =
        offer != null && offer.button && show == null && !inAdBreak
        ? _recapOfferButton(offer)
        : null;
    final EpisodesScopeData? episodes = _episodes;
    final Widget? episodesPanel =
        _episodesOpen && episodes != null && show == null && !inAdBreak
        ? EpisodesPanel(
            episodes: episodes.episodes,
            current: episodes.current,
            seriesTitle: episodes.seriesTitle,
            language: episodes.language,
            theme: widget.options.controlsTheme,
            remote: widget.useSharedOverlay,
            onSelect: _pickEpisode,
            onClose: _closeEpisodes,
          )
        : null;

    if (!widget.useSharedOverlay) {
      // The Cast button is native (over AVKit's controls on iOS, on the
      // fullscreen route on Android). One Stack from the first frame, surface
      // at index 0, so the ads appearing never re-parent the platform view.
      final VideoplaybackController? playback = _playback;
      final HighlightPlaybackController? highlightPlayback = playback == null
          ? null
          : _highlightView(playback);
      return Stack(
        fit: StackFit.expand,
        children: <Widget>[
          layered,
          if (highlightPlayback != null)
            HighlightControls(
              controller: highlightPlayback,
              muted: _muted,
              onSound: (bool on) => _setMuted(!on),
              theme: widget.options.controlsTheme,
            ),
          if (skipButtons && !inAdBreak)
            SkipSignalButton(
              signal: _signals,
              onSkip: _skipSignal,
              theme: widget.options.controlsTheme,
              types: widget.options.skipButtonTypes,
            ),
          ?recapButton,
          ?adLayer,
          ?countdown,
          ?episodesPanel,
          ?slideshow,
        ],
      );
    }

    // One Stack from the first frame, surface always at index 0: moving the
    // NativeVideoPlayer under a new parent once the controls became ready
    // disposed its platform view and created another, while the plugin
    // controller kept addressing the first view id — every view-routed call
    // after that (subtitle tracks, track selection, dispose) failed NO_VIEW.
    final Widget? controls = _buildControls(context);
    final bool highlight = _highlight != null;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        layered,
        if (controls != null)
          // Hidden and out of the remote's reach during an ad break: no
          // focus, so no seek, no track panel. Kept alive for after it.
          Visibility(
            visible: !inAdBreak,
            maintainState: true,
            child: ExcludeFocus(
              excluding: inAdBreak,
              child: HighlightVolumeKeys(
                enabled: highlight,
                muted: _muted,
                onSoundOn: () => _setMuted(false),
                child: controls,
              ),
            ),
          ),
        ?countdown,
        ?adLayer,
        ?episodesPanel,
        ?slideshow,
      ],
    );
  }

  /// The recap's backdrop with the second player's view on the front photo
  /// (out of sight between moments), for a season recap's episode moments.
  Widget _episodeMomentsLayer(RecapShow show) {
    final NativeVideoPlayerController? second = _recapEpisodes.controller;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        RecapBackdrop(show: show, theme: widget.options.controlsTheme),
        if (second != null)
          ValueListenableBuilder<Rect?>(
            valueListenable: show.surfaceRect,
            builder: (BuildContext context, Rect? rect, Widget? view) {
              final Rect at = rect ?? const Rect.fromLTWH(-20000, 0, 1280, 720);
              return Stack(
                children: <Widget>[
                  Positioned.fromRect(
                    rect: at,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(
                        widget.options.controlsTheme.radius * 0.5,
                      ),
                      child: view,
                    ),
                  ),
                ],
              );
            },
            child: NativeVideoPlayer(
              key: ValueKey<String>('eyzflow-recap-episode-${second.id}'),
              controller: second,
            ),
          ),
      ],
    );
  }

  /// The Recap button over the video, shaped like the skip button. On TV it
  /// takes the remote's focus while the controls are hidden.
  Widget _recapOfferButton(RecapOffer offer) {
    final ({String label, String tooltip}) labels = _recap.labelsFor(offer);
    return RecapOfferButton(
      key: ValueKey<RecapOffer>(offer),
      label: labels.label,
      tooltip: labels.tooltip,
      prominent: offer.prominent,
      theme: widget.options.controlsTheme,
      onPressed: () => unawaited(_recap.open(offer.kind)),
    );
  }

  Widget? _buildControls(BuildContext context) {
    final VideoplaybackController? playback = _playback;
    final VideoplaybackTracks? tracks = _playbackTracks;
    if (playback == null || tracks == null) return null;

    // While only the highlight plays, the controls see its seek bar.
    final VideoplaybackController seen = _highlightView(playback) ?? playback;
    final PlayerControlsBloc bloc = _ensureControlsBloc(seen, tracks);
    _bridgeTick(seen, bloc);
    unawaited(_loadTracksOnce(tracks, bloc));

    final EYZFlowSource source = switch (widget.target) {
      VideoplayerTrailerTarget(:final source) => source,
      VideoplayerSourceTarget(:final source) => source,
    };
    final String title = source.title;

    return BlocProvider<PlayerControlsBloc>.value(
      value: bloc,
      child: PlayerControls(
        title: title,
        thumbnailsUrl: source.thumbnailsUrl,
        thumbnailOffset: _highlight?.signal.start ?? Duration.zero,
        // The same exit Tizen takes: the feature Bloc owns closing the
        // player, so both TV paths leave through one door.
        onBack: () => _closeFromControls(context),
        theme: widget.options.controlsTheme,
        showControls: widget.options.controls,
        signal: _signals,
        onSkipSignal: _skipSignal,
        skipButton:
            widget.options.skipButtons &&
            !_overlay.active &&
            _highlight == null,
        skipButtonTypes: widget.options.skipButtonTypes,
        recap: _tvRecapEntry(),
        episodes: tvEpisodesEntry(_episodes, onOpen: _openEpisodes),
        suspended: _recap.isOpen || _episodesOpen,
      ),
    );
  }

  /// The Recap button in the TV controls' bottom row, and over the video
  /// while they are hidden.
  PlayerControlsRecap? _tvRecapEntry() {
    // Only the highlight plays: no recap; "Turn sound on" while muted.
    if (_highlight != null) {
      return highlightSoundEntry(
        muted: _muted.value,
        onSoundOn: () => _setMuted(false),
      );
    }
    final RecapOffer? offer = _recap.offer;
    if (offer == null || _recap.isOpen) return null;
    final ({String label, String tooltip}) labels = _recap.labelsFor(offer);
    return PlayerControlsRecap(
      label: labels.label,
      tooltip: labels.tooltip,
      button: offer.button,
      prominent: offer.prominent,
      onOpen: () => unawaited(_recap.open(offer.kind)),
    );
  }

  void _closeFromControls(BuildContext context) {
    context.read<VideoplayerFeatureBloc>().add(
      const VideoplayerFeaturePlaybackFinished(),
    );
  }

  PlayerControlsBloc _ensureControlsBloc(
    VideoplaybackController playback,
    VideoplaybackTracks tracks,
  ) => _controlsBloc ??= PlayerControlsBloc(
    controller: playback,
    tracks: tracks,
    subtitlePreferenceStore: getSubtitlePreferenceStoreOrNull(),
    hidesWhenIdle: widget.options.autoHideControls,
    // Playback starts on its own: the film opens without the overlay,
    // unless the config keeps the controls up.
    startsHidden: widget.options.autoHideControls,
    captions: widget.options.captions,
    onSeeked: (Duration from, Duration to) {
      // On the highlight's seek bar: reported in the film's time.
      final StreamSignal? highlight = _highlight?.signal;
      if (highlight != null) {
        from = highlightToStream(highlight, from);
        to = highlightToStream(highlight, to);
      }
      _events?.seeked(from, to);
      // A seek by the viewer ends a skip: back in the intro, the button
      // shows again.
      _signals.seeked(to);
    },
    onAudioTrackChanged: _events?.audioTrackChanged,
    onSubtitleTrackChanged: _events?.subtitleTrackChanged,
  );

  /// Bridges the controller's ticks into the Bloc through the package's own
  /// contract — no plugin type reaches this widget, so a test fake drives it
  /// exactly as the real adapter does. Separate from the
  /// [VideoplaybackSession] listener that records watch progress, so neither
  /// disturbs the other.
  ///
  /// The native player reports buffering, not playing, for a moment after
  /// every seek. Play/pause follows the viewer's intent instead: only a real
  /// pause, the end or an error turns it to Play, so the icon does not flip
  /// to Play and back each time a seek lands.
  void _bridgeTick(VideoplaybackController playback, PlayerControlsBloc bloc) {
    if (_tickBridged) return;
    _tickBridged = true;
    var playing = false;
    playback.addListener((VideoplaybackValue value) {
      if (bloc.isClosed || _recapHeld) return;
      if (value.isPlaying) {
        playing = true;
      } else if (value.isPaused ||
          value.isCompleted ||
          value.errorMessage != null) {
        playing = false;
      }
      final Duration? position = value.position;
      final Duration? duration = value.duration;
      if (position == null || duration == null) return;
      bloc.add(
        PlayerControlsValueTicked(
          position: position,
          duration: duration,
          isPlaying: playing,
        ),
      );
      bloc.add(PlayerControlsBufferingChanged(value.isBuffering));
    });
  }

  Future<void> _loadTracksOnce(
    VideoplaybackTracks tracks,
    PlayerControlsBloc bloc,
  ) async {
    if (_tracksRequested) return;
    _tracksRequested = true;
    final Completer<void> selected = _languagesSelected;
    await selected.future;
    if (!mounted || bloc.isClosed || !identical(selected, _languagesSelected)) {
      return;
    }
    final annotated = await annotateHlsTracks(
      _masterPlaylist(widget.target),
      await tracks.audioTracks(),
      await tracks.textTracks(),
    );
    if (!mounted || bloc.isClosed) return;
    bloc.add(
      PlayerControlsTracksLoaded(
        audioTracks: annotated.audio,
        textTracks: annotated.text,
        forcedTextTracks: annotated.forcedText,
      ),
    );
  }
}

/// What the recap may do with [SystemVideoPlayer]'s film.
final class _SystemRecapHost implements RecapPlaybackHost {
  _SystemRecapHost(this._player);

  final _SystemVideoPlayerState _player;

  @override
  double? get position {
    final Duration? at =
        _player._nativeController?.currentPosition ??
        _player._playback?.value.position;
    return at == null ? null : at.inMilliseconds / 1000;
  }

  @override
  Future<void> pause() => _player._playback?.pause() ?? Future<void>.value();

  @override
  Future<void> play() => _player._playback?.play() ?? Future<void>.value();

  @override
  void recapWillOpen() => _player._recapWillOpen();

  @override
  void recapDidClose() => _player._recapDidClose();

  @override
  RecapMomentPlayer? get moments =>
      _player._playback == null ? null : _player._recapMoments;

  /// Android phones and tablets only. TVs (Android TV) often have a single
  /// secure decoder, held by the paused film, so a season recap keeps its
  /// stills there; iOS keeps them too until a second AVPlayer with FairPlay
  /// has been tried on a device.
  @override
  RecapMomentPlayer? get episodeMoments =>
      _player.widget.useSharedOverlay ||
          _player._playback == null ||
          defaultTargetPlatform != TargetPlatform.android
      ? null
      : _player._recapEpisodes;
}

/// What [SystemVideoPlayer] gives an ads driver: the tag, and the content
/// player to pause and resume around an ad break.
final class SystemPlayerAdHooks {
  const SystemPlayerAdHooks({
    required this.adTagUrl,
    required this.pauseContent,
    required this.resumeContent,
    required this.contentDuration,
    required this.scheduler,
  });

  final String adTagUrl;
  final VoidCallback pauseContent;
  final VoidCallback resumeContent;
  final Duration? Function() contentDuration;

  /// The scheduler the driver reports the SDK's answers to.
  final AdBreakScheduler Function() scheduler;
}

Uri _masterPlaylist(VideoplayerTarget target) => switch (target) {
  VideoplayerTrailerTarget(:final source) => source.hlsStreamUrl,
  VideoplayerSourceTarget(:final source) => source.hlsStreamUrl,
};

/// Adapts [NativeVideoPlayerController] to the package's plugin-agnostic
/// playback contract, including track discovery and selection so the shared
/// controls overlay can drive it on Android TV. On phones and tablets the
/// plugin's own native UI is shown instead and these members go unused — they
/// cost nothing when idle.
final class _SystemPlayerController
    implements VideoplaybackController, VideoplaybackTracks {
  _SystemPlayerController(
    this.controller, {
    required this.url,
    required this.drmConfig,
    this.startBitrate,
    this.keepStartQuality = false,
    this.loadStartVariant,
  }) {
    if (_isAndroid) {
      _startupObserver = _AndroidStartupIntent();
    }
  }

  bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;
  _AndroidStartupIntent? _startupObserver;
  int? _startupRevision;
  bool _startupCancelled = false;
  bool _firstPlay = true;
  bool _disposed = false;
  final _disposal = Completer<void>();

  final NativeVideoPlayerController controller;
  final String url;
  final Map<String, dynamic>? drmConfig;

  /// Where adaptive playback starts (EYF-1003); null: the native player's
  /// own start.
  final int? startBitrate;

  /// iOS: the start playlist leaves the low qualities out until playback
  /// stands still for [startFloorPatience] (`keepStartQuality`).
  final bool keepStartQuality;
  final Future<HlsStartVariant?> Function(Uri master, int startBitrate)?
  loadStartVariant;

  /// Watches the floored start; null once the full playlist plays.
  Timer? _floorTimer;

  /// [play] was called, and [pause] not since.
  bool _playRequested = false;

  /// The full playlist replaced the floored one and is ready.
  final Completer<void> _fullPlaylistLoaded = Completer<void>();

  /// Last activity-event error, if any. The plugin exposes no synchronous
  /// "last error" getter, unlike `video_player_avplay`'s
  /// `VideoPlayerValue.errorDescription`, so this caches it from the
  /// activity listener instead.
  String? _lastErrorMessage;

  final Map<void Function(VideoplaybackValue), _ListenerBinding> _listeners =
      <void Function(VideoplaybackValue), _ListenerBinding>{};

  @override
  VideoplaybackValue get value => VideoplaybackValue(
    isCompleted: controller.activityState == PlayerActivityState.completed,
    errorMessage: _lastErrorMessage,
    position: controller.currentPosition,
    duration: controller.duration > Duration.zero ? controller.duration : null,
    isPlaying: controller.activityState == PlayerActivityState.playing,
    isBuffering: controller.activityState == PlayerActivityState.buffering,
    isPaused: controller.activityState == PlayerActivityState.paused,
  );

  @override
  Future<void> initialize() async {
    await Future.any([controller.initialize(), _disposal.future]);
    if (_disposed) return;
    if (_isAndroid) {
      _startupRevision = await controller.getAndroidPlaybackIntentRevision();
      _startupCancelled = _startupObserver?.cancelled ?? false;
      _startupObserver?.dispose();
      _startupObserver = null;
      if (_disposed) return;
      await controller.setAndroidPlayerRouteActive(true);
    }
    if (_disposed) return;
    final int? bitrate = startBitrate;
    String? startPlaylist;
    // AVPlayer only starts on the playlist's first variant: move the one to
    // start on there. Without the playlist, iOS keeps its own start.
    var start = bitrate != null;
    if (bitrate != null && defaultTargetPlatform == TargetPlatform.iOS) {
      final Uri master = Uri.parse(url);
      final HlsStartVariant? variant = await Future.any([
        (loadStartVariant ?? _loadStartVariant)(master, bitrate),
        _disposal.future.then((_) => null),
      ]);
      if (_disposed) return;
      start = variant != null;
      startPlaylist = variant?.playlist;
    }
    if (keepStartQuality && startPlaylist != null) _watchStartFloor();
    await Future.any([
      controller.load(
        url: url,
        drmConfig: drmConfig,
        startBitrate: start ? bitrate : null,
        startPlaylist: startPlaylist,
      ),
      _disposal.future,
      // The native load answers once its item is ready, which a replaced
      // item never is: the full playlist's load stands in for it.
      _fullPlaylistLoaded.future,
    ]);
  }

  Future<HlsStartVariant?> _loadStartVariant(Uri master, int bitrate) =>
      loadHlsStartVariant(
        master,
        startBitrate: bitrate,
        floor: keepStartQuality ? startQualityFloor : null,
      );

  /// The floored start playlist not moving for [startFloorPatience] while
  /// it should play (starting, or after a drop in speed) gets the full
  /// playlist. Read from the position, not from buffering events: AVPlayer
  /// also waits with data in its buffer, while switching quality, and the
  /// plugin reports buffering only once the buffer is empty.
  void _watchStartFloor() {
    var last = controller.currentPosition;
    var lastState = controller.activityState;
    var still = 0;
    _floorTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final Duration position = controller.currentPosition;
      final PlayerActivityState state = controller.activityState;
      if (position != last || state != lastState || !_wantsToPlay(state)) {
        last = position;
        lastState = state;
        still = 0;
        return;
      }
      still++;
      if (still >= startFloorPatience.inSeconds) unawaited(_dropStartFloor());
    });
  }

  /// Should be moving: asked to play (and not paused since), or still
  /// loading the start (no duration yet: the app plays once it is ready),
  /// and not paused, ended or failed on its own.
  bool _wantsToPlay(PlayerActivityState state) =>
      (_playRequested || controller.duration == Duration.zero) &&
      switch (state) {
        PlayerActivityState.paused ||
        PlayerActivityState.completed ||
        PlayerActivityState.stopped ||
        PlayerActivityState.error ||
        PlayerActivityState.idle => false,
        _ => true,
      };

  void _stopStartFloorWatch() {
    _floorTimer?.cancel();
    _floorTimer = null;
  }

  /// Plays on from the full playlist, at the same position.
  Future<void> _dropStartFloor() async {
    _stopStartFloorWatch();
    if (_disposed) return;
    logPlayback('native_player start floor dropped');
    await Future.any([
      controller.load(
        url: url,
        drmConfig: drmConfig,
        startAt: controller.currentPosition,
        force: true,
      ),
      _disposal.future,
    ]);
    if (!_fullPlaylistLoaded.isCompleted) _fullPlaylistLoaded.complete();
    // Still starting up: the first play is yet to come.
    if (_disposed || !_playRequested) return;
    await controller.play();
  }

  /// Refreshed on enumeration. Cached because selection addresses the plugin's
  /// own track object, and re-fetching the whole list on every selection is a
  /// needless native round trip. Safe here, unlike on the AVPlay adapter:
  /// these are read only after initialize() and load() have completed.
  List<NativeVideoPlayerAudioTrack>? _nativeAudioTracks;
  List<NativeVideoPlayerSubtitleTrack>? _nativeTextTracks;

  @override
  int? selectedAudioTrackId;

  @override
  int? selectedTextTrackId;

  @override
  Future<List<PlayerAudioTrack>> audioTracks() async {
    final List<NativeVideoPlayerAudioTrack> tracks = _nativeAudioTracks =
        await controller.getAvailableAudioTracks();
    selectedAudioTrackId = systemSelectedIndex(
      tracks,
      (NativeVideoPlayerAudioTrack t) => t.isSelected,
      (NativeVideoPlayerAudioTrack t) => t.index,
    );
    return systemAudioTracks(tracks);
  }

  @override
  Future<List<PlayerTextTrack>> textTracks() async {
    final List<NativeVideoPlayerSubtitleTrack> tracks = _nativeTextTracks =
        await controller.getAvailableSubtitleTracks();
    // A forced track the player picked on its own is not a subtitle choice:
    // the menu shows Off.
    selectedTextTrackId = systemSelectedIndex(
      tracks,
      (NativeVideoPlayerSubtitleTrack t) => t.isSelected && !t.isForced,
      (NativeVideoPlayerSubtitleTrack t) => t.index,
    );
    return systemTextTracks(tracks);
  }

  @override
  Future<bool> selectAudioTrack(int trackId) async {
    final NativeVideoPlayerAudioTrack? track = _nativeAudioTracks
        ?.cast<NativeVideoPlayerAudioTrack?>()
        .firstWhere(
          (NativeVideoPlayerAudioTrack? t) => t?.index == trackId,
          orElse: () => null,
        );
    if (track == null) return false;
    await controller.setAudioTrack(track);
    selectedAudioTrackId = trackId;
    return true;
  }

  @override
  Future<bool> selectTextTrack(int? trackId) async {
    if (trackId == null) {
      // Unlike the AVPlay adapter, this plugin has a real "off".
      await controller.setSubtitleTrack(NativeVideoPlayerSubtitleTrack.off());
      selectedTextTrackId = null;
      return true;
    }
    final NativeVideoPlayerSubtitleTrack? track = _nativeTextTracks
        ?.cast<NativeVideoPlayerSubtitleTrack?>()
        .firstWhere(
          (NativeVideoPlayerSubtitleTrack? t) => t?.index == trackId,
          orElse: () => null,
        );
    if (track == null) return false;
    await controller.setSubtitleTrack(track);
    selectedTextTrackId = trackId;
    return true;
  }

  @override
  Future<void> play() async {
    if (_disposed) return;
    _playRequested = true;
    if (_isAndroid && _firstPlay) {
      _firstPlay = false;
      if (!_startupCancelled && _startupRevision != null) {
        await controller.playIfAndroidIntentUnchanged(_startupRevision!);
      }
      return;
    }
    await controller.play();
  }

  @override
  Future<void> pause() {
    _playRequested = false;
    return controller.pause();
  }

  @override
  Future<void> seekTo(Duration position) => controller.seekTo(position);

  /// A seek that never lands before [position], for skipping a signal.
  Future<void> seekNotBefore(Duration position) =>
      controller.seekTo(position, notBefore: true);

  @override
  void addListener(void Function(VideoplaybackValue) listener) {
    // Registering the same listener twice without an intervening
    // removeListener would otherwise silently overwrite its binding below,
    // orphaning the first StreamSubscription and its native activity
    // listener (leaked). Not currently reachable via VideoplaybackSession
    // (registers once, removes before disposing), but keep the adapter safe
    // standalone.
    if (_listeners.containsKey(listener)) return;

    void onActivity(PlayerActivityEvent event) {
      if (event.state == PlayerActivityState.error) {
        final String message =
            (event.data?['message'] as String?) ??
            streamingL10n.nativePlayerErrorNoDescription;
        if (message != _lastErrorMessage) {
          _lastErrorMessage = message;
          // Reported once, as `playback failed`, by VideoplaybackSession.
          logPlayback('native_player failed');
        }
      }
      listener(value);
    }

    final StreamSubscription<Duration> position = controller.positionStream
        .listen((Duration _) => listener(value));
    controller.addActivityListener(onActivity);
    _listeners[listener] = (position: position, activity: onActivity);
  }

  @override
  void removeListener(void Function(VideoplaybackValue) listener) {
    final _ListenerBinding? binding = _listeners.remove(listener);
    if (binding == null) return;
    unawaited(binding.position.cancel());
    controller.removeActivityListener(binding.activity);
  }

  @override
  Future<void> dispose() {
    if (_disposed) return Future<void>.value();
    _disposed = true;
    _disposal.complete();
    _stopStartFloorWatch();
    _startupObserver?.dispose();
    _startupObserver = null;
    unawaited(controller.setAndroidPlayerRouteActive(false));
    // Defense in depth: clean up any binding still registered in case
    // removeListener was never called for it.
    for (final _ListenerBinding binding in _listeners.values) {
      unawaited(binding.position.cancel());
      controller.removeActivityListener(binding.activity);
    }
    _listeners.clear();
    return controller.dispose();
  }
}

/// Cancels startup intent only while the native owner has not initialized.
/// It never resumes playback or drives the native visibility policy.
class _AndroidStartupIntent with WidgetsBindingObserver {
  _AndroidStartupIntent() {
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) {
      cancelled = true;
    }
  }
  bool cancelled = false;
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      cancelled = true;
      dispose();
    }
  }

  void dispose() => WidgetsBinding.instance.removeObserver(this);
}
