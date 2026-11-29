import 'dart:convert';

import 'package:eyzflow_player/eyzflow_player.dart';
import 'package:eyzflow_player/src/end_screen/end_screen.dart'
    show PlayerOverlayScope;
import 'package:eyzflow_player/src/episodes/episodes_scope.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Widget _app(EYZFlowPlayer player) => MaterialApp(home: player);

EYZFlowPlayer _player({
  required MockClient client,
  required List<EYZFlowSource> mounted,
  List<PlaybackLimitError>? limits,
  VoidCallback? onClose,
}) => EYZFlowPlayer(
  streamId: 'stream-1',
  title: 'Film',
  sourceType: const EYZFlowFilm('cat-1'),
  drmAuthorization: 'Bearer viewer',
  storefrontId: 'sf',
  httpClient: client,
  deviceIdStore: MemoryDeviceIdStore('device-1'),
  onLimitReached: limits?.add,
  onCloseRequested: onClose,
  playerBuilder: (context, target) {
    mounted.add(switch (target) {
      VideoplayerSourceTarget(:final source) => source,
      VideoplayerTrailerTarget(:final source) => source,
    });
    return const SizedBox(key: Key('player'));
  },
);

void main() {
  setUpAll(() => setEYZFlowPlayerLanguage('en'));
  _episodeTests();

  testWidgets('mounts the player with the built access token', (tester) async {
    final mounted = <EYZFlowSource>[];
    final client = MockClient((request) async {
      if (request.method == 'DELETE') return http.Response('', 204);
      return http.Response(jsonEncode({'id': 'ps_1'}), 201);
    });

    await tester.pumpWidget(_app(_player(client: client, mounted: mounted)));
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const Key('player')), findsOneWidget);
    final header = mounted.last.drmAccessHeader!;
    final payload = jsonDecode(utf8.decode(base64Decode(header))) as Map;
    expect(payload['parameters'], {
      'storefront_id': 'sf',
      'device_id': 'device-1',
      'playback_session_id': 'ps_1',
    });
    expect(mounted.last.sourceType, const EYZFlowFilm('cat-1'));

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('a stream limit shows its message instead of the player', (
    tester,
  ) async {
    final mounted = <EYZFlowSource>[];
    final limits = <PlaybackLimitError>[];
    var closed = 0;
    final client = MockClient(
      (_) async => http.Response(jsonEncode({'code': 'STREAM_LIMIT'}), 403),
    );

    await tester.pumpWidget(
      _app(
        _player(
          client: client,
          mounted: mounted,
          limits: limits,
          onClose: () => closed += 1,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(mounted, isEmpty);
    expect(limits.single.code, PlaybackLimitCode.streamLimit);
    expect(find.textContaining('too many screens'), findsOneWidget);
    await tester.tap(find.text('OK'));
    expect(closed, 1);
  });

  group('watch progress', () {
    late List<http.Request> requests;
    late MockClient client;

    setUp(() {
      requests = [];
      client = MockClient((request) async {
        requests.add(request);
        if (request.method == 'DELETE') return http.Response('', 204);
        if (request.url.path.endsWith('/watch-history')) {
          return http.Response('', 204);
        }
        return http.Response(jsonEncode({'id': 'ps_1'}), 201);
      });
    });

    List<http.Request> watchHistory() =>
        requests.where((r) => r.url.path.endsWith('/watch-history')).toList();

    Future<WatchProgressRecorder?> mount(
      WidgetTester tester, {
      EYZFlowSourceType sourceType = const EYZFlowFilm('cat-1'),
      String? drmAuthorization = 'Bearer viewer',
      String? storefrontId = 'sf',
      bool saveWatchProgress = true,
      WatchProgressStore? watchProgressStore,
      PlayerConfigOverride? config,
    }) async {
      await tester.pumpWidget(
        _app(
          EYZFlowPlayer(
            streamId: 'stream-1',
            title: 'Film',
            sourceType: sourceType,
            drmAuthorization: drmAuthorization,
            storefrontId: storefrontId,
            offerId: 'offer-1',
            saveWatchProgress: saveWatchProgress,
            watchProgressStore: watchProgressStore,
            config: config,
            httpClient: client,
            deviceIdStore: MemoryDeviceIdStore('device-1'),
            playerBuilder: (context, target) =>
                const SizedBox(key: Key('player')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('player')), findsOneWidget);
      return tester
          .widget<VideoplayerFeatureView>(find.byType(VideoplayerFeatureView))
          .watchProgressRecorder;
    }

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }

    testWidgets('a film saves to the EYZFlow watch history by default', (
      tester,
    ) async {
      final recorder = await mount(tester);

      expect(recorder?.store, isA<EYZFlowWatchHistoryStore>());
      recorder!.report(
        const Duration(seconds: 42),
        duration: const Duration(minutes: 90),
      );
      await tester.runAsync(recorder.flush);

      final request = watchHistory().single;
      expect(request.method, 'PUT');
      expect(request.url.path, '/v1/content/storefront/sf/watch-history');
      expect(request.headers['Authorization'], 'Bearer viewer');
      expect(jsonDecode(request.body), {
        'catalogue_id': 'cat-1',
        'progress_seconds': 42,
        'completed': false,
        'offer_id': 'offer-1',
      });
      await unmount(tester);
    });

    testWidgets('the config sets when a film counts as watched', (
      tester,
    ) async {
      final recorder = await mount(
        tester,
        config: const PlayerConfigOverride(
          watchProgress: PlayerWatchProgressConfig(completedPercent: 80),
        ),
      );

      expect(recorder!.completedPercent, 80);
      recorder.report(
        const Duration(minutes: 81),
        duration: const Duration(minutes: 100),
      );
      await tester.runAsync(recorder.flush);

      expect(
        jsonDecode(watchHistory().single.body),
        containsPair('completed', true),
      );
      await unmount(tester);
    });

    testWidgets('saveWatchProgress: false saves nothing', (tester) async {
      final own = _Store();
      final recorder = await mount(
        tester,
        saveWatchProgress: false,
        watchProgressStore: own,
      );

      expect(recorder, isNull);
      await unmount(tester);
      expect(watchHistory(), isEmpty);
      expect(own.saves, isEmpty);
    });

    testWidgets("the app's own store replaces the watch history", (
      tester,
    ) async {
      final own = _Store();
      final recorder = await mount(tester, watchProgressStore: own);

      expect(recorder?.store, same(own));
      recorder!.report(const Duration(seconds: 42));
      await tester.runAsync(recorder.flush);

      expect(own.saves, [('cat-1', 42.0, false)]);
      expect(watchHistory(), isEmpty);
      await unmount(tester);
    });

    for (final (name, auth, storefront) in [
      ('no authorization', null, 'sf'),
      ('an empty authorization', '', 'sf'),
      ('no storefront', 'Bearer viewer', null),
    ]) {
      testWidgets('$name never calls the watch history', (tester) async {
        final recorder = await mount(
          tester,
          drmAuthorization: auth,
          storefrontId: storefront,
        );

        expect(recorder, isNull);
        await unmount(tester);
        expect(watchHistory(), isEmpty);
      });
    }

    testWidgets('a trailer saves nothing', (tester) async {
      final recorder = await mount(
        tester,
        sourceType: const EYZFlowTrailer('cat-1'),
      );

      expect(recorder, isNull);
      await unmount(tester);
      expect(watchHistory(), isEmpty);
    });
  });
}

void _episodeTests() {
  group('episodes (EYF-557)', () {
    late List<http.Request> requests;
    late MockClient client;
    late List<EYZFlowSource> mounted;
    late List<EYZFlowEpisodeChange> changes;

    Map<String, Object?> episode(int n, {Object? progress}) => {
      'id': 'cat-$n',
      'title': 'Show - S01E0$n',
      'season_number': 1,
      'episode_number': n,
      'runtime': 28,
      'offers': [
        {
          'id': 'offer-$n',
          'availability': 'available',
          'full_film': {'id': 'stream-$n'},
        },
      ],
      'watch_progress': ?progress,
    };

    setUp(() {
      requests = [];
      mounted = [];
      changes = [];
      client = MockClient((request) async {
        requests.add(request);
        final String path = request.url.path;
        if (request.method == 'DELETE') return http.Response('', 204);
        if (path.endsWith('/watch-history')) return http.Response('', 204);
        if (path.endsWith('/catalogues/cat-1')) {
          return http.Response(
            jsonEncode({
              'content_type': 3,
              'series_context': {
                'series': {'id': 'series-1', 'title': 'Show'},
              },
            }),
            200,
          );
        }
        if (path.endsWith('/catalogues/series-1/hierarchy')) {
          return http.Response(
            jsonEncode({
              'total': 2,
              'items': [
                episode(2, progress: {'progress_seconds': 300}),
                episode(1),
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'id': 'ps_1'}), 201);
      });
    });

    int sessionStarts() => requests
        .where(
          (r) => r.method == 'POST' && r.url.path.contains('playback-session'),
        )
        .length;

    EYZFlowPlayer player({
      String streamId = 'stream-1',
      String catalogueId = 'cat-1',
      String offerId = 'offer-1',
      bool prevent = false,
      void Function(EndScreenSelection)? onSelect,
    }) => EYZFlowPlayer(
      streamId: streamId,
      title: 'Show',
      sourceType: EYZFlowFilm(catalogueId),
      drmAuthorization: 'Bearer viewer',
      storefrontId: 'sf',
      offerId: offerId,
      httpClient: client,
      deviceIdStore: MemoryDeviceIdStore('device-1'),
      endScreen: onSelect == null
          ? null
          : EYZFlowEndScreen(
              items: const [EYZFlowEndScreenItem(streamId: 'f', title: 'F')],
              onSelect: onSelect,
            ),
      onEpisodeChange: (change) {
        changes.add(change);
        if (prevent) change.preventDefault();
      },
      playerBuilder: (context, target) {
        mounted.add(switch (target) {
          VideoplayerSourceTarget(:final source) => source,
          VideoplayerTrailerTarget(:final source) => source,
        });
        return const SizedBox(key: Key('player'));
      },
    );

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump();
      }
    }

    EpisodesScopeData scope(WidgetTester tester) =>
        tester.widget<EpisodesScope>(find.byType(EpisodesScope)).data;

    Future<void> unmount(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }

    testWidgets('finds the series from the film and the storefront', (
      tester,
    ) async {
      await tester.pumpWidget(_app(player()));
      await settle(tester);

      final EpisodesScopeData data = scope(tester);
      expect(data.episodes.map((e) => e.catalogueId), ['cat-1', 'cat-2']);
      expect(data.current?.catalogueId, 'cat-1');
      expect(data.next?.catalogueId, 'cat-2');
      expect(data.seriesTitle, 'Show');
      final detail = requests.firstWhere(
        (r) => r.url.path.endsWith('/catalogues/cat-1'),
      );
      expect(detail.url.path, '/v1/content/storefront/sf/catalogues/cat-1');
      expect(detail.headers['Authorization'], 'Bearer viewer');
      await unmount(tester);
    });

    testWidgets('a picked episode plays in place from the viewer\'s position, '
        'with its own catalogue entry and offer', (tester) async {
      await tester.pumpWidget(_app(player()));
      await settle(tester);
      final EpisodesScopeData data = scope(tester);

      data.onPlay(data.next!, EYZFlowEpisodeSource.panel);
      await settle(tester);

      expect(changes.single.source, EYZFlowEpisodeSource.panel);
      expect(mounted.last.id, 'stream-2');
      expect(mounted.last.sourceType, const EYZFlowFilm('cat-2'));
      expect(mounted.last.progressSeconds, 300);
      expect(mounted.last.title, 'Show · S1 E2');
      final store = tester
          .widget<VideoplayerFeatureView>(find.byType(VideoplayerFeatureView))
          .watchProgressRecorder
          ?.store;
      expect(store, isA<EYZFlowWatchHistoryStore>());
      expect((store! as EYZFlowWatchHistoryStore).offerId, 'offer-2');
      expect(scope(tester).current?.catalogueId, 'cat-2');
      expect(scope(tester).next, isNull);
      await unmount(tester);
    });

    testWidgets('preventDefault leaves the stream to the app', (tester) async {
      await tester.pumpWidget(_app(player(prevent: true)));
      await settle(tester);
      final int starts = sessionStarts();

      scope(tester).playNext();
      await settle(tester);

      expect(changes.single.episode.catalogueId, 'cat-2');
      expect(mounted.map((s) => s.id).toSet(), {'stream-1'});
      expect(sessionStarts(), starts);
      await unmount(tester);
    });

    testWidgets('the app taking up the pick does not start it again', (
      tester,
    ) async {
      await tester.pumpWidget(_app(player()));
      await settle(tester);
      scope(tester).playNext();
      await settle(tester);
      final int starts = sessionStarts();
      expect(starts, 2);
      final int mounts = mounted.length;

      // onEpisodeChange updated the app's route: it now passes episode 2.
      await tester.pumpWidget(
        _app(
          player(
            streamId: 'stream-2',
            catalogueId: 'cat-2',
            offerId: 'offer-2',
          ),
        ),
      );
      await settle(tester);

      expect(sessionStarts(), starts);
      expect(mounted.skip(mounts).every((s) => s.id == 'stream-2'), isTrue);
      expect(scope(tester).current?.catalogueId, 'cat-2');
      await unmount(tester);
    });

    testWidgets('"Up next" is the next episode, heard by onEpisodeChange and '
        'not by the end screen\'s onSelect', (tester) async {
      final selected = <EndScreenSelection>[];
      await tester.pumpWidget(_app(player(onSelect: selected.add)));
      await settle(tester);

      final PlayerOverlayScope overlay = tester.widget<PlayerOverlayScope>(
        find.byType(PlayerOverlayScope),
      );
      final EYZFlowEndScreenItem next = overlay.endScreen!.nextUp!;
      expect(next.streamId, 'stream-2');
      expect(next.badge, 'S1 E2');
      expect(next.title, 'Episode 2');
      expect(overlay.endScreen!.items.single.streamId, 'f');
      expect(overlay.settings.enabled, isTrue);
      // The same end screen across builds while nothing changed.
      await tester.pump();
      expect(
        tester
            .widget<PlayerOverlayScope>(find.byType(PlayerOverlayScope))
            .endScreen,
        same(overlay.endScreen),
      );

      overlay.endScreen!.onSelect!(EndScreenSelection(next, autoplay: true));
      overlay.onPick(next);
      await settle(tester);

      expect(selected, isEmpty);
      expect(changes.single.source, EYZFlowEpisodeSource.upNext);
      expect(mounted.last.id, 'stream-2');
      await unmount(tester);
    });

    testWidgets('showEpisodes: false, and a trailer, find nothing', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          EYZFlowPlayer(
            streamId: 'stream-1',
            title: 'Show',
            sourceType: const EYZFlowTrailer('cat-1'),
            storefrontId: 'sf',
            httpClient: client,
            deviceIdStore: MemoryDeviceIdStore('device-1'),
            playerBuilder: (context, target) => const SizedBox(),
          ),
        ),
      );
      await settle(tester);
      expect(scope(tester).episodes, isEmpty);
      expect(
        requests.where((r) => r.url.path.contains('/catalogues/')),
        isEmpty,
      );
      await unmount(tester);
    });
  });
}

class _Store implements WatchProgressStore {
  final saves = <(String, double, bool)>[];

  @override
  Future<void> save({
    required String catalogueId,
    required double progressSeconds,
    required bool completed,
  }) async => saves.add((catalogueId, progressSeconds, completed));
}
