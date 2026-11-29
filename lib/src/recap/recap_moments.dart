import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../player/player_policy.dart';
import 'recap_controller.dart';
import 'recap_rules.dart';

/// Where the viewer's own choice of the recap's sound is kept on the device.
const String recapSoundKey = 'eyzflow-recap-sound';

/// The viewer's own choice of the recap's sound on this device, or null when
/// they never toggled it (the player's default applies).
Future<bool?> readRecapSound() async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return switch (prefs.getString(recapSoundKey)) {
      'on' => true,
      'off' => false,
      _ => null,
    };
  } on Object {
    return null;
  }
}

/// Remembers the viewer's choice; a failure keeps it for this recap only.
Future<void> writeRecapSound(bool on) async {
  try {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(recapSoundKey, on ? 'on' : 'off');
  } on Object {
    // Not remembered: it applies to this recap only.
  }
}

/// The recap's moments of the film, played on the film's own player from the
/// main stream: no second player, no second decoder or DRM session.
///
/// [begin] holds playback reporting ([hold]), caps the quality and silences
/// the film; each [show] seeks to a moment, plays it, and reports
/// `onShowing` once a frame of it plays; [end] puts the film back where the
/// viewer was, with its volume, and lets it report again.
final class RecapMoments implements RecapMomentPlayer {
  RecapMoments({
    required this.controller,
    required this.hold,
    this.volume,
    this.setVolume,
    this.capQuality,
    this.seekExact,
  });

  /// The film's player.
  final VideoplaybackController? Function() controller;

  /// True: nothing counts as watching (progress, analytics, royalty seconds,
  /// signals, ads); false: as before.
  final void Function(bool held) hold;

  /// The film's volume, 0 to 1, and its setter; without them the moments
  /// play at the film's own volume.
  final double Function()? volume;
  final Future<void> Function(double volume)? setVolume;

  /// Caps the picture at [recapVideoMaxHeight] (true) or lifts the cap.
  final Future<void> Function(bool capped)? capQuality;

  /// A seek that lands on the exact time, not the keyframe before it (which
  /// can be a whole segment earlier, and would play hidden until the moment
  /// starts). Without it the controller's own seek is used.
  final Future<void> Function(Duration position)? seekExact;

  Future<void> _seek(VideoplaybackController c, Duration to) =>
      (seekExact ?? c.seekTo)(to);

  double? _viewer;
  double _savedVolume = 1;
  bool _sound = false;
  bool _paused = false;
  bool _audible = false;
  bool _showing = false;
  RecapVideoMoment? _moment;
  void Function()? _onShowing;
  void Function(VideoplaybackValue)? _listener;
  Timer? _fade;
  double _level = 0;

  /// Whether the moments play with sound now.
  bool get sound => _sound;

  /// Sets the starting sound before [begin] (the viewer's choice, else the
  /// default).
  set initialSound(bool on) => _sound = on;

  Future<void>? _beginning;

  @override
  Future<void> begin(double viewerPosition) {
    if (_viewer != null) return _beginning ?? Future<void>.value();
    return _beginning = _begin(viewerPosition);
  }

  Future<void> _begin(double viewerPosition) async {
    _viewer = viewerPosition;
    _paused = false;
    _savedVolume = volume?.call() ?? 1;
    // The pause reaches the player's reporting first, so the moments that
    // follow are never counted.
    final VideoplaybackController? c = controller();
    if (c != null) await _untilPaused(c);
    hold(true);
    await _setLevel(0);
    await capQuality?.call(true);
  }

  Future<void> _untilPaused(VideoplaybackController c) async {
    if (c.value.isPaused || !c.value.isPlaying) return;
    final Completer<void> paused = Completer<void>();
    void listener(VideoplaybackValue v) {
      if (!v.isPlaying && !paused.isCompleted) paused.complete();
    }

    c.addListener(listener);
    try {
      await paused.future.timeout(
        const Duration(milliseconds: 800),
        onTimeout: () {},
      );
    } finally {
      c.removeListener(listener);
    }
  }

  @override
  void show(
    RecapVideoMoment moment, {
    required void Function() onShowing,
    String? stream,
  }) {
    final VideoplaybackController? c = controller();
    if (c == null || _viewer == null) return;
    _detach(c);
    _moment = moment;
    _onShowing = onShowing;
    _showing = false;
    _audible = false;
    void listener(VideoplaybackValue value) => _onValue(c, value);
    _listener = listener;
    c.addListener(listener);
    unawaited(() async {
      // Not before reporting is held.
      await _beginning;
      if (!identical(_listener, listener)) return;
      await _seek(c, _seconds(moment.from));
      if (!identical(_listener, listener) || _paused) return;
      await c.play();
    }());
  }

