import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../native/native_video_player.dart';
import '../native/src/services/hls_start_variant.dart';
import '../player/player_log.dart';
import 'backdrop_controller.dart';

/// Backdrop ids sit far above the full player's, which count up from 0:
/// a backdrop and a full player can overlap while one closes.
var _nextBackdropPlayerId = 1 << 20;

/// A backdrop on the native plugin (Media3 on Android, AVPlayer on iOS): a
/// bare player like the recap's second player, with no route of its own.
final class NativeBackdropVideo implements EYZFlowBackdropVideo {
  NativeBackdropVideo({
    required bool loop,
    @visibleForTesting NativeVideoPlayerController? controller,
    @visibleForTesting this._platform,
    @visibleForTesting
    Future<HlsStartVariant?> Function(
      Uri master,
      int startBitrate,
      double? floor,
    )?
    loadStartVariant,
  }) : _loadStartVariant = loadStartVariant ?? _loadHlsStartVariant,
       _controller =
           controller ??
           NativeVideoPlayerController(
             id: _nextBackdropPlayerId++,
             showNativeControls: false,
             androidFullscreenRoute: false,
             // Not the app's playback: no system media controls or remote keys.
             androidMediaSession: false,
             allowsPictureInPicture: false,
             canStartPictureInPictureAutomatically: false,
             allowsExternalPlayback: false,
             lockToLandscape: false,
             enableLooping: loop,
           );

  static Future<HlsStartVariant?> _loadHlsStartVariant(
    Uri master,
    int startBitrate,
    double? floor,
  ) => loadHlsStartVariant(master, startBitrate: startBitrate, floor: floor);

  final NativeVideoPlayerController _controller;
  final TargetPlatform? _platform;
  final Future<HlsStartVariant?> Function(
    Uri master,
    int startBitrate,
    double? floor,
  )
  _loadStartVariant;
  void Function(PlayerActivityEvent)? _listener;
  var _closed = false;

  /// The host asked to pause; a paused backdrop is not standing still.
  var _paused = false;

  /// Watches the floored start (`keepStartQuality`); null once the full
  /// playlist plays.
  Timer? _floorTimer;
  Uri? _url;
  final Completer<void> _fullPlaylistLoaded = Completer<void>();

  @override
  Future<void> open(
    Uri url, {
    required bool muted,
    required void Function(EYZFlowBackdropVideoEvent event) onEvent,
    int? startBitrate,
    bool keepStartQuality = false,
  }) async {
    final NativeVideoPlayerController c = _controller;
    // Waits for the surface the view mounted.
    await c.initialize().timeout(const Duration(seconds: 10));
    if (_closed) return;
    void listener(PlayerActivityEvent event) {
      if (_closed) return;
      switch (event.state) {
        case PlayerActivityState.playing:
          onEvent(EYZFlowBackdropVideoEvent.playing);
        case PlayerActivityState.paused:
          onEvent(EYZFlowBackdropVideoEvent.paused);
        case PlayerActivityState.completed:
          onEvent(EYZFlowBackdropVideoEvent.ended);
        case PlayerActivityState.error:
          onEvent(EYZFlowBackdropVideoEvent.failed);
        default:
          break;
      }
    }

    _listener = listener;
    c.addActivityListener(listener);
    _url = url;
    String? startPlaylist;
    // AVPlayer only starts on the playlist's first variant: move the one to
    // start on there. Without the playlist, iOS keeps its own start.
    var start = startBitrate != null;
    if (startBitrate != null &&
        (_platform ?? defaultTargetPlatform) == TargetPlatform.iOS &&
        url.path.endsWith('.m3u8')) {
      final HlsStartVariant? variant = await _loadStartVariant(
        url,
        startBitrate,
        keepStartQuality ? startQualityFloor : null,
      );
      if (_closed) return;
      start = variant != null;
      startPlaylist = variant?.playlist;
    }
    // Watched from the load on: a start that never gets ready counts too.
    if (keepStartQuality && startPlaylist != null) _watchStartFloor();
    await Future.any([
      c.load(
        url: url.toString(),
        startBitrate: start ? startBitrate : null,
        startPlaylist: startPlaylist,
        force: true,
      ),
      // The native load answers once its item is ready, which a replaced
      // item never is: the full playlist's load stands in for it.
      _fullPlaylistLoaded.future,
    ]);
    if (_closed) return;
    // Before play: a muted backdrop never takes audio focus.
    await c.setVolume(muted ? 0 : 1);
    if (_closed || _paused) return;
    await c.play();
  }

  /// The floored start playlist not moving for [startFloorPatience] while
  /// it should play gets the full playlist, as in the full player: read from
  /// the position, since AVPlayer also waits with data in its buffer.
  void _watchStartFloor() {
    final NativeVideoPlayerController c = _controller;
    var last = c.currentPosition;
    var lastState = c.activityState;
    var still = 0;
    _floorTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final Duration position = c.currentPosition;
      final PlayerActivityState state = c.activityState;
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

  bool _wantsToPlay(PlayerActivityState state) =>
      !_paused &&
      switch (state) {
        PlayerActivityState.paused ||
        PlayerActivityState.completed ||
        PlayerActivityState.stopped ||
        PlayerActivityState.error ||
        PlayerActivityState.idle => false,
        _ => true,
      };

  /// Plays on from the full playlist, at the same position.
  Future<void> _dropStartFloor() async {
    _floorTimer?.cancel();
    _floorTimer = null;
    final Uri? url = _url;
    if (_closed || url == null) return;
    logPlayback('backdrop start floor dropped');
    final NativeVideoPlayerController c = _controller;
    await c.load(url: url.toString(), startAt: c.currentPosition, force: true);
    if (!_fullPlaylistLoaded.isCompleted) _fullPlaylistLoaded.complete();
    if (_closed || _paused) return;
    await c.play();
  }

  @override
  Future<void> play() {
    _paused = false;
    return _controller.play();
  }

  @override
  Future<void> pause() {
    _paused = true;
    return _controller.pause();
  }

  @override
  Future<void> setMuted(bool muted) => _controller.setVolume(muted ? 0 : 1);

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _floorTimer?.cancel();
    _floorTimer = null;
    final void Function(PlayerActivityEvent)? listener = _listener;
    if (listener != null) _controller.removeActivityListener(listener);
    await _controller.dispose();
  }

  @override
  Widget build(BuildContext context) => _CoverBox(
    sizes: _controller.videoSizeStream,
    initial: _controller.videoSize,
    child: NativeVideoPlayer(
      key: ValueKey<int>(_controller.id),
      controller: _controller,
    ),
  );
}

/// Sizes [child] to the video's aspect ratio and scales it to cover the box,
/// cropping the overflow: the platform view letterboxes inside whatever box
/// it gets, so a box of the video's own shape fills edge to edge.
final class _CoverBox extends StatelessWidget {
  const _CoverBox({
    required this.sizes,
    required this.initial,
    required this.child,
  });

  final Stream<NativeVideoPlayerVideoSize> sizes;
  final NativeVideoPlayerVideoSize? initial;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      StreamBuilder<NativeVideoPlayerVideoSize>(
        stream: sizes,
        initialData: initial,
        builder: (BuildContext context, snapshot) {
          final NativeVideoPlayerVideoSize? size = snapshot.data;
          final double aspect =
              size != null && size.width > 0 && size.height > 0
              ? size.aspectRatio
              : 16 / 9;
          return ClipRect(
            child: FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(width: 1600, height: 1600 / aspect, child: child),
            ),
          );
        },
      );
}
