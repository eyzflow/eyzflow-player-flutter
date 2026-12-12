import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:video_player_avplay/video_player.dart';
import 'package:video_player_avplay/video_player_platform_interface.dart'
    as avplay;

import '../player/avplay_ad_player.dart' show avplayStreamingProperty;
import 'backdrop_controller.dart';

/// A backdrop on Tizen's AVPlay. The picture is a hardware plane under the
/// Flutter layer, placed where the view lays out: it cannot fade or be
/// cropped, so it keeps the video's shape inside the box.
///
/// PlusPlayer cannot loop, so a looping backdrop ends here like any other.
final class AvplayBackdropVideo implements EYZFlowBackdropVideo {
  VideoPlayerController? _controller;
  VoidCallback? _listener;
  var _closed = false;

  @override
  Future<void> open(
    Uri url, {
    required bool muted,
    required void Function(EYZFlowBackdropVideoEvent event) onEvent,
    int? startBitrate,
    bool keepStartQuality = false,
  }) async {
    final bool hls = url.path.endsWith('.m3u8');
    final VideoPlayerController c = VideoPlayerController.network(
      url.toString(),
      formatHint: hls ? avplay.VideoFormat.hls : null,
      // An MP4 is one file and plays as it is.
      streamingProperty: hls ? avplayStreamingProperty(startBitrate) : null,
    );
    _controller = c;
    await c.initialize();
    if (_closed) return;
    bool? playing;
    var ended = false;
    void listener() {
      if (_closed) return;
      final VideoPlayerValue value = c.value;
      if (value.hasError) return onEvent(EYZFlowBackdropVideoEvent.failed);
      if (value.isCompleted && !ended) {
        ended = true;
        onEvent(EYZFlowBackdropVideoEvent.ended);
        return;
      }
      if (value.isPlaying == playing) return;
      playing = value.isPlaying;
      if (value.isPlaying) ended = false;
      onEvent(
        value.isPlaying
            ? EYZFlowBackdropVideoEvent.playing
            : EYZFlowBackdropVideoEvent.paused,
      );
    }

    _listener = listener;
    c.addListener(listener);
    // AVPlay takes a volume only once playing or paused; it starts at full.
    await c.play();
    if (_closed || !muted) return;
    await c.setVolume(0);
  }

  @override
  Future<void> play() async => _controller?.play();

  @override
  Future<void> pause() async => _controller?.pause();

  @override
  Future<void> setMuted(bool muted) async =>
      _controller?.setVolume(muted ? 0 : 1);

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final VideoPlayerController? c = _controller;
    _controller = null;
    if (c == null) return;
    final VoidCallback? listener = _listener;
    if (listener != null) c.removeListener(listener);
    await c.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final VideoPlayerController? c = _controller;
    if (c == null || !c.value.isInitialized) return const SizedBox.shrink();
    return Center(
      child: AspectRatio(
        aspectRatio: c.value.aspectRatio,
        child: VideoPlayer(c),
      ),
    );
  }
}
