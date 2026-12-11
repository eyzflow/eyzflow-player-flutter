import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:video_player_avplay/video_player.dart';
import 'package:video_player_avplay/video_player_platform_interface.dart'
    as avplay;

import 'backdrop_controller.dart';

/// A backdrop on Tizen's AVPlay. The picture is a hardware plane under the
/// Flutter layer, placed where the view lays out: it cannot fade or be
/// cropped, so it keeps the video's shape inside the box.
///
/// PlusPlayer does not loop, so a looping backdrop seeks back to the start
/// when it ends.
final class AvplayBackdropVideo implements EYZFlowBackdropVideo {
  AvplayBackdropVideo({required this.loop});

  final bool loop;
  VideoPlayerController? _controller;
  VoidCallback? _listener;
  var _closed = false;

  @override
  Future<void> open(
    Uri url, {
    required bool muted,
    required void Function(EYZFlowBackdropVideoEvent event) onEvent,
  }) async {
    final VideoPlayerController c = VideoPlayerController.network(
      url.toString(),
      formatHint: url.path.endsWith('.m3u8') ? avplay.VideoFormat.hls : null,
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
        if (loop) {
          unawaited(c.seekTo(Duration.zero).then((_) => c.play()));
        } else {
          onEvent(EYZFlowBackdropVideoEvent.ended);
        }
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
    await c.setVolume(muted ? 0 : 1);
    if (_closed) return;
    await c.play();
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
