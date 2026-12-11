import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/source.dart';
import '../native/native_video_player.dart';
import '../native/src/services/hls_start_variant.dart';
import '../recap/recap_controller.dart';
import '../recap/recap_rules.dart';
import 'player_log.dart';

/// A season recap's moments (EYF-542): each slide plays its moment of the
/// earlier episode it names (`&s=`) on a second, bare native player laid
/// over the front photo, from that episode's own stream.
///
/// No playback session, analytics, watch progress or royalties: nothing
/// listens to this player but the recap. At most 720p, muted unless the
/// viewer turned the recap's sound on. Its licence is asked with the film's
/// DRM access token (the viewer's authorization) at that episode's licence
/// servers. An episode that refuses, fails or shows no frame within
/// [startTimeout] keeps the slide's still, and the recap goes on; a stream
/// that failed to load is not tried again in this recap.
///
/// The film's own player stays paused at the viewer's position meanwhile.
/// While [controller] is set, the host mounts its view (see
/// `SystemVideoPlayer`).
final class RecapEpisodePlayer extends ChangeNotifier
    implements RecapMomentPlayer {
  RecapEpisodePlayer({
    required this.drmConfigFor,
    required this.newId,
    this.startTimeout = const Duration(seconds: 5),
    this.startBitrate,
    NativeVideoPlayerController Function(int id)? create,
    @visibleForTesting
    Future<HlsStartVariant?> Function(Uri master, int startBitrate)?
    loadStartVariant,
  }) : _create = create ?? _bareController,
       _loadStartVariant = loadStartVariant ?? _loadRecapStartVariant;

  /// The DRM config for an episode's stream (null: clear).
  final Map<String, dynamic>? Function(String streamId) drmConfigFor;

  /// A controller id no other player uses.
  final int Function() newId;
  final Duration startTimeout;
  final NativeVideoPlayerController Function(int id) _create;

  /// The film's `startBitrate` (EYF-1003), read at each episode's load, so a
  /// moment starts sharp: Android at that bandwidth, iOS on the highest
  /// variant at or below it and no taller than the recap's 720p.
  final int? Function()? startBitrate;
  final Future<HlsStartVariant?> Function(Uri master, int startBitrate)
  _loadStartVariant;

  /// Within the slide's [startTimeout]: a slow playlist keeps iOS's start.
  static Future<HlsStartVariant?> _loadRecapStartVariant(
    Uri master,
    int startBitrate,
  ) => loadHlsStartVariant(
    master,
    startBitrate: startBitrate,
    maxHeight: recapVideoMaxHeight,
    timeout: const Duration(seconds: 2),
  );

  static NativeVideoPlayerController _bareController(int id) =>
      NativeVideoPlayerController(
        id: id,
        showNativeControls: false,
        androidFullscreenRoute: false,
        allowsPictureInPicture: false,
        canStartPictureInPictureAutomatically: false,
        allowsExternalPlayback: false,
        lockToLandscape: false,
      );

  NativeVideoPlayerController? _controller;
  bool _disposed = false;

  /// The second player while the recap is open; the host mounts its view.
  NativeVideoPlayerController? get controller => _controller;

  Future<bool>? _ready;
  String? _stream;
  final Set<String> _failed = <String>{};
  int _run = 0;
  bool _paused = false;
  bool _sound = false;
  Timer? _giveUp;
  StreamSubscription<Duration>? _ticks;
  double _until = 0;

  @override
  Future<void> begin(double viewerPosition) async {
    _failed.clear();
    _paused = false;
    if (_controller != null) return;
    final NativeVideoPlayerController c = _create(newId());
    _controller = c;
    // The view mounts on this, which initialize() waits for.
    notifyListeners();
    _ready = c
        .initialize()
        // Not the app's playback: no picture-in-picture, no route of its own.
        .then((_) => c.setAndroidPlayerRouteActive(false))
        .then((_) => true)
        .timeout(const Duration(seconds: 10))
        .catchError((Object error) {
          logPlayback('recap episode player failed', error: error);
          return false;
        });
  }

  @override
  void show(
    RecapVideoMoment moment, {
    required void Function() onShowing,
    String? stream,
  }) {
    stop();
    if (stream == null || _failed.contains(stream) || _controller == null) {
      return;
    }
    final int run = _run;
    _until = moment.until;
    // No frame in time: the still stays for this slide.
    _giveUp = Timer(startTimeout, () {
      if (run != _run) return;
      stop();
    });
    unawaited(_play(run, stream, moment, onShowing));
  }

  Future<void> _play(
    int run,
    String stream,
    RecapVideoMoment moment,
    void Function() onShowing,
  ) async {
    final NativeVideoPlayerController? c = _controller;
    if (c == null || !(await (_ready ?? Future<bool>.value(false)))) return;
    if (run != _run || !identical(c, _controller)) return;
    final Duration from = Duration(milliseconds: (moment.from * 1000).round());
    try {
      if (_stream != stream) {
        _stream = stream;
        final EYZFlowSource source = EYZFlowSource(id: stream, title: '');
        final Uri master = source.hlsStreamUrl;
        final int? bitrate = validStartBitrate(startBitrate?.call());
        String? startPlaylist;
        var start = bitrate != null;
        if (bitrate != null && defaultTargetPlatform == TargetPlatform.iOS) {
          final HlsStartVariant? variant = await _loadStartVariant(
            master,
            bitrate,
          );
          if (run != _run || !identical(c, _controller)) {
            _stream = null;
            return;
          }
          start = variant != null;
          startPlaylist = variant?.playlist;
        }
        await c.load(
          url: master.toString(),
          drmConfig: drmConfigFor(stream),
          startAt: from,
          startBitrate: start ? bitrate : null,
          startPlaylist: startPlaylist,
          force: true,
        );
        await _capQuality(c);
      } else {
        await c.seekTo(from);
      }
      if (run != _run) return;
      await c.setVolume(_sound ? recapSoundVolume : 0);
      var shown = false;
      _ticks = c.positionStream.listen((Duration at) {
        if (run != _run) return;
        final double seconds = at.inMilliseconds / 1000;
        if (!shown &&
            c.activityState == PlayerActivityState.playing &&
            seconds >= moment.from - 0.25) {
          shown = true;
          _giveUp?.cancel();
          onShowing();
        }
        if (seconds >= _until && !_paused) unawaited(c.pause());
      });
      if (!_paused) await c.play();
    } on Object catch (error) {
      // No licence for this viewer, a missing stream: stills from now on.
      logPlayback('recap episode $stream failed', error: error);
      _failed.add(stream);
      _stream = null;
      if (run == _run) stop();
    }
  }

  Future<void> _capQuality(NativeVideoPlayerController c) async {
    try {
      await c.setQuality(
        const NativeVideoPlayerQuality(
          label: 'Recap',
          url: '',
          width: recapVideoMaxHeight * 16 ~/ 9,
          height: recapVideoMaxHeight,
        ),
      );
    } on Object catch (error) {
      logPlayback('recap episode quality cap failed', error: error);
    }
  }

  @override
  void setPaused(bool paused) {
    _paused = paused;
    final NativeVideoPlayerController? c = _controller;
    if (c == null || _ticks == null) return;
    if (paused) {
      unawaited(c.pause());
    } else if (c.currentPosition.inMilliseconds / 1000 < _until) {
      unawaited(c.play());
    }
  }

  @override
  void stop() {
    _run++;
    _giveUp?.cancel();
    _giveUp = null;
    unawaited(_ticks?.cancel());
    final bool playing = _ticks != null;
    _ticks = null;
    if (playing) unawaited(_controller?.pause() ?? Future<void>.value());
  }

  @override
  void setSound(bool on) {
    _sound = on;
    unawaited(
      _controller?.setVolume(on ? recapSoundVolume : 0) ?? Future<void>.value(),
    );
  }

  /// The recap closed: the second player goes away with everything it
  /// loaded. The film was never touched, so there is nothing to restore.
  @override
  Future<void> end({bool restore = true}) async {
    stop();
    final NativeVideoPlayerController? c = _controller;
    _controller = null;
    _ready = null;
    _stream = null;
    if (c == null) return;
    if (!_disposed) notifyListeners();
    try {
      await c.dispose();
    } on Object catch (error) {
      logPlayback('recap episode player dispose failed', error: error);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(end());
    super.dispose();
  }
}
