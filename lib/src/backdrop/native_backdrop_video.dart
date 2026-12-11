import 'dart:async';

import 'package:flutter/widgets.dart';

import '../native/native_video_player.dart';
import 'backdrop_controller.dart';

/// Backdrop ids sit far above the full player's, which count up from 0:
/// a backdrop and a full player can overlap while one closes.
var _nextBackdropPlayerId = 1 << 20;

/// A backdrop on the native plugin (Media3 on Android, AVPlayer on iOS): a
/// bare player like the recap's second player, with no route of its own.
final class NativeBackdropVideo implements EYZFlowBackdropVideo {
  NativeBackdropVideo({required bool loop})
    : _controller = NativeVideoPlayerController(
        id: _nextBackdropPlayerId++,
        showNativeControls: false,
        androidFullscreenRoute: false,
        allowsPictureInPicture: false,
        canStartPictureInPictureAutomatically: false,
        allowsExternalPlayback: false,
        lockToLandscape: false,
        enableLooping: loop,
      );

  final NativeVideoPlayerController _controller;
  void Function(PlayerActivityEvent)? _listener;
  var _closed = false;

  @override
  Future<void> open(
    Uri url, {
    required bool muted,
    required void Function(EYZFlowBackdropVideoEvent event) onEvent,
  }) async {
    final NativeVideoPlayerController c = _controller;
    // Waits for the surface the view mounted.
    await c.initialize().timeout(const Duration(seconds: 10));
    // Not the app's playback: no picture-in-picture, no media session.
    await c.setAndroidPlayerRouteActive(false);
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
    await c.load(url: url.toString(), force: true);
    // Before play: a muted backdrop never takes audio focus.
    await c.setVolume(muted ? 0 : 1);
    if (_closed) return;
    await c.play();
  }

  @override
  Future<void> play() => _controller.play();

  @override
  Future<void> pause() => _controller.pause();

  @override
  Future<void> setMuted(bool muted) => _controller.setVolume(muted ? 0 : 1);

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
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
