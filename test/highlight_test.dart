import 'package:eyzflow_player/src/core/thumbnails.dart';
import 'package:eyzflow_player/src/player/highlight_playback.dart';
import 'package:eyzflow_player/src/player/player_policy.dart';
import 'package:eyzflow_player/src/signals/highlight.dart';
import 'package:eyzflow_player/src/signals/stream_signals.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Duration _s(num seconds) => Duration(milliseconds: (seconds * 1000).round());

/// 75 s from 20 s, as the backend writes one.
final StreamSignal _highlight = StreamSignal(
  id: 'eyz-highlight',
  type: StreamSignalType.highlight,
  start: _s(20),
  end: _s(95),
);

/// A controller that records what it is told and reports what a test sets.
final class _FakeController implements VideoplaybackController {
  VideoplaybackValue _value = const VideoplaybackValue();
  final List<String> log = <String>[];
  final List<void Function(VideoplaybackValue)> _listeners =
      <void Function(VideoplaybackValue)>[];

  void emit(VideoplaybackValue value) {
    _value = value;
    for (final void Function(VideoplaybackValue) l in List.of(_listeners)) {
      l(value);
    }
  }

  int get listeners => _listeners.length;

  @override
  VideoplaybackValue get value => _value;

  @override
  Future<void> initialize() async => log.add('initialize');

  @override
  Future<void> play() async => log.add('play');

  @override
  Future<void> pause() async => log.add('pause');

  @override
  Future<void> seekTo(Duration position) async =>
      log.add('seek ${position.inMilliseconds}');

  @override
  void addListener(void Function(VideoplaybackValue) listener) =>
      _listeners.add(listener);

  @override
  void removeListener(void Function(VideoplaybackValue) listener) =>
      _listeners.remove(listener);

  @override
  Future<void> dispose() async => log.add('dispose');
}

/// A guard whose moves land in [log].
({HighlightGuard guard, List<String> log}) _guard({bool loop = false}) {
  final List<String> log = <String>[];
  final HighlightGuard guard = HighlightGuard(
    highlight: _highlight,
    seek: (Duration p) => log.add('seek ${p.inMilliseconds}'),
    pause: () => log.add('pause'),
    play: () => log.add('play'),
    loop: loop,
    onEnd: () => log.add('end'),
  );
  return (guard: guard, log: log);
}

