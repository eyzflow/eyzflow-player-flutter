import 'dart:io';

import 'package:eyzflow_player/eyzflow_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final String vtt = File(
    'test/fixtures/recap/r1/recap.de.1.vtt',
  ).readAsStringSync();
  var calls = 0;
  final MockClient client = MockClient((http.Request request) async {
    calls++;
    return http.Response(
      vtt,
      200,
      headers: const <String, String>{
        'content-type': 'text/vtt; charset=utf-8',
      },
    );
  });
  final Uri url = Uri.parse('https://cdn.test/r/recap.de.vtt');

  setUp(() => calls = 0);

  test('fetches nothing under 5 minutes or for a finished film', () async {
    expect(
      await findEYZFlowRecapOffer(
        streamId: 's',
        position: 200,
        recapUrl: url,
        client: client,
      ),
      isNull,
    );
    expect(
      await findEYZFlowRecapOffer(
        streamId: 's',
        position: 600,
        completed: true,
        recapUrl: url,
        client: client,
      ),
      isNull,
    );
    expect(calls, 0);
  });

  test(
    'offers the recap from 5 minutes in, prominently after 3 days',
    () async {
      final RecapOfferBeforePlay? offer = await findEYZFlowRecapOffer(
        streamId: 's',
        position: 600,
        lastWatchedAt: DateTime.now().subtract(const Duration(days: 4)),
        recapUrl: url,
        client: client,
      );
      expect(offer?.prominent, isTrue);
      expect(offer?.slides, 4);
      expect(offer?.language, 'de');
      final RecapOfferBeforePlay? recent = await findEYZFlowRecapOffer(
        streamId: 's',
        position: 600,
        lastWatchedAt: DateTime.now(),
        recapUrl: url,
        client: client,
      );
      expect(recent?.prominent, isFalse);
    },
  );
}
