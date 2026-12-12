import 'dart:convert';

import 'package:eyzflow_player/eyzflow_player.dart';
import 'package:eyzflow_player/src/native/src/services/hls_start_variant.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final Uri _master = Uri.parse('https://stream.eyzflow.com/abc/master.m3u8');

/// Lowest first, as EYZFlow's packager writes it; the same fixture as the
/// iOS player's tests.
const String _playlist = '''#EXTM3U
#EXT-X-INDEPENDENT-SEGMENTS
#EXT-X-MEDIA:TYPE=AUDIO,URI="audio/de/index.m3u8",GROUP-ID="audio",LANGUAGE="de",NAME="Français",DEFAULT=YES,AUTOSELECT=YES,CHANNELS="2"
#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES,URI="skd://key-id",KEYFORMAT="com.apple.streamingkeydelivery"

#EXT-X-STREAM-INF:BANDWIDTH=900000,AVERAGE-BANDWIDTH=25000000,CODECS="avc1.64001e,mp4a.40.2",RESOLUTION=640x360,AUDIO="audio"
video/360p/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2800000,AVERAGE-BANDWIDTH=2000000,CODECS="avc1.64001f,mp4a.40.2",RESOLUTION=1280x720,AUDIO="audio"
video/720p/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=6000000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1920x1080,AUDIO="audio"
video/1080p/index.m3u8

#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=200000,URI="video/360p/iframe.m3u8"
''';

List<String> _variantUris(String playlist) {
  final List<String> lines = playlist.split('\n');
  return [
    for (var i = 0; i < lines.length - 1; i++)
      if (lines[i].startsWith('#EXT-X-STREAM-INF:')) lines[i + 1],
  ];
}

