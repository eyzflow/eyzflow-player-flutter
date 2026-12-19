import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/thumbnails.dart';
import '../l10n/streaming_l10n.dart';
import '../signals/highlight.dart';
import '../signals/stream_signals.dart';
import 'player_controls.dart' show PlayerControlsRecap;
import 'player_options.dart';
import 'player_policy.dart';

/// [value] as the highlight's seek bar sees it: the position from the
/// highlight's start (clamped to it) and the highlight's length as the
/// duration.
VideoplaybackValue highlightValue(
  StreamSignal highlight,
  VideoplaybackValue value,
) {
  final Duration? position = value.position;
  return VideoplaybackValue(
    isCompleted: value.isCompleted,
    errorMessage: value.errorMessage,
    position: position == null ? null : highlightPosition(highlight, position),
    duration: highlightLength(highlight),
    isPlaying: value.isPlaying,
    isBuffering: value.isBuffering,
    isPaused: value.isPaused,
  );
}

/// The film's controller as the controls see it while only the highlight
/// plays: positions and the duration on the highlight's seek bar (0 to its
/// length), seeks from there into the stream, and play at the end or outside
/// the highlight starting it over ([HighlightGuard.playRequested]). The
/// tracks are the film's. The session owns [inner]: this never initializes
/// or disposes it.
final class HighlightPlaybackController
    implements VideoplaybackController, VideoplaybackTracks {
  HighlightPlaybackController(
    this.inner, {
    this.tracks,
    required this.highlight,
    this.guard,
  });

  final VideoplaybackController inner;

  /// The film's tracks; none without.
  final VideoplaybackTracks? tracks;
  final StreamSignal highlight;
  final HighlightGuard? guard;

  final Map<
    void Function(VideoplaybackValue),
    void Function(VideoplaybackValue)
  >
  _listeners =
      <void Function(VideoplaybackValue), void Function(VideoplaybackValue)>{};

  @override
  VideoplaybackValue get value => highlightValue(highlight, inner.value);

  @override
  Future<void> initialize() => Future<void>.value();

  @override
  Future<void> dispose() async {
    for (final void Function(VideoplaybackValue) wrapped in _listeners.values) {
      inner.removeListener(wrapped);
    }
    _listeners.clear();
  }

  @override
  Future<void> play() {
    guard?.playRequested();
    return inner.play();
  }

  @override
  Future<void> pause() => inner.pause();

  @override
  Future<void> seekTo(Duration position) =>
      inner.seekTo(highlightToStream(highlight, position));

  @override
  void addListener(void Function(VideoplaybackValue) listener) {
    if (_listeners.containsKey(listener)) return;
    void wrapped(VideoplaybackValue value) =>
        listener(highlightValue(highlight, value));
    _listeners[listener] = wrapped;
    inner.addListener(wrapped);
  }

  @override
  void removeListener(void Function(VideoplaybackValue) listener) {
    final void Function(VideoplaybackValue)? wrapped = _listeners.remove(
      listener,
    );
    if (wrapped != null) inner.removeListener(wrapped);
  }

  @override
  Future<List<PlayerAudioTrack>> audioTracks() =>
      tracks?.audioTracks() ?? Future<List<PlayerAudioTrack>>.value(const []);

  @override
  Future<List<PlayerTextTrack>> textTracks() =>
      tracks?.textTracks() ?? Future<List<PlayerTextTrack>>.value(const []);

  @override
  int? get selectedAudioTrackId => tracks?.selectedAudioTrackId;

  @override
  int? get selectedTextTrackId => tracks?.selectedTextTrackId;

  @override
  Future<bool> selectAudioTrack(int trackId) =>
      tracks?.selectAudioTrack(trackId) ?? Future<bool>.value(false);

  @override
  Future<bool> selectTextTrack(int? trackId) =>
      tracks?.selectTextTrack(trackId) ?? Future<bool>.value(false);
}

/// The thumbnail track on the highlight's seek bar: each tile moved back by
/// the highlight's start.
ThumbnailTrack highlightThumbnails(ThumbnailTrack track, Duration start) =>
    ThumbnailTrack(<ThumbnailTile>[
      for (final ThumbnailTile tile in track.tiles)
        ThumbnailTile(
          start: tile.start - start,
          end: tile.end - start,
          image: tile.image,
          x: tile.x,
          y: tile.y,
          width: tile.width,
          height: tile.height,
        ),
    ]);

