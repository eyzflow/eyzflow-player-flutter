import 'package:flutter/foundation.dart';

import 'stream_signals.dart';

/// What `EYZFlowPlayer` plays of the stream.
enum EYZFlowPlayback {
  /// The whole stream: the default.
  full,

  /// Only the stream's highlight, its most catchy part (marked in the
  /// dashboard under Stream → Signals), e.g. as a muted preview. A stream
  /// without a highlight plays as with [full].
  highlight,
}

/// Further than this before the highlight's start counts as outside it (a
/// seek with the remote, say).
const Duration highlightStartSlack = Duration(milliseconds: 500);

/// What playback should do at a position while only the highlight plays.
enum HighlightStep {
  /// Inside the highlight: play on.
  play,

  /// Before it: go to its start.
  toStart,

  /// At or past its end (within [signalEndSlack]): it ended.
  end,
}

/// What playback should do at [position] while only [highlight] plays.
HighlightStep highlightStep(StreamSignal highlight, Duration position) {
  if (position < highlight.start - highlightStartSlack) {
    return HighlightStep.toStart;
  }
  if (position >= highlight.end - signalEndSlack) return HighlightStep.end;
  return HighlightStep.play;
}

/// The highlight's length: its seek bar runs from zero to this.
Duration highlightLength(StreamSignal highlight) {
  final Duration length = highlight.end - highlight.start;
  return length.isNegative ? Duration.zero : length;
}

/// [position] in the stream as a position on the highlight's seek bar,
/// clamped to it.
Duration highlightPosition(StreamSignal highlight, Duration position) =>
    _clamp(position - highlight.start, highlightLength(highlight));

/// A position on the highlight's seek bar as a position in the stream.
Duration highlightToStream(StreamSignal highlight, Duration position) =>
    highlight.start + _clamp(position, highlightLength(highlight));

/// Where playback of only [highlight] starts: [requested] (the app's start
/// position) when it is already inside the highlight, else its start.
Duration highlightStartAt(StreamSignal highlight, Duration? requested) =>
    requested != null &&
        highlightStep(highlight, requested) == HighlightStep.play
    ? requested
    : highlight.start;

Duration _clamp(Duration value, Duration max) => value.isNegative
    ? Duration.zero
    : value > max
    ? max
    : value;

/// Keeps playback inside the highlight, from the player's position reports
/// (in stream time): back to its start when it is before it, and at its end a
/// pause and [onEnd], or with [loop] its start again.
///
/// The native players' seeks are neither exact nor instant: ExoPlayer can
/// land on a keyframe a few seconds before the target, and Tizen reports the
/// old position for a while after a seek. So after each move to the start
/// (and from the first report, as playback opens at the start), positions
/// outside the highlight are trusted again only once one inside it came, or
/// after [landingReports] reports. And after the pause at the end, reports
/// that still say playing are the player catching up, not the viewer: only
/// playing after a paused report (not a buffering one) starts the highlight
/// over.
final class HighlightGuard {
  HighlightGuard({
    required this.highlight,
    required this.seek,
    required this.pause,
    required this.play,
    this.loop = false,
    this.onEnd,
  });

  final StreamSignal highlight;

  /// Moves playback to a position in the stream.
  final void Function(Duration position) seek;
  final VoidCallback pause;
  final VoidCallback play;

  /// At the end, start the highlight again instead of pausing.
  final bool loop;

  /// Playback reached the highlight's end and paused there (not with
  /// [loop]). Once each time it gets there.
  final VoidCallback? onEnd;

  /// Reports after a move to the start before positions outside the
  /// highlight count again, when none inside it came.
  static const int landingReports = 40;

  bool _landing = true;
  var _landingCount = 0;
  bool _ended = false;
  bool _pausedSinceEnd = false;
  Duration? _position;

  /// Paused at the highlight's end.
  bool get ended => _ended;

  /// A position report from the player: [playing] while it plays, [paused]
  /// when held on purpose (not while it buffers or loads).
  void value({
    required Duration? position,
    bool playing = false,
    bool paused = false,
    bool completed = false,
  }) {
    if (position == null) return;
    _position = position;
    final HighlightStep step = completed
        ? HighlightStep.end
        : highlightStep(highlight, position);
    if (_landing) {
      if (step != HighlightStep.play && ++_landingCount < landingReports) {
        return;
      }
      _landing = false;
      _landingCount = 0;
    }
    if (_ended) {
      if (step == HighlightStep.play) {
        // The viewer went back into the highlight.
        _ended = false;
        return;
      }
      if (paused) {
        _pausedSinceEnd = true;
      } else if (playing && _pausedSinceEnd) {
        // Play from somewhere else than the player's controls (a headset,
        // the lock screen): the highlight starts over.
        _ended = false;
        _toStart();
      }
      return;
    }
    switch (step) {
      case HighlightStep.play:
        return;
      case HighlightStep.toStart:
        _toStart();
      case HighlightStep.end:
        _reachEnd();
    }
  }

  /// The viewer pressed play: at the end, or outside the highlight, it
  /// starts over. Call before playing.
  void playRequested() {
    final Duration? at = _position;
    if (_ended ||
        (at != null && highlightStep(highlight, at) != HighlightStep.play)) {
      _ended = false;
      _toStart();
    }
  }

  void _toStart() {
    _landing = true;
    _landingCount = 0;
    _position = highlight.start;
    seek(highlight.start);
  }

  void _reachEnd() {
    if (loop) {
      _toStart();
      play();
      return;
    }
    _ended = true;
    _pausedSinceEnd = false;
    pause();
    onEnd?.call();
  }
}
