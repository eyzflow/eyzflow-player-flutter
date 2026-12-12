import 'package:flutter/widgets.dart';
import 'package:video_player_avplay/video_player.dart';
import 'package:video_player_avplay/video_player_platform_interface.dart'
    as avplay;

import '../ads/vast.dart';
import '../ads/vast_ad_driver.dart';
import '../native/src/services/hls_start_variant.dart' show validStartBitrate;

/// AVPlay's streaming properties for [startBitrate] (bits per second,
/// EYF-1003): `ADAPTIVE_INFO` with `STARTBITRATE`, which AVPlay applies after
/// opening the stream and before preparing it, so adaptive playback starts at
/// that bandwidth and adapts from there. Null without a valid value: AVPlay's
/// own start.
Map<avplay.StreamingPropertyType, String>? avplayStreamingProperty(
  int? startBitrate,
) {
  final int? bitrate = validStartBitrate(startBitrate);
  if (bitrate == null) return null;
  return {avplay.StreamingPropertyType.adaptiveInfo: 'STARTBITRATE=$bitrate'};
}

/// One ad's media file in its own AVPlay player (Tizen).
///
/// A second native player next to the film's: the film's is paused and
/// deactivated first, so this one gets the TV's video decoder.
///
/// [startBitrate] (bits per second, EYF-1003) starts an HLS ad at that
/// bandwidth, as the film starts; an MP4 ad is one file and plays as it is.
final class AvplayAdMediaPlayer implements AdMediaPlayer {
  AvplayAdMediaPlayer(VastMediaFile media, {int? startBitrate})
    : _controller = VideoPlayerController.network(
        media.url.toString(),
        formatHint: media.isHls ? avplay.VideoFormat.hls : null,
        streamingProperty: media.isHls
            ? avplayStreamingProperty(startBitrate)
            : null,
      );

  final VideoPlayerController _controller;

  /// The AVPlay controller, for tests.
  @visibleForTesting
  VideoPlayerController get controller => _controller;
  final Map<VoidCallback, VoidCallback> _listeners =
      <VoidCallback, VoidCallback>{};

  @override
  AdMediaValue get value {
    final VideoPlayerValue v = _controller.value;
    return AdMediaValue(
      isInitialized: v.isInitialized,
      isPlaying: v.isPlaying,
      isCompleted: v.isCompleted,
      position: v.position,
      duration: v.isInitialized && v.duration.end > Duration.zero
          ? v.duration.end
          : null,
      errorMessage: v.hasError ? v.errorDescription : null,
    );
  }

  @override
  Future<void> initialize() => _controller.initialize();

  @override
  Future<void> play() => _controller.play();

  @override
  Future<void> pause() => _controller.pause();

  @override
  Future<void> dispose() => _controller.dispose();

  @override
  void addListener(VoidCallback listener) {
    void relay() => listener();
    _listeners[listener] = relay;
    _controller.addListener(relay);
  }

  @override
  void removeListener(VoidCallback listener) {
    final VoidCallback? relay = _listeners.remove(listener);
    if (relay != null) _controller.removeListener(relay);
  }

  @override
  Widget buildView() => Center(
    child: AspectRatio(
      aspectRatio: _controller.value.isInitialized
          ? _controller.value.aspectRatio
          : 16 / 9,
      child: VideoPlayer(_controller),
    ),
  );
}