/// While the highlight plays muted on TV, the remote's volume up and mute
/// keys turn its sound on, when the TV hands them to the app (many keep them
/// to themselves; [highlightSoundEntry] is the way that always works). The
/// keys still reach the TV, which changes its own volume as usual.
class HighlightVolumeKeys extends StatelessWidget {
  const HighlightVolumeKeys({
    super.key,
    required this.muted,
    required this.onSoundOn,
    required this.child,
    this.enabled = true,
  });

  final ValueListenable<bool> muted;
  final VoidCallback onSoundOn;
  final Widget child;

  /// False passes [child] through as it is.
  final bool enabled;

  @override
  Widget build(BuildContext context) => !enabled
      ? child
      : Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: (FocusNode node, KeyEvent event) {
            if (event is KeyDownEvent &&
                muted.value &&
                (event.logicalKey == LogicalKeyboardKey.audioVolumeUp ||
                    event.logicalKey == LogicalKeyboardKey.audioVolumeMute)) {
              onSoundOn();
            }
            return KeyEventResult.ignored;
          },
          child: child,
        );
}

/// On TV, while the highlight plays muted: "Turn sound on" where the recap
/// would be offered (there is none then), as a pill over the video that holds
/// the remote's focus while the controls are hidden, so OK turns the sound
/// on, and as a button in the controls' bottom row. Null once the sound is on.
PlayerControlsRecap? highlightSoundEntry({
  required bool muted,
  required VoidCallback onSoundOn,
}) {
  if (!muted) return null;
  final String label = streamingL10n.recapSoundOn;
  return PlayerControlsRecap(
    label: label,
    tooltip: label,
    button: true,
    icon: Icons.volume_off_rounded,
    onOpen: onSoundOn,
  );
}

/// The controls of a highlight on phones and tablets, in place of the
/// native ones: tap the picture to show them; play / pause in the middle,
/// and at the bottom the time on the highlight, a seek bar over only the
/// highlight and its length. The sound button stays up while the highlight
/// is muted. [controller] is the highlight's ([HighlightPlaybackController]).
class HighlightControls extends StatefulWidget {
  const HighlightControls({
    super.key,
    required this.controller,
    required this.muted,
    required this.onSound,
    this.theme = const PlayerControlsTheme(),
    this.hideAfter = const Duration(seconds: 3),
  });

  final VideoplaybackController controller;

  /// Whether the highlight plays without sound.
  final ValueListenable<bool> muted;

  /// The viewer turned the sound on (true) or off.
  final ValueChanged<bool> onSound;
  final PlayerControlsTheme theme;

  /// How long the controls stay after the last touch while playing.
  final Duration hideAfter;

  @override
  State<HighlightControls> createState() => _HighlightControlsState();
}

class _HighlightControlsState extends State<HighlightControls> {
  VideoplaybackValue _value = const VideoplaybackValue();