  void _onValue(VideoplaybackController c, VideoplaybackValue value) {
    final RecapVideoMoment? moment = _moment;
    final Duration? at = value.position;
    if (moment == null || at == null) return;
    final double t = at.inMilliseconds / 1000;
    // A frame of the moment plays: the position moved past where it starts.
    if (!_showing &&
        value.isPlaying &&
        t >= moment.from + 0.1 &&
        t < moment.until) {
      _showing = true;
      _audible = true;
      _onShowing?.call();
      if (_sound) _fadeTo(recapSoundVolume, recapSoundFade);
    }
    final double fadeOutAt =
        moment.until - recapSoundFade.inMilliseconds / 1000;
    if (_audible && t >= fadeOutAt) {
      _audible = false;
      _fadeTo(0, recapSoundFade);
    }
    if (t >= moment.until && value.isPlaying) unawaited(c.pause());
  }

  @override
  void setPaused(bool paused) {
    _paused = paused;
    final VideoplaybackController? c = controller();
    final RecapVideoMoment? moment = _moment;
    if (c == null || moment == null) return;
    final double t = (c.value.position?.inMilliseconds ?? 0) / 1000;
    if (paused) {
      unawaited(c.pause());
    } else if (t < moment.until) {
      unawaited(c.play());
    }
  }

  @override
  void stop() {
    final VideoplaybackController? c = controller();
    if (c == null) return;
    final bool had = _moment != null;
    _detach(c);
    _silence();
    if (had) unawaited(c.pause());
  }

  @override
  void setSound(bool on) {
    _sound = on;
    if (!_audible) return;
    _fadeTo(
      on ? recapSoundVolume : 0,
      on ? recapSoundFade : const Duration(milliseconds: 200),
    );
  }

  @override
  Future<void> end({bool restore = true}) async {
    final double? viewer = _viewer;
    if (viewer == null) return;
    final VideoplaybackController? c = controller();
    if (c != null) _detach(c);
    _silence();
    await _beginning;
    _viewer = null;
    _beginning = null;
    await capQuality?.call(false);
    await setVolume?.call(_savedVolume);
    if (!restore || c == null) {
      hold(false);
      return;
    }
    await c.pause();
    final Duration back = _seconds(viewer);
    final Duration? now = c.value.position;
    if (now == null || (now - back).abs() > const Duration(milliseconds: 50)) {
      await _seek(
        c,
        back,
      ).timeout(const Duration(seconds: 4), onTimeout: () {});
      await _untilNear(c, back);
    }
    hold(false);
  }

  /// Waits until the player reports a position close to [target] (at most
  /// four seconds), so the reporting that resumes sees no jump.
  Future<void> _untilNear(VideoplaybackController c, Duration target) async {
    bool near(VideoplaybackValue v) {
      final Duration? p = v.position;
      return p != null && (p - target).abs() < const Duration(seconds: 2);
    }

    if (near(c.value)) return;
    final Completer<void> done = Completer<void>();
    void listener(VideoplaybackValue v) {
      if (near(v) && !done.isCompleted) done.complete();
    }

    c.addListener(listener);
    try {
      await done.future.timeout(const Duration(seconds: 4), onTimeout: () {});
    } finally {
      c.removeListener(listener);
    }
  }

  void _detach(VideoplaybackController c) {
    final void Function(VideoplaybackValue)? listener = _listener;
    _listener = null;
    _moment = null;
    _onShowing = null;
    _showing = false;
    if (listener != null) c.removeListener(listener);
  }

  void _silence() {
    _audible = false;
    _fade?.cancel();
    _fade = null;
    unawaited(_setLevel(0));
  }

  /// Moves the volume to [to] over [over], in small steps.
  void _fadeTo(double to, Duration over) {
    _fade?.cancel();
    const Duration step = Duration(milliseconds: 40);
    final double from = _level;
    final int steps = (over.inMilliseconds / step.inMilliseconds).ceil();
    if (steps <= 0) {
      unawaited(_setLevel(to));
      return;
    }
    int i = 0;
    _fade = Timer.periodic(step, (Timer timer) {
      i += 1;
      final double t = (i / steps).clamp(0, 1);
      unawaited(_setLevel(from + (to - from) * t));
      if (t >= 1) timer.cancel();
    });
  }

  Future<void> _setLevel(double level) async {
    _level = level;
    await setVolume?.call(level);
  }

  static Duration _seconds(double s) =>
      Duration(milliseconds: (s * 1000).round());
}
