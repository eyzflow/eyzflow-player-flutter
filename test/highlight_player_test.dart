import 'dart:convert';

import 'package:eyzflow_player/eyzflow_player.dart';
import 'package:eyzflow_player/src/bloc/player_controls_bloc.dart';
import 'package:eyzflow_player/src/bloc/videoplayer_feature_bloc.dart';
import 'package:eyzflow_player/src/player/player_controls.dart';
import 'package:eyzflow_player/src/player/player_policy.dart';
import 'package:eyzflow_player/src/player/system_video_player.dart';
import 'package:eyzflow_player/src/player/tizen_avplay_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const VideoplayerTarget _film = VideoplayerTrailerTarget(
  EYZFlowSource(id: 'film', title: 'Film'),
);

Duration _s(num seconds) => Duration(milliseconds: (seconds * 1000).round());

final StreamSignal _highlight = StreamSignal(
  id: 'eyz-highlight',
  type: StreamSignalType.highlight,
  start: _s(20),
  end: _s(95),
);

/// An intro that overlaps the highlight, and the highlight.
final List<StreamSignal> _signals = <StreamSignal>[
  StreamSignal(
    id: 'eyz-intro',
    type: StreamSignalType.intro,
    start: _s(5),
    end: _s(65),
  ),
  _highlight,
];

final class _Content implements VideoplaybackController, VideoplaybackTracks {
  final List<void Function(VideoplaybackValue)> _listeners =
      <void Function(VideoplaybackValue)>[];
  final List<String> log = <String>[];
  VideoplaybackValue _value = const VideoplaybackValue();

  void tick(num seconds, {bool playing = true, bool completed = false}) {
    _value = VideoplaybackValue(
      position: _s(seconds),
      duration: const Duration(minutes: 10),
      isPlaying: playing,
      isPaused: !playing && !completed,
      isCompleted: completed,
    );
    for (final listener in List.of(_listeners)) {
      listener(_value);
    }
  }

  @override
  VideoplaybackValue get value => _value;
  @override
  Future<void> initialize() async {}
  @override
  Future<void> play() async => log.add('play');
  @override
  Future<void> pause() async => log.add('pause');
  @override
  Future<void> seekTo(Duration position) async =>
      log.add('seek ${position.inSeconds}');
  @override
  void addListener(void Function(VideoplaybackValue) listener) =>
      _listeners.add(listener);
  @override
  void removeListener(void Function(VideoplaybackValue) listener) =>
      _listeners.remove(listener);
  @override
  Future<void> dispose() async {}
  @override
  int? selectedAudioTrackId;
  @override
  int? selectedTextTrackId;
  @override
  Future<List<PlayerAudioTrack>> audioTracks() async =>
      const <PlayerAudioTrack>[];
  @override
  Future<List<PlayerTextTrack>> textTracks() async => const <PlayerTextTrack>[];
  @override
  Future<bool> selectAudioTrack(int trackId) async => true;
  @override
  Future<bool> selectTextTrack(int? trackId) async => true;
}

final class _Fixture {
  _Fixture(this.tester);

  final WidgetTester tester;
  final _Content content = _Content();
  final List<PlaybackEvent> events = <PlaybackEvent>[];
  var ends = 0;
  late VideoplayerFeatureBloc feature;

  PlayerOptions options({bool highlight = true, bool loop = false}) =>
      PlayerOptions(
        loop: loop,
        highlight: highlight
            ? PlayerHighlight(_highlight, onEnd: () => ends++)
            : null,
      );

