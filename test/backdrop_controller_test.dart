import 'dart:convert';

import 'package:eyzflow_player/eyzflow_player.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final class _Video implements EYZFlowBackdropVideo {
  final List<String> calls = <String>[];
  late void Function(EYZFlowBackdropVideoEvent event) emit;

  @override
  Future<void> open(
    Uri url, {
    required bool muted,
    required void Function(EYZFlowBackdropVideoEvent event) onEvent,
    int? startBitrate,
    bool keepStartQuality = false,
  }) async {
    emit = onEvent;
    calls.add('open $url muted=$muted');
    opened = (startBitrate, keepStartQuality);
  }

  (int?, bool)? opened;

  @override
  Future<void> play() async => calls.add('play');

  @override
  Future<void> pause() async => calls.add('pause');

  @override
  Future<void> setMuted(bool muted) async => calls.add('muted=$muted');

  @override
  Future<void> close() async => calls.add('close');

  @override
  Widget build(BuildContext context) => const SizedBox();
}

http.Client _answering(int status, Map<String, Object?> body) => MockClient(
  (http.Request request) async => http.Response(jsonEncode(body), status),
);

void main() {
  late _Video video;
  late List<String?> created;

  setUp(() {
    video = _Video();
    created = <String?>[];
  });

  EYZFlowBackdropController backdrop({
    String? playerKey,
    http.Client? client,
    String os = 'android',
    bool loop = false,
  }) => EYZFlowBackdropController(
    streamId: 'stream-1',
    playerKey: playerKey,
    configId: 'cfg_backdrop',
    appId: 'com.example.app',
    loop: loop,
    httpClient: client,
    debugOperatingSystemOverride: os,
    video: (String? os, bool loop) {
      created.add('$os loop=$loop');
      return video;
    },
  );

  test('hands the starting quality to the video', () async {
    EYZFlowBackdropController make({int? startBitrate, bool keep = false}) =>
        EYZFlowBackdropController.url(
          Uri.parse('https://example.com/loop.m3u8'),
          startBitrate: startBitrate,
          keepStartQuality: keep,
          debugOperatingSystemOverride: 'ios',
          video: (_, _) => video,
        );

    await make().start();
    expect(video.opened, (null, false));
    await make(startBitrate: 20000000, keep: true).start();
    expect(video.opened, (20000000, true));
    // Not a positive number: the player's own start.
    await make(startBitrate: 0).start();
    expect(video.opened, (null, false));
  });

  test('plays the stream muted, then pauses, resumes and unmutes', () async {
    final EYZFlowBackdropController c = backdrop();
    await c.start();
    expect(c.status, EYZFlowBackdropStatus.starting);
    expect(video.calls, <String>[
      'open https://stream.eyzflow.com/stream-1/master.m3u8 muted=true',
    ]);

    video.emit(EYZFlowBackdropVideoEvent.playing);
    expect(c.status, EYZFlowBackdropStatus.playing);
    await c.pause();
    video.emit(EYZFlowBackdropVideoEvent.paused);
    expect(c.status, EYZFlowBackdropStatus.paused);
    await c.play();
    await c.setMuted(false);
    expect(c.muted, isFalse);
    expect(video.calls.skip(1), <String>['pause', 'play', 'muted=false']);

    await c.close();
    expect(video.calls.last, 'close');
    expect(c.video, isNull);
  });

  test('checks the key with the app and config before loading', () async {
    late Map<String, Object?> sent;
    final EYZFlowBackdropController c = backdrop(
      playerKey: 'pk_test',
      client: MockClient((http.Request request) async {
        sent = jsonDecode(request.body) as Map<String, Object?>;
        return http.Response(jsonEncode(<String, Object?>{'token': 't'}), 200);
      }),
    );
    await c.start();
    expect(sent['key'], 'pk_test');
    expect(sent['stream_id'], 'stream-1');
    expect(sent['config_id'], 'cfg_backdrop');
    expect(sent['app'], <String, Object?>{
      'platform': 'android',
      'id': 'com.example.app',
    });
    expect(created, <String?>['android loop=false']);
  });

  test('a refused key fails without opening a player', () async {
    final EYZFlowBackdropController c = backdrop(
      playerKey: 'pk_test',
      client: _answering(403, <String, Object?>{'code': 'APP_NOT_ALLOWED'}),
    );
    await c.start();
    expect(c.status, EYZFlowBackdropStatus.failed);
    expect(created, isEmpty);
  });

  test('a key check that cannot be made plays on', () async {
    final EYZFlowBackdropController c = backdrop(
      playerKey: 'pk_test',
      client: _answering(503, <String, Object?>{}),
    );
    await c.start();
    expect(video.calls.single, startsWith('open '));
  });

  test('closing during the key check opens nothing', () async {
    late EYZFlowBackdropController c;
    c = backdrop(
      playerKey: 'pk_test',
      client: MockClient((http.Request request) async {
        await c.close();
        return http.Response(jsonEncode(<String, Object?>{'token': 't'}), 200);
      }),
    );
    await c.start();
    expect(created, isEmpty);
    expect(c.status, EYZFlowBackdropStatus.idle);
  });

  test('a failed video is released and reported', () async {
    final EYZFlowBackdropController c = backdrop();
    await c.start();
    video.emit(EYZFlowBackdropVideoEvent.failed);
    expect(c.status, EYZFlowBackdropStatus.failed);
    expect(c.video, isNull);
    expect(video.calls.last, 'close');
  });

  test('ends at the end, and passes the loop to the backend', () async {
    final EYZFlowBackdropController c = backdrop(os: 'tizen', loop: true);
    await c.start();
    expect(created, <String?>['tizen loop=true']);
    video.emit(EYZFlowBackdropVideoEvent.ended);
    expect(c.status, EYZFlowBackdropStatus.ended);
  });

  test('fails where there is no player', () async {
    final EYZFlowBackdropController c = EYZFlowBackdropController(
      streamId: 'stream-1',
      debugOperatingSystemOverride: 'windows',
    );
    await c.start();
    expect(c.status, EYZFlowBackdropStatus.failed);
  });

  test('plays a clip by URL without a key check', () async {
    final EYZFlowBackdropController c = EYZFlowBackdropController.url(
      Uri.parse('https://cdn.test/welcome.mp4'),
      loop: true,
      debugOperatingSystemOverride: 'android',
      video: (String? os, bool loop) {
        created.add('$os loop=$loop');
        return video;
      },
    );
    await c.start();
    expect(created, <String?>['android loop=true']);
    expect(video.calls, <String>[
      'open https://cdn.test/welcome.mp4 muted=true',
    ]);
  });
}