void main() {
  group('highlightStep', () {
    test('plays inside, goes to the start before it, ends at its end', () {
      expect(highlightStep(_highlight, _s(0)), HighlightStep.toStart);
      expect(highlightStep(_highlight, _s(19.4)), HighlightStep.toStart);
      // Within half a second of the start is inside: a seek that lands a
      // little short is not sent back.
      expect(highlightStep(_highlight, _s(19.6)), HighlightStep.play);
      expect(highlightStep(_highlight, _s(20)), HighlightStep.play);
      expect(highlightStep(_highlight, _s(94.7)), HighlightStep.play);
      expect(highlightStep(_highlight, _s(94.8)), HighlightStep.end);
      expect(highlightStep(_highlight, _s(200)), HighlightStep.end);
    });
  });

  group('the seek bar', () {
    test('covers only the highlight, clamped', () {
      expect(highlightLength(_highlight), _s(75));
      expect(highlightPosition(_highlight, _s(10)), Duration.zero);
      expect(highlightPosition(_highlight, _s(50)), _s(30));
      expect(highlightPosition(_highlight, _s(120)), _s(75));
    });

    test('maps back into the stream, clamped', () {
      expect(highlightToStream(_highlight, Duration.zero), _s(20));
      expect(highlightToStream(_highlight, _s(30)), _s(50));
      expect(highlightToStream(_highlight, _s(-5)), _s(20));
      expect(highlightToStream(_highlight, _s(500)), _s(95));
    });

    test('a value as the seek bar sees it', () {
      final VideoplaybackValue seen = highlightValue(
        _highlight,
        VideoplaybackValue(
          position: _s(50),
          duration: _s(3600),
          isPlaying: true,
        ),
      );
      expect(seen.position, _s(30));
      expect(seen.duration, _s(75));
      expect(seen.isPlaying, isTrue);
      expect(
        highlightValue(_highlight, const VideoplaybackValue()).position,
        isNull,
      );
    });
  });

  test('highlightStartAt keeps a start inside the highlight only', () {
    expect(highlightStartAt(_highlight, null), _s(20));
    expect(highlightStartAt(_highlight, _s(5)), _s(20));
    expect(highlightStartAt(_highlight, _s(60)), _s(60));
    expect(highlightStartAt(_highlight, _s(300)), _s(20));
  });

  group('HighlightGuard', () {
    test('plays on inside the highlight', () {
      final g = _guard();
      for (final num t in <num>[20, 30, 60, 90]) {
        g.guard.value(position: _s(t), playing: true);
      }
      expect(g.log, isEmpty);
    });

    test('at the end: pauses and tells once', () {
      final g = _guard();
      g.guard
        ..value(position: _s(20), playing: true)
        ..value(position: _s(94.9), playing: true)
        // The player still says playing right after the pause.
        ..value(position: _s(95.1), playing: true)
        ..value(position: _s(95.2), paused: true)
        ..value(position: _s(95.2), paused: true);
      expect(g.log, <String>['pause', 'end']);
      expect(g.guard.ended, isTrue);
    });

    test('Play at the end starts the highlight over', () {
      final g = _guard();
      g.guard
        ..value(position: _s(20), playing: true)
        ..value(position: _s(95), playing: true)
        ..value(position: _s(95), paused: true)
        ..playRequested();
      expect(g.log, <String>['pause', 'end', 'seek 20000']);
      expect(g.guard.ended, isFalse);
      // It plays again from the start, and ends (and tells) again.
      g.guard
        ..value(position: _s(95), playing: true) // stale, before the seek
        ..value(position: _s(20), playing: true)
        ..value(position: _s(95), playing: true);
      expect(g.log, <String>['pause', 'end', 'seek 20000', 'pause', 'end']);
    });

    test('playing at the end after a paused report (not through the '
        'controls) starts it over', () {
      final g = _guard();
      g.guard
        ..value(position: _s(20), playing: true)
        ..value(position: _s(95), playing: true)
        ..value(position: _s(95), paused: true)
        ..value(position: _s(95), playing: true);
      expect(g.log, <String>['pause', 'end', 'seek 20000']);
    });

    test('buffering after the pause at the end is not the viewer pressing '
        'play', () {
      final g = _guard();
      g.guard
        ..value(position: _s(20), playing: true)
        ..value(position: _s(95), playing: true)
        // Neither playing nor paused: the player buffers.
        ..value(position: _s(95))
        ..value(position: _s(95), playing: true)
        ..value(position: _s(95), paused: true);
      expect(g.log, <String>['pause', 'end']);
      expect(g.guard.ended, isTrue);
    });

    test('with loop, the end starts it again and plays on', () {
      final g = _guard(loop: true);
      g.guard
        ..value(position: _s(20), playing: true)
        ..value(position: _s(95), playing: true)
        // Stale reports of the old position while the seek lands.
        ..value(position: _s(95), playing: true)
        ..value(position: _s(95), playing: true)
        ..value(position: _s(20.2), playing: true);
      expect(g.log, <String>['seek 20000', 'play']);
      expect(g.guard.ended, isFalse);
    });

    test('a highlight running to the film\'s end ends on completion', () {
      final g = _guard();
      g.guard
        ..value(position: _s(20), playing: true)
        ..value(position: _s(80), completed: true);
      expect(g.log, <String>['pause', 'end']);
    });

    test('before the highlight (a seek with the remote): back to its start, '
        'once while the seek lands', () {
      final g = _guard();
      g.guard
        ..value(position: _s(20), playing: true)
        ..value(position: _s(5), playing: true)
        ..value(position: _s(5), playing: true)
        // ExoPlayer lands on a keyframe a little before the start.
        ..value(position: _s(17), playing: true)
        ..value(position: _s(18), playing: true)
        ..value(position: _s(20), playing: true);
      expect(g.log, <String>['seek 20000']);
    });

    test('opening: positions before the start wait for playback to get '
        'there', () {
      final g = _guard();
      g.guard
        ..value(position: Duration.zero)
        ..value(position: Duration.zero)
        ..value(position: _s(17), playing: true)
        ..value(position: _s(20), playing: true);
      expect(g.log, isEmpty);
    });

    test('a seek that never lands is tried again', () {
      final g = _guard();
      for (var i = 0; i < HighlightGuard.landingReports; i++) {
        g.guard.value(position: _s(2), playing: true);
      }
      expect(g.log, <String>['seek 20000']);
    });

    test('the viewer going back into the highlight after its end', () {
      final g = _guard();
      g.guard
        ..value(position: _s(20), playing: true)
        ..value(position: _s(95), playing: true)
        ..value(position: _s(95), paused: true)
        ..value(position: _s(50), paused: true);
      expect(g.guard.ended, isFalse);
      g.guard.playRequested();
      expect(g.log, <String>['pause', 'end']);
    });
  });

  group('HighlightPlaybackController', () {
    test('reports and seeks on the highlight\'s seek bar', () async {
      final _FakeController inner = _FakeController();
      final HighlightPlaybackController controller =
          HighlightPlaybackController(inner, highlight: _highlight);
      final List<Duration?> seen = <Duration?>[];
      void listener(VideoplaybackValue v) => seen.add(v.position);
      controller.addListener(listener);
      inner.emit(VideoplaybackValue(position: _s(50), duration: _s(3600)));
      expect(seen, <Duration?>[_s(30)]);
      expect(controller.value.duration, _s(75));
      await controller.seekTo(_s(10));
      await controller.seekTo(_s(100));
      expect(inner.log, <String>['seek 30000', 'seek 95000']);
      controller.removeListener(listener);
      expect(inner.listeners, 0);
      // The session owns the film's controller.
      await controller.initialize();
      await controller.dispose();
      expect(inner.log, isNot(contains('dispose')));
      expect(inner.log, isNot(contains('initialize')));
      expect(await controller.audioTracks(), isEmpty);
    });

    test('Play at the end starts the highlight over first', () async {
      final _FakeController inner = _FakeController();
      final List<String> log = inner.log;
      final HighlightGuard guard = HighlightGuard(
        highlight: _highlight,
        seek: (Duration p) => log.add('guard seek ${p.inMilliseconds}'),
        pause: () => log.add('guard pause'),
        play: () => log.add('guard play'),
      );
      final HighlightPlaybackController controller =
          HighlightPlaybackController(
            inner,
            highlight: _highlight,
            guard: guard,
          );
      guard
        ..value(position: _s(20), playing: true)
        ..value(position: _s(95), playing: true);
      await controller.play();
      expect(log, <String>['guard pause', 'guard seek 20000', 'play']);
    });
  });

  test('highlightThumbnails moves the tiles to the seek bar', () {
    final ThumbnailTrack track = ThumbnailTrack(<ThumbnailTile>[
      for (var i = 0; i < 30; i++)
        ThumbnailTile(
          start: _s(i * 5),
          end: _s(i * 5 + 5),
          image: Uri.parse('https://cdn.example.com/sprite.jpg'),
          x: i,
          y: 0,
          width: 199,
          height: 112,
        ),
    ]);
    final ThumbnailTrack moved = highlightThumbnails(track, _s(20));
    // 0 on the highlight's seek bar is the film's 20 s.
    expect(moved.at(Duration.zero)?.x, 4);
    expect(moved.at(_s(30))?.x, 10);
  });

  group('HighlightVolumeKeys', () {
    testWidgets('volume up turns the sound on while muted', (tester) async {
      final ValueNotifier<bool> muted = ValueNotifier<bool>(true);
      var soundOn = 0;
      final FocusNode node = FocusNode();
      await tester.pumpWidget(
        MaterialApp(
          home: HighlightVolumeKeys(
            muted: muted,
            onSoundOn: () => soundOn++,
            child: Focus(focusNode: node, autofocus: true, child: Container()),
          ),
        ),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
      expect(soundOn, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
      expect(soundOn, 1);
      muted.value = false;
      await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeMute);
      expect(soundOn, 1);
      node.dispose();
      muted.dispose();
    });
  });

  group('HighlightControls', () {
    Future<
      ({_FakeController inner, ValueNotifier<bool> muted, List<bool> sound})
    >
    pump(WidgetTester tester) async {
      final _FakeController inner = _FakeController();
      final ValueNotifier<bool> muted = ValueNotifier<bool>(true);
      final List<bool> sound = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HighlightControls(
              controller: HighlightPlaybackController(
                inner,
                highlight: _highlight,
              ),
              muted: muted,
              onSound: sound.add,
            ),
          ),
        ),
      );
      await tester.pump();
      return (inner: inner, muted: muted, sound: sound);
    }

    testWidgets('the seek bar runs over the highlight only', (tester) async {
      final f = await pump(tester);
      f.inner.emit(
        VideoplaybackValue(
          position: _s(50),
          duration: _s(3600),
          isPlaying: true,
        ),
      );
      await tester.pump();
      final Slider slider = tester.widget<Slider>(
        find.byKey(const ValueKey<String>('eyzflow-highlight-seek-bar')),
      );
      expect(slider.max, 75000);
      expect(slider.value, 30000);
      expect(find.text('0:30'), findsOneWidget);
      expect(find.text('1:15'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('the sound button stays up while muted and turns it on', (
      tester,
    ) async {
      final f = await pump(tester);
      f.inner.emit(VideoplaybackValue(position: _s(20), isPlaying: true));
      // Long after the controls hid.
      await tester.pump(const Duration(seconds: 5));
      await tester.tap(
        find.byKey(const ValueKey<String>('eyzflow-highlight-sound')),
      );
      expect(f.sound, <bool>[true]);
      expect(find.bySemanticsLabel('Turn sound on'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('play and pause go to the film', (tester) async {
      final f = await pump(tester);
      f.inner.emit(VideoplaybackValue(position: _s(95), isPaused: true));
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('eyzflow-highlight-play')),
      );
      expect(f.inner.log, <String>['play']);
      f.inner.emit(VideoplaybackValue(position: _s(21), isPlaying: true));
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('eyzflow-highlight-play')),
      );
      expect(f.inner.log, <String>['play', 'pause']);
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
