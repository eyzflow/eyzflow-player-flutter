import 'package:eyzflow_player/src/native/native_video_player.dart';
import 'package:eyzflow_player/src/native/src/services/hls_start_variant.dart';
import 'package:eyzflow_player/src/player/recap_episode_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The controller only keeps the view's context, for its own fullscreen.
class _ViewContext extends Fake implements BuildContext {}

/// The recap's episode moments start at the film's `startBitrate` (EYF-1003).
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const plugin = MethodChannel('eyzflow_player_native');
  const instance = MethodChannel('eyzflow_player_native_controller_7');
  const view = MethodChannel('eyzflow_player_native_1');
  final calls = <MethodCall>[];
  late NativeVideoPlayerController controller;

  setUp(() {
    calls.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(plugin, (
      call,
    ) async {
      calls.add(call);
      if (call.method == 'getPlaybackIntentRevision') return 7;
      if (call.method == 'getPictureInPictureStatus') return false;
      return null;
    });
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      instance,
      (call) async => null,
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      view,
      (call) async => null,
    );
  });

  tearDown(() async {
    await controller.dispose();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(plugin, null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(instance, null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(view, null);
    debugDefaultTargetPlatformOverride = null;
  });

  /// Opens the recap and shows one moment of `ep1`; the episode's load.
  Future<Map<Object?, Object?>> loadFor(
    TargetPlatform platform, {
    int? startBitrate,
    List<String>? asked,
  }) async {
    debugDefaultTargetPlatformOverride = platform;
    final player = RecapEpisodePlayer(
      drmConfigFor: (_) => null,
      newId: () => 7,
      startBitrate: () => startBitrate,
      create: (id) {
        controller = NativeVideoPlayerController(id: id);
        return controller;
      },
      loadStartVariant: (master, bitrate) async {
        asked?.add('$master@$bitrate');
        return const HlsStartVariant(bandwidth: 2800000, playlist: '#EXTM3U');
      },
    );
    await beginWithView(player);
    player.show((from: 12, until: 18), stream: 'ep1', onShowing: () {});
    for (var i = 0; i < 100 && !calls.any((c) => c.method == 'load'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    player.stop();
    return calls.firstWhere((c) => c.method == 'load').arguments
        as Map<Object?, Object?>;
  }

  test('Android: the moment loads at startBitrate', () async {
    final load = await loadFor(TargetPlatform.android, startBitrate: 20000000);
    expect(load['startBitrate'], 20000000);
    expect(load['startPlaylist'], isNull);
  });

  test('iOS: the moment starts from its reordered playlist', () async {
    final asked = <String>[];
    final load = await loadFor(
      TargetPlatform.iOS,
      startBitrate: 20000000,
      asked: asked,
    );
    expect(asked, <String>[
      'https://stream.eyzflow.com/ep1/master.m3u8@20000000',
    ]);
    expect(load['startBitrate'], 20000000);
    expect(load['startPlaylist'], '#EXTM3U');
  });

  test('without startBitrate, the moment loads as before', () async {
    final asked = <String>[];
    final load = await loadFor(TargetPlatform.iOS, asked: asked);
    expect(asked, isEmpty);
    expect(load.containsKey('startBitrate'), isFalse);
  });
}

/// Begins the recap and attaches the episode player's view, as the host
/// does once it mounts.
Future<void> beginWithView(RecapEpisodePlayer player) async {
  await player.begin(0);
  await player.controller!.onPlatformViewCreated(1, _ViewContext());
  await Future<void>.delayed(const Duration(milliseconds: 20));
  // The native player reports it is ready.
  await TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        'eyzflow_player_native_1',
        const StandardMethodCodec().encodeSuccessEnvelope(<String, Object>{
          'event': 'isInitialized',
        }),
        (_) {},
      );
  await Future<void>.delayed(Duration.zero);
}