void main() {
  group('hlsStartVariant', () {
    test('a high startBitrate starts on the top quality, moved first', () {
      final HlsStartVariant start = hlsStartVariant(
        _playlist,
        url: _master,
        startBitrate: 20000000,
      )!;
      expect(start.bandwidth, 6000000);
      expect(_variantUris(start.playlist!), [
        'https://stream.eyzflow.com/abc/video/1080p/index.m3u8',
        'https://stream.eyzflow.com/abc/video/360p/index.m3u8',
        'https://stream.eyzflow.com/abc/video/720p/index.m3u8',
      ]);
      expect(
        start.playlist,
        contains(
          'RESOLUTION=1920x1080,AUDIO="audio"\nhttps://stream.eyzflow.com/abc/video/1080p/index.m3u8',
        ),
      );
      expect(
        start.playlist,
        startsWith('#EXTM3U\n#EXT-X-INDEPENDENT-SEGMENTS\n'),
      );
    });

    test(
      'the highest quality at or below; AVERAGE-BANDWIDTH is not BANDWIDTH',
      () {
        int? at(int bitrate) => hlsStartVariant(
          _playlist,
          url: _master,
          startBitrate: bitrate,
        )?.bandwidth;
        expect(at(3000000), 2800000);
        expect(at(2800000), 2800000);
        expect(at(6000000), 6000000);
      },
    );

    test(
      'below every quality: the lowest, already first, so the playlist stays',
      () {
        final HlsStartVariant start = hlsStartVariant(
          _playlist,
          url: _master,
          startBitrate: 100000,
        )!;
        expect(start.bandwidth, 900000);
        expect(start.playlist, isNull);
      },
    );

    test('every URI becomes absolute, keys stay as they are', () {
      final String playlist = hlsStartVariant(
        _playlist,
        url: _master,
        startBitrate: 20000000,
      )!.playlist!;
      expect(
        playlist,
        contains('URI="https://stream.eyzflow.com/abc/audio/de/index.m3u8"'),
      );
      expect(
        playlist,
        contains('URI="https://stream.eyzflow.com/abc/video/360p/iframe.m3u8"'),
      );
      expect(playlist, contains('URI="skd://key-id"'));
      expect(playlist, isNot(contains('\nvideo/')));
    });

    test('Windows line endings and absolute URIs', () {
      const String crlf =
          '#EXTM3U\r\n#EXT-X-STREAM-INF:BANDWIDTH=1000\r\nhttps://cdn.example/low.m3u8\r\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=5000\r\nhttps://cdn.example/high.m3u8\r\n';
      final String playlist = hlsStartVariant(
        crlf,
        url: _master,
        startBitrate: 9000,
      )!.playlist!;
      expect(_variantUris(playlist), [
        'https://cdn.example/high.m3u8',
        'https://cdn.example/low.m3u8',
      ]);
    });

    test('no variants: nothing to do', () {
      expect(
        hlsStartVariant(
          '#EXTM3U\n#EXTINF:6,\nseg1.m4s\n',
          url: _master,
          startBitrate: 1,
        ),
        isNull,
      );
      expect(hlsStartVariant('', url: _master, startBitrate: 1), isNull);
    });
  });

  test('validStartBitrate: positive and finite, rounded', () {
    expect(validStartBitrate(20000000), 20000000);
    expect(validStartBitrate(2500000.6), 2500001);
    expect(validStartBitrate(null), isNull);
    expect(validStartBitrate(0), isNull);
    expect(validStartBitrate(-5), isNull);
    expect(validStartBitrate(double.nan), isNull);
    expect(validStartBitrate(double.infinity), isNull);
  });

  test(
    'loadHlsStartVariant: UTF-8 playlist; a failed load starts as AVPlayer would',
    () async {
      final client = MockClient((request) async {
        if (request.url == _master) {
          return http.Response.bytes(utf8.encode(_playlist), 200);
        }
        return http.Response('', 404);
      });
      final HlsStartVariant? start = await loadHlsStartVariant(
        _master,
        startBitrate: 20000000,
        client: client,
      );
      expect(start?.bandwidth, 6000000);
      expect(start?.playlist, contains('NAME="Français"'));
      expect(
        await loadHlsStartVariant(
          Uri.parse('https://stream.eyzflow.com/nope/master.m3u8'),
          startBitrate: 20000000,
          client: client,
        ),
        isNull,
      );
      final offline = MockClient(
        (_) async => throw http.ClientException('offline'),
      );
      expect(
        await loadHlsStartVariant(
          _master,
          startBitrate: 20000000,
          client: offline,
        ),
        isNull,
      );
    },
  );

  group('startBitrate in the config', () {
    test('read from the remote config, invalid values ignored', () {
      expect(PlayerConfig.defaults.startBitrate, isNull);
      expect(
        PlayerConfig.fromJson({'startBitrate': 20000000}).startBitrate,
        20000000,
      );
      expect(
        PlayerConfig.fromJson({'startBitrate': 2500000.4}).startBitrate,
        2500000,
      );
      expect(PlayerConfig.fromJson({'startBitrate': 0}).startBitrate, isNull);
      expect(
        PlayerConfig.fromJson({'startBitrate': 'fast'}).startBitrate,
        isNull,
      );
    });

    test('written back to JSON, and the inline config wins', () {
      final PlayerConfig remote = PlayerConfig.fromJson({
        'startBitrate': 8000000,
      });
      expect(remote.toJson()['startBitrate'], 8000000);
      expect(
        PlayerConfig.defaults.toJson().containsKey('startBitrate'),
        isFalse,
      );
      expect(
        mergePlayerConfig(
          remote,
          const PlayerConfigOverride(startBitrate: 20000000),
        ).startBitrate,
        20000000,
      );
      expect(
        mergePlayerConfig(remote, const PlayerConfigOverride()).startBitrate,
        8000000,
      );
    });

    test('reaches the player options and survives their copies', () {
      final PlayerOptions options = PlayerOptions.fromConfig(
        PlayerConfig.fromJson({'startBitrate': 8000000}),
      );
      expect(options.startBitrate, 8000000);
      expect(options.withPreferredLanguages(audio: 'de').startBitrate, 8000000);
      expect(options.withAds(null).startBitrate, 8000000);
      expect(options.withAdCountdown(false, 5).startBitrate, 8000000);
      expect(options.withStartBitrate(20000000).startBitrate, 20000000);
      expect(options.withStartBitrate(20000000), isNot(options));
    });
  });

  group('keepStartQuality in the config', () {
    test('read from the remote config; off when missing or not true', () {
      expect(PlayerConfig.defaults.keepStartQuality, isFalse);
      expect(
        PlayerConfig.fromJson({'keepStartQuality': true}).keepStartQuality,
        isTrue,
      );
      expect(
        PlayerConfig.fromJson({'keepStartQuality': 'yes'}).keepStartQuality,
        isFalse,
      );
      expect(
        PlayerConfig.defaults.toJson().containsKey('keepStartQuality'),
        isFalse,
      );
      expect(
        PlayerConfig.fromJson({
          'keepStartQuality': true,
        }).toJson()['keepStartQuality'],
        isTrue,
      );
    });

    test('the inline config wins, either way', () {
      final PlayerConfig remote = PlayerConfig.fromJson({
        'keepStartQuality': true,
      });
      expect(
        mergePlayerConfig(
          remote,
          const PlayerConfigOverride(),
        ).keepStartQuality,
        isTrue,
      );
      expect(
        mergePlayerConfig(
          remote,
          const PlayerConfigOverride(keepStartQuality: false),
        ).keepStartQuality,
        isFalse,
      );
    });

    test('reaches the player options; the app value wins, null keeps it', () {
      final PlayerOptions options = PlayerOptions.fromConfig(
        PlayerConfig.fromJson({
          'startBitrate': 8000000,
          'keepStartQuality': true,
        }),
      );
      expect(options.keepStartQuality, isTrue);
      expect(options.withAds(null).keepStartQuality, isTrue);
      expect(options.withStartBitrate(20000000).keepStartQuality, isTrue);
      expect(
        options
            .withStartBitrate(20000000, keepStartQuality: false)
            .keepStartQuality,
        isFalse,
      );
    });
  });

  group('imaAdBitrateKbps', () {
    test('turns startBitrate into kbit/s for IMA', () {
      expect(imaAdBitrateKbps(20000000), 20000);
      expect(imaAdBitrateKbps(2500400), 2500);
      expect(imaAdBitrateKbps(400), 1);
    });

    test('leaves the choice to IMA without a valid value', () {
      for (final num? value in <num?>[null, 0, -1, double.nan]) {
        expect(imaAdBitrateKbps(value), isNull);
      }
    });
  });

  group('hlsStartVariant maxHeight (recap, 720p)', () {
    test('a high startBitrate starts on the tallest variant within it', () {
      final HlsStartVariant start = hlsStartVariant(
        _playlist,
        url: _master,
        startBitrate: 20000000,
        maxHeight: 720,
      )!;
      expect(start.bandwidth, 2800000);
      expect(
        _variantUris(start.playlist!).first,
        'https://stream.eyzflow.com/abc/video/720p/index.m3u8',
      );
    });

    test('below the limit, startBitrate still decides', () {
      expect(
        hlsStartVariant(
          _playlist,
          url: _master,
          startBitrate: 1000000,
          maxHeight: 720,
        )!.bandwidth,
        900000,
      );
    });

    test('when every variant is taller, the limit is ignored', () {
      expect(
        hlsStartVariant(
          _playlist,
          url: _master,
          startBitrate: 20000000,
          maxHeight: 240,
        )!.bandwidth,
        6000000,
      );
    });
  });

  group('hlsStartVariant floor (keepStartQuality)', () {
    test('variants below that share of the start one are left out', () {
      final HlsStartVariant start = hlsStartVariant(
        _playlist,
        url: _master,
        startBitrate: 20000000,
        floor: startQualityFloor,
      )!;
      expect(start.bandwidth, 6000000);
      final String playlist = start.playlist!;
      expect(_variantUris(playlist), [
        'https://stream.eyzflow.com/abc/video/1080p/index.m3u8',
      ]);
      // Audio and I-frame playlists stay.
      expect(playlist, contains('#EXT-X-MEDIA:TYPE=AUDIO'));
      expect(playlist, contains('#EXT-X-I-FRAME-STREAM-INF'));
    });

    test('variants at or above the floor stay, the start one first', () {
      final HlsStartVariant start = hlsStartVariant(
        _playlist,
        url: _master,
        startBitrate: 3000000,
        floor: 0.3,
      )!;
      expect(start.bandwidth, 2800000);
      expect(_variantUris(start.playlist!), [
        'https://stream.eyzflow.com/abc/video/720p/index.m3u8',
        'https://stream.eyzflow.com/abc/video/360p/index.m3u8',
        'https://stream.eyzflow.com/abc/video/1080p/index.m3u8',
      ]);
    });

    test('nothing below the start variant: the original plays', () {
      expect(
        hlsStartVariant(
          _playlist,
          url: _master,
          startBitrate: 100000,
          floor: startQualityFloor,
        )!.playlist,
        isNull,
      );
    });
  });
}
