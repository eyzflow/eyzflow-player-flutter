import 'package:eyzflow_player/eyzflow_player.dart';
import 'package:eyzflow_player/src/recap/recap_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _e1 = '7d28c865-fe2a-4585-bd02-594738042eb8';

EYZFlowRecap _season({bool streams = true}) => resolveRecap(
  parseRecapVtt(
    <String>[
      'WEBVTT',
      '',
      '00:00.000 --> 00:07.000',
      'a.jpg#t=116.3&p=3${streams ? '&s=$_e1' : ''}',
      'One',
      '',
      '00:07.000 --> 00:14.000',
      'b.jpg#t=372.5${streams ? '&s=$_e1' : ''}',
      'Two',
      '',
    ].join('\n'),
  ),
  Uri.parse('https://cdn.test/r/season.vtt'),
);

final class _Moments implements RecapMomentPlayer {
  final List<String> calls = <String>[];

  @override
  Future<void> begin(double viewerPosition) async => calls.add('begin');

  @override
  void show(
    RecapVideoMoment moment, {
    required void Function() onShowing,
    String? stream,
  }) => calls.add('show $stream');

  @override
  void setPaused(bool paused) {}

  @override
  void stop() {}

  @override
  void setSound(bool on) {}

  @override
  Future<void> end({bool restore = true}) async => calls.add('end');
}

final class _Host implements RecapPlaybackHost {
  _Host({this.episodeMoments});

  final _Moments film = _Moments();

  @override
  final RecapMomentPlayer? episodeMoments;

  @override
  double? get position => 3;

  @override
  Future<void> pause() async {}

  @override
  Future<void> play() async {}

  @override
  void recapWillOpen() {}

  @override
  void recapDidClose() {}

  @override
  RecapMomentPlayer? get moments => film;
}

Future<RecapController> _open(_Host host, EYZFlowRecap season) async {
  final RecapController controller = RecapController(host: host)
    ..scope = RecapScopeData(season: season, video: true);
  controller.update(
    position: 3,
    finished: false,
    blocked: false,
    skipShowing: false,
    ads: false,
  );
  await controller.open(RecapKind.season);
  return controller;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('a season recap naming its episodes plays them on the episode player, '
      'not on the film', () async {
    final _Moments episodes = _Moments();
    final _Host host = _Host(episodeMoments: episodes);
    final RecapController controller = await _open(host, _season());

    expect(controller.session?.video, isTrue);
    expect(controller.session?.episodes, isTrue);
    expect(controller.sessionMoments, same(episodes));
    expect(episodes.calls, <String>['begin']);
    expect(host.film.calls, isEmpty);

    await controller.close();
    expect(episodes.calls.last, 'end');
    expect(host.film.calls, isEmpty);
    controller.dispose();
  });

  test('without an episode player (TV, Tizen, iOS) the season recap keeps '
      'its stills', () async {
    final _Host host = _Host();
    final RecapController controller = await _open(host, _season());

    expect(controller.session, isNotNull);
    expect(controller.session?.video, isFalse);
    expect(controller.sessionMoments, isNull);
    expect(host.film.calls, isEmpty);
    controller.dispose();
  });

  test('a season recap without &s= keeps its stills', () async {
    final _Moments episodes = _Moments();
    final RecapController controller = await _open(
      _Host(episodeMoments: episodes),
      _season(streams: false),
    );

    expect(controller.session?.video, isFalse);
    expect(episodes.calls, isEmpty);
    controller.dispose();
  });
}
