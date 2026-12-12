import 'package:eyzflow_player/src/native/native_video_player.dart';
import 'package:eyzflow_player/src/native/src/services/hls_start_variant.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The controller only keeps the view's context, for its own fullscreen.
class _ViewContext extends Fake implements BuildContext {}

/// The playlist loads every item at `startBitrate` (EYF-1003).
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const plugin = MethodChannel('eyzflow_player_native');
  const instance = MethodChannel('eyzflow_player_native_controller_42');
  final calls = <MethodCall>[];
  late NativeVideoPlayerController controller;

  const items = <NativeVideoPlayerPlaylistItem>[
    NativeVideoPlayerPlaylistItem(url: 'https://cdn.example/a/master.m3u8'),
    NativeVideoPlayerPlaylistItem(
      url: 'https://cdn.example/b/master.m3u8',
      startBitrate: 3000000,
    ),
  ];

  List<Map<Object?, Object?>> loads() => <Map<Object?, Object?>>[
    for (final MethodCall c in calls)
      if (c.method == 'load') c.arguments as Map<Object?, Object?>,
  ];

  Future<void> setUpFor(TargetPlatform platform) async {
    debugDefaultTargetPlatformOverride = platform;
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
    controller = NativeVideoPlayerController(id: 42);
    // It loads only once a native view is attached.
    await controller.onPlatformViewCreated(1, _ViewContext());
    calls.clear();
  }

  tearDown(() async {
    await controller.dispose();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(plugin, null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(instance, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('Android: each item loads at the playlist value, or its own', () async {
    await setUpFor(TargetPlatform.android);
    final playlist = NativeVideoPlayerPlaylist(
      controller,
      items: items,
      startBitrate: 20000000,
    );
    await playlist.start();
    await playlist.next();
    playlist.dispose();

    expect(loads().map((a) => a['startBitrate']), <Object?>[20000000, 3000000]);
    expect(loads().map((a) => a['startPlaylist']), <Object?>[null, null]);
  });

  test('without startBitrate, items load as before', () async {
    await setUpFor(TargetPlatform.android);
    final playlist = NativeVideoPlayerPlaylist(
      controller,
      items: const [
        NativeVideoPlayerPlaylistItem(url: 'https://cdn.example/a.m3u8'),
      ],
    );
    await playlist.start();
    playlist.dispose();

    expect(loads().single.containsKey('startBitrate'), isFalse);
  });

  test('iOS: each item starts from its reordered master playlist', () async {
    await setUpFor(TargetPlatform.iOS);
    final asked = <String>[];
    final playlist = NativeVideoPlayerPlaylist(
      controller,
      items: items,
      startBitrate: 20000000,
      loadStartVariant: (master, bitrate) async {
        asked.add('$master@$bitrate');
        return master.path.startsWith('/a')
            ? const HlsStartVariant(bandwidth: 8000000, playlist: '#EXTM3U a')
            : null;
      },
    );
    await playlist.start();
    await playlist.next();
    playlist.dispose();

    expect(asked, <String>[
      'https://cdn.example/a/master.m3u8@20000000',
      'https://cdn.example/b/master.m3u8@3000000',
    ]);
    // a: reordered; b: its master could not be loaded, so iOS keeps its start.
    expect(loads()[0]['startBitrate'], 20000000);
    expect(loads()[0]['startPlaylist'], '#EXTM3U a');
    expect(loads()[1].containsKey('startBitrate'), isFalse);
  });
}
