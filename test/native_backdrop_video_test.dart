import 'dart:async';

import 'package:eyzflow_player/src/backdrop/native_backdrop_video.dart';
import 'package:eyzflow_player/src/native/src/services/hls_start_variant.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final Uri _master = Uri.parse('https://stream.eyzflow.com/s1/master.m3u8');

/// The native plugin's channels, answering like a player whose load returns
/// at once.
final class _Plugin {
  _Plugin(this.tester) {
    messenger.setMockMethodCallHandler(
      const MethodChannel('eyzflow_player_native'),
      (MethodCall call) async {
        calls.add(call);
        if (call.method == 'setupControllerEventChannel') {
          final Object? id = (call.arguments as Map)['controllerId'];
          final channel = MethodChannel('eyzflow_player_native_controller_$id');
          channels.add(channel);
          messenger.setMockMethodCallHandler(channel, (_) async => null);
        }
        if (call.method.startsWith('getAvailable')) return <Object>[];
        if (call.method.startsWith('is') ||
            call.method == 'getPictureInPictureStatus') {
          return false;
        }
        return null;
      },
    );
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      MethodCall call,
    ) async {
      if (call.method == 'resize') {
        final args = call.arguments as Map;
        return {'width': args['width'], 'height': args['height']};
      }
      if (call.method == 'create') {
        final args = call.arguments as Map;
        viewId = args['id'] as int;
        final channel = MethodChannel('eyzflow_player_native_$viewId');
        channels.add(channel);
        messenger.setMockMethodCallHandler(channel, (_) async => null);
        return 1;
      }
      return null;
    });
  }

  final WidgetTester tester;
  final calls = <MethodCall>[];
  final channels = <MethodChannel>[];
  int viewId = 0;

  TestDefaultBinaryMessenger get messenger =>
      tester.binding.defaultBinaryMessenger;

  List<Map<Object?, Object?>> get loads => [
    for (final MethodCall call in calls)
      if (call.method == 'load') call.arguments as Map<Object?, Object?>,
  ];

  List<String> get methods => [for (final c in calls) c.method];

  Future<void> viewEvent(
    String name, [
    Map<String, Object> data = const {},
  ]) async {
    await messenger.handlePlatformMessage(
      'eyzflow_player_native_$viewId',
      const StandardMethodCodec().encodeSuccessEnvelope({
        'event': name,
        ...data,
      }),
      (_) {},
    );
    await tester.pump();
  }

  /// Mounts [video]'s picture and opens [_master] on it.
  Future<void> open(
    NativeBackdropVideo video, {
    int? startBitrate,
    bool keepStartQuality = false,
  }) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Builder(builder: video.build),
      ),
    );
    await tester.pump();
    unawaited(
      video.open(
        _master,
        muted: true,
        onEvent: (_) {},
        startBitrate: startBitrate,
        keepStartQuality: keepStartQuality,
      ),
    );
    await tester.pump(const Duration(milliseconds: 30));
    await viewEvent('isInitialized');
  }

  Future<void> close(NativeBackdropVideo video) async {
    // Not awaited: the controller's dispose waits on the test clock.
    unawaited(video.close());
    await tester.pumpWidget(const SizedBox());
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    messenger.setMockMethodCallHandler(
      const MethodChannel('eyzflow_player_native'),
      null,
    );
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    for (final MethodChannel channel in channels) {
      messenger.setMockMethodCallHandler(channel, null);
    }
  }
}

void main() {
  late List<(Uri, int, double?)> variantLoads;

  NativeBackdropVideo backdrop(TargetPlatform platform) {
    variantLoads = [];
    return NativeBackdropVideo(
      loop: false,
      platform: platform,
      loadStartVariant: (Uri master, int bitrate, double? floor) async {
        variantLoads.add((master, bitrate, floor));
        return const HlsStartVariant(bandwidth: 6000000, playlist: '#EXTM3U');
      },
    );
  }

  testWidgets('Android starts at the bitrate, with no playlist of its own', (
    tester,
  ) async {
    final plugin = _Plugin(tester);
    final NativeBackdropVideo video = backdrop(TargetPlatform.android);
    await plugin.open(video, startBitrate: 20000000);
    expect(variantLoads, isEmpty);
    expect(plugin.loads.single['startBitrate'], 20000000);
    expect(plugin.loads.single['startPlaylist'], isNull);
    await plugin.close(video);
  });

  testWidgets('iOS starts on the reordered playlist', (tester) async {
    final plugin = _Plugin(tester);
    final NativeBackdropVideo video = backdrop(TargetPlatform.iOS);
    await plugin.open(video, startBitrate: 20000000);
    expect(variantLoads.single, (_master, 20000000, null));
    expect(plugin.loads.single['startPlaylist'], '#EXTM3U');
    expect(plugin.loads.single['startBitrate'], 20000000);
    await plugin.close(video);
  });

  testWidgets('without a bitrate the player keeps its own start', (
    tester,
  ) async {
    final plugin = _Plugin(tester);
    final NativeBackdropVideo video = backdrop(TargetPlatform.iOS);
    await plugin.open(video);
    expect(variantLoads, isEmpty);
    expect(plugin.loads.single.containsKey('startBitrate'), isFalse);
    expect(plugin.loads.single.containsKey('startPlaylist'), isFalse);
    await plugin.close(video);
  });

  group('keepStartQuality on iOS', () {
    testWidgets('asks for the floored playlist; 3 s still plays on from the '
        'full one', (tester) async {
      final plugin = _Plugin(tester);
      final NativeBackdropVideo video = backdrop(TargetPlatform.iOS);
      await plugin.open(video, startBitrate: 20000000, keepStartQuality: true);
      expect(variantLoads.single.$3, startQualityFloor);
      await plugin.viewEvent('buffering');
      await tester.pump(const Duration(seconds: 2));
      expect(plugin.loads, hasLength(1));
      await tester.pump(const Duration(seconds: 2));
      expect(plugin.loads, hasLength(2));
      final Map<Object?, Object?> full = plugin.loads.last;
      expect(full['url'], _master.toString());
      expect(full.containsKey('startPlaylist'), isFalse);
      expect(
        plugin.methods.lastIndexOf('play'),
        greaterThan(plugin.methods.lastIndexOf('load')),
      );
      // Only once.
      await tester.pump(const Duration(seconds: 5));
      expect(plugin.loads, hasLength(2));
      await plugin.close(video);
    });

    testWidgets('a paused backdrop is not standing still', (tester) async {
      final plugin = _Plugin(tester);
      final NativeBackdropVideo video = backdrop(TargetPlatform.iOS);
      await plugin.open(video, startBitrate: 20000000, keepStartQuality: true);
      await plugin.viewEvent('buffering');
      await video.pause();
      await tester.pump(const Duration(seconds: 5));
      expect(plugin.loads, hasLength(1));
      await plugin.close(video);
    });

    testWidgets('moving keeps the floored playlist', (tester) async {
      final plugin = _Plugin(tester);
      final NativeBackdropVideo video = backdrop(TargetPlatform.iOS);
      await plugin.open(video, startBitrate: 20000000, keepStartQuality: true);
      await plugin.viewEvent('play');
      for (var second = 1; second <= 5; second++) {
        await tester.pump(const Duration(seconds: 1));
        await plugin.viewEvent('timeUpdate', {
          'position': second * 1000,
          'duration': 60000,
        });
      }
      expect(plugin.loads, hasLength(1));
      await plugin.viewEvent('pause');
      await plugin.close(video);
    });
  });
}
