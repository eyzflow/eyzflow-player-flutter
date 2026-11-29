import 'package:eyzflow_player/eyzflow_player.dart';
import 'package:eyzflow_player/src/bloc/videoplayer_feature_bloc.dart';
import 'package:eyzflow_player/src/player/player_policy.dart';
import 'package:eyzflow_player/src/player/system_video_player.dart';
import 'package:eyzflow_player/src/recap/recap_controller.dart';
import 'package:eyzflow_player/src/recap/recap_moments.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const EYZFlowSource _source = EYZFlowSource(
  id: 'stream-1',
  title: 'Film',
  sourceType: EYZFlowTrailer('cat-1'),
);
final VideoplayerTarget _target = VideoplayerTrailerTarget(_source);

RecapSlide _slide(double start, double at, String title, {bool own = true}) =>
    RecapSlide(
      start: start,
      end: start + 6,
      image: 'images/$title.jpg',
      imageUrl: Uri.parse('https://cdn.test/images/$title.jpg'),
      at: at,
      ownMoment: own,
      priority: null,
      title: title,
      body: 'What happened in $title.',
    );

final EYZFlowRecap _recap = EYZFlowRecap(
  url: Uri.parse('https://cdn.test/recap.en.vtt'),
  language: 'en',
  title: 'The Film',
  slides: <RecapSlide>[
    _slide(0, 60, 'Lake'),
    _slide(6, 120, 'Call'),
    _slide(12, 200, 'Police'),
    _slide(18, 900, 'Later'),
  ],
);

/// [_Controller] with tracks, for the TV overlay.
final class _TvController extends _Controller implements VideoplaybackTracks {
  @override
  Future<List<PlayerAudioTrack>> audioTracks() async => const [];

  @override
  Future<List<PlayerTextTrack>> textTracks() async => const [];

  @override
  int? get selectedAudioTrackId => null;

  @override
  int? get selectedTextTrackId => null;

  @override
  Future<bool> selectAudioTrack(int trackId) async => false;

  @override
  Future<bool> selectTextTrack(int? trackId) async => false;
}

/// [_Controller] with English and German audio, recording each switch.
final class _LanguagesController extends _Controller
    implements VideoplaybackTracks {
  final List<int> audioSwitches = <int>[];

  @override
  int? selectedAudioTrackId = 0;

  @override
  int? selectedTextTrackId;

  @override
  Future<List<PlayerAudioTrack>> audioTracks() async => const [
    PlayerAudioTrack(trackId: 0, language: 'en'),
    PlayerAudioTrack(trackId: 1, language: 'de'),
  ];

  @override
  Future<List<PlayerTextTrack>> textTracks() async => const [];

  @override
  Future<bool> selectAudioTrack(int trackId) async {
    audioSwitches.add(trackId);
    selectedAudioTrackId = trackId;
    return true;
  }

  @override
  Future<bool> selectTextTrack(int? trackId) async => true;
}

/// A player controller the test drives: it records what the player asks of
/// it and reports what the test emits.
final class _Controller implements VideoplaybackController {
  VideoplaybackValue _value = const VideoplaybackValue();
  final List<void Function(VideoplaybackValue)> _listeners =
      <void Function(VideoplaybackValue)>[];
  final List<Duration> seeks = <Duration>[];
  var plays = 0;
  var pauses = 0;

  @override
  VideoplaybackValue get value => _value;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> play() async => plays++;

  @override
  Future<void> pause() async {
    pauses++;
    emit(
      VideoplaybackValue(
        position: _value.position,
        duration: _value.duration,
        isPaused: true,
      ),
    );
  }

  @override
  Future<void> seekTo(Duration position) async => seeks.add(position);

  @override
  void addListener(void Function(VideoplaybackValue) listener) =>
      _listeners.add(listener);

  @override
  void removeListener(void Function(VideoplaybackValue) listener) =>
      _listeners.remove(listener);

  @override
  Future<void> dispose() async {}

  void emit(VideoplaybackValue value) {
    _value = value;
    for (final listener in List.of(_listeners)) {
      listener(value);
    }
  }