  /// The viewer's intent: the native player passes through buffering after
  /// every seek, which is not a pause.
  bool _playing = false;
  bool _visible = false;
  double? _dragMs;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onValue);
    _value = widget.controller.value;
    _playing = _value.isPlaying;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_playing) _show();
    });
  }

  @override
  void didUpdateWidget(HighlightControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onValue);
      widget.controller.addListener(_onValue);
      _onValue(widget.controller.value);
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    widget.controller.removeListener(_onValue);
    super.dispose();
  }

  void _onValue(VideoplaybackValue value) {
    if (!mounted) return;
    final bool wasPlaying = _playing;
    setState(() {
      _value = value;
      if (value.isPlaying) {
        _playing = true;
      } else if (value.isPaused ||
          value.isCompleted ||
          value.errorMessage != null) {
        _playing = false;
      }
    });
    // Paused (at the end, say), the controls come up and stay; once it
    // plays again they go after a while.
    if (wasPlaying != _playing && (_visible || !_playing)) _show();
  }

  void _show() {
    _hide?.cancel();
    if (!_visible) setState(() => _visible = true);
    _hide = Timer(widget.hideAfter, () {
      if (mounted && _playing && _dragMs == null) {
        setState(() => _visible = false);
      }
    });
  }

  void _toggle() {
    if (_visible && _playing) {
      _hide?.cancel();
      setState(() => _visible = false);
    } else {
      _show();
    }
  }

  void _playPause() {
    _show();
    if (_playing) {
      setState(() => _playing = false);
      unawaited(widget.controller.pause());
    } else {
      setState(() => _playing = true);
      unawaited(widget.controller.play());
    }
  }

  @override
  Widget build(BuildContext context) {
    final PlayerControlsTheme theme = widget.theme;
    final double maxMs = (_value.duration?.inMilliseconds ?? 0).toDouble();
    final double atMs = (_dragMs ?? _value.position?.inMilliseconds ?? 0)
        .toDouble()
        .clamp(0, maxMs <= 0 ? 0 : maxMs);
    final EdgeInsets padding = MediaQuery.paddingOf(context);
    final String playLabel = _playing
        ? streamingL10n.pause
        : streamingL10n.play;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        GestureDetector(
          key: const ValueKey<String>('eyzflow-highlight-surface'),
          behavior: HitTestBehavior.opaque,
          onTap: _toggle,
        ),
        IgnorePointer(
          ignoring: !_visible,
          child: AnimatedOpacity(
            opacity: _visible ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Center(
                  child: _CircleButton(
                    key: const ValueKey<String>('eyzflow-highlight-play'),
                    icon: _playing
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    label: playLabel,
                    size: 64,
                    theme: theme,
                    onPressed: _playPause,
                  ),
                ),
                Positioned(
                  left: 12 + padding.left,
                  right: 64 + padding.right,
                  bottom: 8 + padding.bottom,
                  child: Row(
                    children: <Widget>[
                      _Time(Duration(milliseconds: atMs.round()), theme),
                      Expanded(
                        child: Slider(
                          key: const ValueKey<String>(
                            'eyzflow-highlight-seek-bar',
                          ),
                          value: atMs,
                          max: maxMs <= 0 ? 1 : maxMs,
                          activeColor: theme.focusColor,
                          inactiveColor: theme.textColor.withValues(alpha: 0.3),
                          thumbColor: theme.focusColor,
                          onChangeStart: (double v) {
                            _hide?.cancel();
                            setState(() => _dragMs = v);
                          },
                          onChanged: maxMs <= 0
                              ? null
                              : (double v) => setState(() => _dragMs = v),
                          onChangeEnd: (double v) {
                            setState(() => _dragMs = null);
                            unawaited(
                              widget.controller.seekTo(
                                Duration(milliseconds: v.round()),
                              ),
                            );
                            _show();
                          },
                        ),
                      ),
                      _Time(Duration(milliseconds: maxMs.round()), theme),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        Positioned(
          right: 12 + padding.right,
          bottom: 8 + padding.bottom,
          child: ValueListenableBuilder<bool>(
            valueListenable: widget.muted,
            builder: (BuildContext context, bool muted, _) {
              // Muted, the button stays up: it is how the sound comes on.
              final bool shown = muted || _visible;
              return IgnorePointer(
                ignoring: !shown,
                child: AnimatedOpacity(
                  opacity: shown ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: _CircleButton(
                    key: const ValueKey<String>('eyzflow-highlight-sound'),
                    icon: muted
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded,
                    label: muted
                        ? streamingL10n.recapSoundOn
                        : streamingL10n.recapSoundOff,
                    size: 44,
                    theme: theme,
                    onPressed: () {
                      widget.onSound(muted);
                      if (_visible) _show();
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _Time extends StatelessWidget {
  const _Time(this.value, this.theme);

  final Duration value;
  final PlayerControlsTheme theme;

  @override
  Widget build(BuildContext context) {
    final int minutes = value.inMinutes;
    final String seconds = (value.inSeconds % 60).toString().padLeft(2, '0');
    return Text(
      '$minutes:$seconds',
      style: TextStyle(
        color: theme.textColor,
        fontSize: 13,
        fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
      ),
    );
  }
}

class _CircleButton extends StatelessWidget {
  const _CircleButton({
    super.key,
    required this.icon,
    required this.label,
    required this.size,
    required this.theme,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final double size;
  final PlayerControlsTheme theme;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    onTap: onPressed,
    child: ExcludeSemantics(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: SizedBox.square(
          dimension: size,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: theme.barColor,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: theme.textColor, size: size * 0.55),
          ),
        ),
      ),
    ),
  );
}
