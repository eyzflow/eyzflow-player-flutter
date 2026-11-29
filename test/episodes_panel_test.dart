import 'package:eyzflow_player/eyzflow_player.dart';
import 'package:eyzflow_player/src/episodes/episodes_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

EYZFlowEpisode ep(int season, int episode, {String title = ''}) =>
    EYZFlowEpisode(
      catalogueId: 'c-$season-$episode',
      streamId: 's-$season-$episode',
      season: season,
      episode: episode,
      title: title,
      duration: const Duration(minutes: 28),
    );

void main() {
  final List<EYZFlowEpisode> episodes = <EYZFlowEpisode>[
    ep(1, 1),
    ep(1, 2),
    ep(1, 3, title: 'The Ball'),
    ep(2, 1),
  ];

  Future<({List<EYZFlowEpisode> picked, List<String> closed})> pump(
    WidgetTester tester, {
    bool remote = true,
  }) async {
    final List<EYZFlowEpisode> picked = <EYZFlowEpisode>[];
    final List<String> closed = <String>[];
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EpisodesPanel(
            episodes: episodes,
            current: episodes[1],
            seriesTitle: 'Ballroom',
            language: 'en',
            remote: remote,
            onSelect: picked.add,
            onClose: () => closed.add('close'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (picked: picked, closed: closed);
  }

  testWidgets('shows the current season, the episode playing marked', (
    WidgetTester tester,
  ) async {
    await pump(tester);
    expect(find.text('Ballroom'), findsOneWidget);
    expect(find.text('Season 1'), findsOneWidget);
    expect(find.text('Season 2'), findsOneWidget);
    expect(find.text('S1 E2'), findsOneWidget);
    expect(find.text('Now playing'), findsOneWidget);
    expect(find.text('The Ball'), findsOneWidget);
    expect(find.text('Episode 1'), findsOneWidget);
    expect(find.text('28 min'), findsNWidgets(3));
    expect(find.text('S2 E1'), findsNothing);
  });

  testWidgets('the remote starts on the episode playing; Down and OK play the '
      'next', (WidgetTester tester) async {
    final r = await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(r.picked.map((e) => e.catalogueId), <String>['c-1-3']);
  });

  testWidgets('OK on the episode playing only closes the panel', (
    WidgetTester tester,
  ) async {
    final r = await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(r.picked, isEmpty);
    expect(r.closed, <String>['close']);
  });

  testWidgets('Up from the first episode reaches the season tabs, Right '
      'switches season', (WidgetTester tester) async {
    final r = await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp); // E1
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp); // Season 1 tab
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight); // Season 2
    await tester.pumpAndSettle();
    expect(find.text('S2 E1'), findsOneWidget);
    expect(find.text('S1 E1'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(r.picked.map((e) => e.catalogueId), <String>['c-2-1']);
  });

  testWidgets('Back and Esc close it', (WidgetTester tester) async {
    final r = await pump(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(r.closed, <String>['close']);
  });

  testWidgets('a tap plays an episode; a tap beside the panel closes it', (
    WidgetTester tester,
  ) async {
    final r = await pump(tester, remote: false);
    await tester.tap(find.text('S1 E1'));
    await tester.pump();
    expect(r.picked.map((e) => e.catalogueId), <String>['c-1-1']);
    await tester.tapAt(const Offset(20, 540));
    await tester.pump();
    expect(r.closed, <String>['close']);
  });
}