  void at(double seconds, {bool playing = true}) => emit(
    VideoplaybackValue(
      position: Duration(milliseconds: (seconds * 1000).round()),
      duration: const Duration(hours: 2),
      isPlaying: playing,
      isPaused: !playing,
    ),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  Future<_Controller> mount(
    WidgetTester tester, {
    required RecapScopeData scope,
    List<PlaybackEvent>? events,
    bool tv = false,
    _Controller? player,
    PlayerOptions options = const PlayerOptions(),
  }) async {
    final _Controller controller =
        player ?? (tv ? _TvController() : _Controller());
    await tester.pumpWidget(
      MaterialApp(
        home: RecapScope(
          key: UniqueKey(),
          data: scope,
          child: Scaffold(
            body: BlocProvider(
              create: (_) => VideoplayerFeatureBloc(target: _target),
              child: SystemVideoPlayer(
                key: UniqueKey(),
                target: _target,
                createController: (_) async => controller,
                onPlaybackEvent: events?.add,
                useSharedOverlay: tv,
                options: options,
                loadSignals: (_) async => const <StreamSignal>[],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return controller;
  }

  testWidgets('after a resume the Recap button shows over the video; it opens '
      'the slides up to the position and closing plays on', (tester) async {
    final List<RecapOpened> opened = <RecapOpened>[];
    var closed = 0;
    final _Controller controller = await mount(
      tester,
      scope: RecapScopeData(
        film: _recap,
        resumed: true,
        onOpen: opened.add,
        onClose: () => closed++,
      ),
    );
    controller.at(400);
    await tester.pump();
    expect(find.text('Recap'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('eyzflow-recap-offer')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(controller.pauses, 1);
    expect(opened.single.slides, 3);
    expect(opened.single.title, 'The Film');
    expect(find.text('Lake'), findsOneWidget);
    expect(find.text('What happened in Lake.'), findsOneWidget);
    // No slide numbers anywhere.
    expect(find.textContaining('1 / 3'), findsNothing);
    expect(find.textContaining('1/3'), findsNothing);

    // Each slide moves on by itself after its cue length.
    await tester.pump(const Duration(seconds: 6, milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.text('Call'), findsOneWidget);

    final int playsBefore = controller.plays;
    await tester.tap(
      find.byKey(const ValueKey<String>('eyzflow-recap-continue')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Call'), findsNothing);
    expect(controller.plays, playsBefore + 1);
    expect(closed, 1);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('no button over the video without a resume; nothing before 5 '
      'minutes', (tester) async {
    final _Controller controller = await mount(
      tester,
      scope: RecapScopeData(film: _recap),
    );
    controller.at(400);
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('eyzflow-recap-offer')),
      findsNothing,
    );

    final _Controller early = await mount(
      tester,
      scope: RecapScopeData(film: _recap, resumed: true),
    );
    early.at(200);
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('eyzflow-recap-offer')),
      findsNothing,
    );
  });

  testWidgets('a resume whose first reports say 0 still counts from where it '
      'plays', (tester) async {
    final _Controller controller = await mount(
      tester,
      scope: RecapScopeData(film: _recap, resumed: true),
    );
    controller.at(0, playing: false);
    await tester.pump();
    controller.at(400);
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('eyzflow-recap-offer')),
      findsOneWidget,
    );
    controller.at(425);
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('eyzflow-recap-offer')),
      findsNothing,
    );
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('TV: the Recap button in the bottom row opens the recap with '
      'the remote inside it; Back closes only the recap', (tester) async {
    var closed = 0;
    final _Controller controller = await mount(
      tester,
      tv: true,
      scope: RecapScopeData(film: _recap, onClose: () => closed++),
    );
    controller.at(400);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    // Wake the overlay; the Recap button sits in its bottom row.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(const Duration(milliseconds: 400));
    final Finder button = find.byKey(const Key('player_controls_recap'));
    expect(button, findsOneWidget);
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Lake'), findsOneWidget);
    final FocusNode? focused = FocusManager.instance.primaryFocus;
    // The slideshow itself has focus, no button: left and right step.
    expect(focused?.debugLabel, 'recap.root');

    // `escape` stands in for `goBack` (Tizen's Back), which has no
    // simulatable physical key.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Lake'), findsNothing);
    expect(closed, 1);
    // The player is still there: Back did not leave it.
    expect(find.byType(SystemVideoPlayer), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('prominent after a long break', (tester) async {
    final _Controller controller = await mount(
      tester,
      scope: RecapScopeData(
        film: _recap,
        resumed: true,
        resumedAfterBreak: true,
      ),
    );
    controller.at(400);
    await tester.pump();
    expect(find.text('Catch up'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('recap with video: the moments play on the film, nothing counts '
      'as watching, and closing goes back to the viewer', (tester) async {
    final List<PlaybackEvent> events = <PlaybackEvent>[];
    final _Controller controller = await mount(
      tester,
      events: events,
      scope: RecapScopeData(film: _recap, resumed: true, video: true),
    );
    controller.at(399);
    controller.at(400);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('eyzflow-recap-offer')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final int eventsAtOpen = events.length;
    expect(events.last, isA<PlaybackPaused>());

    // The first slide lands, then its moment plays from #t=60.
    await tester.pump(const Duration(milliseconds: 900));
    expect(controller.seeks.last, const Duration(seconds: 60));
    controller.at(60.05);
    controller.at(61);
    await tester.pump();
    controller.at(62);
    await tester.pump();
    // Nothing reached the app while the moment played.
    expect(events.length, eventsAtOpen);

    await tester.tap(find.byKey(const ValueKey<String>('eyzflow-recap-close')));
    await tester.pump();
    expect(controller.seeks.last, const Duration(seconds: 400));
    controller.at(400, playing: false);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    // Back where the viewer was, without a seek reported, and playing on.
    expect(events.whereType<PlaybackSeeked>(), isEmpty);
    controller.at(401);
    await tester.pump();
    expect(events.length, greaterThan(eventsAtOpen));
    expect(events.whereType<PlaybackSeeked>(), isEmpty);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('the film starts in the app audio language; recap moments play '
      'in it and the viewer audio comes back after', (tester) async {
    final List<PlaybackEvent> events = <PlaybackEvent>[];
    final _LanguagesController controller = _LanguagesController();
    await mount(
      tester,
      events: events,
      player: controller,
      options: const PlayerOptions(preferredAudioLanguage: 'deu'),
      scope: RecapScopeData(film: _recap, resumed: true, video: true),
    );
    await tester.pump();
    // German from the start.
    expect(controller.audioSwitches, <int>[1]);

    // The viewer picks English, then opens the recap.
    controller.selectedAudioTrackId = 0;
    controller.at(399);
    controller.at(400);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('eyzflow-recap-offer')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.audioSwitches, <int>[1, 1]);

    await tester.tap(find.byKey(const ValueKey<String>('eyzflow-recap-close')));
    await tester.pump();
    controller.at(400, playing: false);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.audioSwitches, <int>[1, 1, 0]);
    expect(events.whereType<PlaybackAudioTrackChanged>(), isEmpty);
    await tester.pump(const Duration(seconds: 2));
  });

  group('RecapMoments', () {
    test('holds reporting, stops at the moment\'s end, fades the sound and '
        'restores the volume', () async {
      final _Controller controller = _Controller()..at(500, playing: false);
      final List<bool> holds = <bool>[];
      final List<double> volumes = <double>[];
      final List<bool> caps = <bool>[];
      final RecapMoments moments = RecapMoments(
        controller: () => controller,
        hold: holds.add,
        volume: () => 0.8,
        setVolume: (double v) async => volumes.add(v),
        capQuality: (bool capped) async => caps.add(capped),
      )..setSound(true);
      await moments.begin(500);
      expect(holds, <bool>[true]);
      expect(caps, <bool>[true]);
      expect(volumes.last, 0);

      var showing = 0;
      moments.show((from: 60, until: 68), onShowing: () => showing++);
      await Future<void>.delayed(Duration.zero);
      expect(controller.seeks.last, const Duration(seconds: 60));
      controller.at(60.2);
      expect(showing, 1);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(volumes.last, closeTo(recapSoundVolume, 0.001));
      controller.at(67.6);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      expect(volumes.last, 0);
      final int pauses = controller.pauses;
      controller.at(68.1);
      expect(controller.pauses, pauses + 1);

      final Future<void> ended = moments.end();
      await Future<void>.delayed(Duration.zero);
      controller.at(500, playing: false);
      await ended;
      expect(controller.seeks.last, const Duration(seconds: 500));
      expect(caps.last, isFalse);
      expect(volumes.last, 0.8);
      expect(holds, <bool>[true, false]);
    });
  });

  test('the viewer\'s sound choice is remembered and wins', () async {
    expect(await readRecapSound(), isNull);
    await writeRecapSound(true);
    expect(await readRecapSound(), isTrue);
    await writeRecapSound(false);
    expect(await readRecapSound(), isFalse);
  });
}