  Future<void> mount({
    String route = 'phone',
    bool highlight = true,
    bool loop = false,
  }) async {
    final PlayerOptions o = options(highlight: highlight, loop: loop);
    feature = VideoplayerFeatureBloc(target: _film);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlocProvider<VideoplayerFeatureBloc>.value(
            value: feature,
            child: route == 'tizen'
                ? TizenAvplayPlayer(
                    target: _film,
                    createController: (_) async => content,
                    onPlaybackEvent: events.add,
                    options: o,
                    loadSignals: (Uri master) async => _signals,
                  )
                : SystemVideoPlayer(
                    target: _film,
                    useSharedOverlay: route == 'tv',
                    createController: (_) async => content,
                    onPlaybackEvent: events.add,
                    options: o,
                    loadSignals: (Uri master) async => _signals,
                  ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Iterable<StreamSignal> get reportedSignals => events
      .whereType<PlaybackSignalStarted>()
      .map((PlaybackSignalStarted e) => e.signal);
}

Finder _key(String key) => find.byKey(ValueKey<String>(key));

void main() {
  group('phone', () {
    testWidgets('starts at the highlight, with its own controls and no skip '
        'button', (tester) async {
      final _Fixture f = _Fixture(tester);
      await f.mount();
      // A trailer has no resume position: the highlight's start is the start.
      expect(f.content.log.first, 'seek 20');
      expect(_key('eyzflow-highlight-seek-bar'), findsOneWidget);
      expect(_key('eyzflow-highlight-sound'), findsOneWidget);

      // In the intro and the highlight: the intro is reported, no button.
      f.content.tick(25);
      await tester.pump();
      expect(_key('eyzflow-skip-signal'), findsNothing);
      expect(f.reportedSignals.map((StreamSignal s) => s.id), <String>[
        'eyz-intro',
      ]);
      final Slider bar = tester.widget<Slider>(
        _key('eyzflow-highlight-seek-bar'),
      );
      expect(bar.max, 75000);
      expect(bar.value, 5000);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('at the end: pauses, tells the app once, and stays', (
      tester,
    ) async {
      final _Fixture f = _Fixture(tester);
      await f.mount();
      f.content
        ..tick(20)
        ..tick(94.9)
        ..tick(95, playing: false)
        ..tick(95, playing: false);
      await tester.pump();
      expect(f.content.log.where((String l) => l == 'pause'), hasLength(1));
      expect(f.ends, 1);
      expect(
        f.feature.state.featureState,
        isNot(VideoplayerFeatureStatus.finished),
      );
      // Play starts it over.
      await tester.tap(_key('eyzflow-highlight-play'));
      expect(f.content.log.sublist(f.content.log.length - 2), <String>[
        'seek 20',
        'play',
      ]);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a highlight at the film\'s end does not close the player', (
      tester,
    ) async {
      final _Fixture f = _Fixture(tester);
      await f.mount();
      f.content
        ..tick(20)
        ..tick(600, playing: false, completed: true);
      await tester.pump();
      expect(f.ends, 1);
      expect(
        f.feature.state.featureState,
        isNot(VideoplayerFeatureStatus.finished),
      );
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('with loop, it starts again and plays on', (tester) async {
      final _Fixture f = _Fixture(tester);
      await f.mount(loop: true);
      f.content
        ..tick(20)
        ..tick(95);
      await tester.pump();
      expect(f.content.log.sublist(f.content.log.length - 2), <String>[
        'seek 20',
        'play',
      ]);
      expect(f.ends, 0);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('without the highlight option it plays as before', (
      tester,
    ) async {
      final _Fixture f = _Fixture(tester);
      await f.mount(highlight: false);
      expect(f.content.log, isNot(contains('seek 20')));
      expect(_key('eyzflow-highlight-seek-bar'), findsNothing);
      f.content.tick(25);
      await tester.pump();
      expect(_key('eyzflow-skip-signal'), findsOneWidget);
    });
  });

  group('TV', () {
    testWidgets('Android TV: the overlay\'s bar covers the highlight; volume '
        'up turns the sound on', (tester) async {
      final _Fixture f = _Fixture(tester);
      await f.mount(route: 'tv');
      f.content.tick(50);
      await tester.pump();
      final PlayerControls controls = tester.widget<PlayerControls>(
        find.byType(PlayerControls),
      );
      expect(controls.skipButton, isFalse);
      expect(controls.thumbnailOffset, _s(20));
      final PlayerControlsBloc bloc = BlocProvider.of<PlayerControlsBloc>(
        tester.element(find.byType(PlayerControls)),
      );
      await tester.pump();
      expect(bloc.state.position, _s(30));
      expect(bloc.state.duration, _s(75));

      // "Turn sound on" in the recap's place, with the volume-off icon.
      expect(controls.recap?.label, 'Turn sound on');
      expect(controls.recap?.icon, Icons.volume_off_rounded);
      expect(find.text('Turn sound on'), findsOneWidget);
      // The remote's volume up turns it on too, when the TV passes it on.
      await tester.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
      await tester.pump();
      expect(find.text('Turn sound on'), findsNothing);
      expect(
        tester.widget<PlayerControls>(find.byType(PlayerControls)).recap,
        isNull,
      );
    });

    testWidgets('Android TV: with the controls hidden, OK on the pill turns '
        'the sound on', (tester) async {
      final _Fixture f = _Fixture(tester);
      await f.mount(route: 'tv');
      f.content.tick(25);
      // Past the overlay's fade, so the pill holds the focus.
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Turn sound on'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(find.text('Turn sound on'), findsNothing);
    });

    testWidgets('Tizen: no skip button, the sound hint, and the end pauses', (
      tester,
    ) async {
      final _Fixture f = _Fixture(tester);
      await f.mount(route: 'tizen');
      await tester.pump();
      f.content.tick(25);
      await tester.pump();
      final PlayerControls controls = tester.widget<PlayerControls>(
        find.byType(PlayerControls),
      );
      expect(controls.skipButton, isFalse);
      expect(controls.thumbnailOffset, _s(20));
      expect(controls.recap?.label, 'Turn sound on');
      f.content.tick(95);
      await tester.pump();
      expect(f.content.log, contains('pause'));
      expect(f.ends, 1);
      expect(
        f.feature.state.featureState,
        isNot(VideoplayerFeatureStatus.finished),
      );
    });
  });

  group('EYZFlowPlayer', () {
    const String master = '''
#EXTM3U
#EXT-X-PROGRAM-DATE-TIME:1970-01-01T00:00:00.000Z
#EXT-X-DATERANGE:ID="eyz-highlight",CLASS="com.eyzflow.signal",START-DATE="1970-01-01T00:00:20.000Z",DURATION=75.000,X-EYZ-TYPE="highlight"
#EXTINF:6.000,
seg-1.m4s
#EXT-X-ENDLIST
''';

    const String tag = 'https://ads.example.com/ads?iu=/1/x';

    Future<VideoplayerFeatureView> mount(
      WidgetTester tester, {
      required bool hasHighlight,
      EYZFlowPlayback playback = EYZFlowPlayback.highlight,
      bool highlightMuted = true,
    }) async {
      final MockClient client = MockClient((http.Request request) async {
        if (request.url.path.endsWith('master.m3u8')) {
          return http.Response(hasHighlight ? master : '#EXTM3U\n', 200);
        }
        if (request.method == 'DELETE') return http.Response('', 204);
        if (request.url.path.endsWith('/watch-history')) {
          return http.Response('', 204);
        }
        return http.Response(jsonEncode({'id': 'ps_1'}), 201);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: EYZFlowPlayer(
            streamId: 'stream-1',
            title: 'Film',
            sourceType: const EYZFlowFilm('cat-1'),
            drmAuthorization: 'Bearer viewer',
            storefrontId: 'sf',
            offerId: 'offer-1',
            playback: playback,
            highlightMuted: highlightMuted,
            // Ads on, so leaving them out is the highlight's doing.
            config: const PlayerConfigOverride(
              features: PlayerFeaturesOverride(ads: true),
              ads: PlayerAdsConfig(adTagUrl: tag),
            ),
            httpClient: client,
            deviceIdStore: MemoryDeviceIdStore('device-1'),
            playerBuilder: (context, target) =>
                const SizedBox(key: Key('player')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('player')), findsOneWidget);
      return tester.widget<VideoplayerFeatureView>(
        find.byType(VideoplayerFeatureView),
      );
    }

    testWidgets('a stream with a highlight: only it plays, nothing saved', (
      tester,
    ) async {
      final VideoplayerFeatureView view = await mount(
        tester,
        hasHighlight: true,
        highlightMuted: false,
      );
      expect(view.options.highlight?.signal, _highlight);
      expect(view.options.highlight?.muted, isFalse);
      expect(view.options.ads, isNull);
      expect(view.watchProgressRecorder, isNull);
      expect(coordinatorOf(view).usage, isNull, reason: 'no royalties');
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('a stream without one plays like any other', (tester) async {
      final VideoplayerFeatureView view = await mount(
        tester,
        hasHighlight: false,
      );
      expect(view.options.highlight, isNull);
      expect(view.options.ads?.adTagUrl, tag);
      expect(view.watchProgressRecorder, isNotNull);
      expect(coordinatorOf(view).usage, isNotNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });

    testWidgets('full playback never reads the highlight', (tester) async {
      final VideoplayerFeatureView view = await mount(
        tester,
        hasHighlight: true,
        playback: EYZFlowPlayback.full,
      );
      expect(view.options.highlight, isNull);
      expect(view.options.ads?.adTagUrl, tag);
      expect(view.watchProgressRecorder, isNotNull);
      expect(coordinatorOf(view).usage, isNotNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  });
}

/// The coordinator the player view is keyed by.
PlaybackCoordinator coordinatorOf(VideoplayerFeatureView view) {
  final Object? key = (view.key! as ValueKey<Object?>).value;
  final (Object? coordinator, int _) = key! as (Object?, int);
  return coordinator! as PlaybackCoordinator;
}
