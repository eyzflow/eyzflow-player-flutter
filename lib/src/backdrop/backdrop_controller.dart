import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import '../core/api.dart';
import '../core/player_license.dart';
import '../core/source.dart';
import '../flutter/device_context.dart';
import '../flutter/platform_os.dart';
import '../native/src/services/hls_start_variant.dart' show validStartBitrate;
import '../player/player_log.dart';
import 'avplay_backdrop_video.dart';
import 'native_backdrop_video.dart';

/// Where an [EYZFlowBackdropController] is.
enum EYZFlowBackdropStatus {
  /// Not started yet, or closed.
  idle,

  /// Checking the key and loading; no picture yet.
  starting,
  playing,
  paused,

  /// Played to the end without [EYZFlowBackdropController.loop], or on
  /// Tizen, which cannot loop.
  ended,

  /// The key was refused, the stream failed, or there is no player here.
  /// The host keeps its artwork.
  failed,
}

/// What a backdrop's video reports.
enum EYZFlowBackdropVideoEvent { playing, paused, ended, failed }

/// The video under a backdrop: one per player backend (Media3 or
/// AVPlayer through the native plugin, AVPlay on Tizen).
abstract class EYZFlowBackdropVideo {
  /// Loads [url] and plays it from the start at [muted]'s volume, reporting
  /// through [onEvent]. The surface from [build] is mounted before this is
  /// called. [startBitrate] and [keepStartQuality] are the controller's.
  Future<void> open(
    Uri url, {
    required bool muted,
    required void Function(EYZFlowBackdropVideoEvent event) onEvent,
    int? startBitrate,
    bool keepStartQuality = false,
  });

  Future<void> play();
  Future<void> pause();
  Future<void> setMuted(bool muted);

  /// Releases the player and everything it loaded.
  Future<void> close();

  /// The picture, filling the space the host gives it as far as the
  /// backend can.
  Widget build(BuildContext context);
}

/// A passive, inline player for a page's backdrop: a trailer behind a title
/// page or a looping clip behind a welcome screen.
///
/// No controls, no remote or touch handling, no picture-in-picture, no
/// media session, no playback session, analytics, watch progress or
/// royalties. The player key is still checked when [playerKey] is set: a
/// refusal ends in [EYZFlowBackdropStatus.failed]; a check that could not
/// be made plays on, as the full player does.
///
/// On Android a muted backdrop takes no audio focus, so it never pauses
/// another app's audio; unmuting asks for it.
///
/// Show the picture with `EYZFlowBackdropView`. The host decides when the
/// backdrop plays: [start] once, then [pause], [play] and [setMuted]; then
/// [dispose]. On Tizen only one AVPlay player runs at a time, so dispose the
/// backdrop (and wait for it) before opening the full player.
final class EYZFlowBackdropController extends ChangeNotifier {
  EYZFlowBackdropController({
    required this.streamId,
    this.playerKey,
    this.configId,
    this.appId,
    this.isTv = false,
    this._muted = true,
    this.loop = false,
    this.startBitrate,
    this.keepStartQuality = false,
    this.endpoints = const EYZFlowEndpoints(),
    this._httpClient,
    @visibleForTesting String? debugOperatingSystemOverride,
    @visibleForTesting
    EYZFlowBackdropVideo? Function(String? os, bool loop)? video,
  }) : url = null,
       _os = debugOperatingSystemOverride,
       _videoFor = video ?? _defaultVideo;

  /// Any clip by its URL (HLS or MP4) rather than an EYZFlow stream, such as
  /// a welcome screen's loop. No player key is checked.
  EYZFlowBackdropController.url(
    Uri this.url, {
    this.isTv = false,
    this._muted = true,
    this.loop = false,
    this.startBitrate,
    this.keepStartQuality = false,
    @visibleForTesting String? debugOperatingSystemOverride,
    @visibleForTesting
    EYZFlowBackdropVideo? Function(String? os, bool loop)? video,
  }) : streamId = null,
       playerKey = null,
       configId = null,
       appId = null,
       endpoints = const EYZFlowEndpoints(),
       _httpClient = null,
       _os = debugOperatingSystemOverride,
       _videoFor = video ?? _defaultVideo;

  /// The stream (not catalogue) id; null for a clip by [url].
  final String? streamId;

  /// The clip, when it is not an EYZFlow stream.
  final Uri? url;

  /// `pk_…`. Without one the key is not checked.
  final String? playerKey;

  /// The dashboard config sent with the key check.
  final String? configId;

  /// The app's package name; read from the platform when null.
  final String? appId;
  final bool isTv;

  /// Starts over at the end instead of ending.
  final bool loop;

  /// The bitrate playback starts at, in bits per second (EYF-1003), e.g.
  /// 20000000 to open at the top quality instead of blurry; null, or not a
  /// positive number: each player's own start. Quality still adapts after
  /// the start. Android starts ExoPlayer's estimate there, Tizen AVPlay's
  /// `STARTBITRATE`, iOS AVPlayer on the highest quality at or below it.
  final int? startBitrate;

  /// With [startBitrate], on iOS: also leaves the qualities below half of
  /// the start one out, so AVPlayer cannot drop to the lowest before its
  /// first frame, which it does on all but fast connections. If the
  /// picture stands still for 3 seconds while it should play, the backdrop
  /// plays on from the full playlist. Off by default: on a slow connection
  /// the first seconds can wait. Other platforms ignore it.
  final bool keepStartQuality;
  final EYZFlowEndpoints endpoints;
  final http.Client? _httpClient;
  final String? _os;
  final EYZFlowBackdropVideo? Function(String? os, bool loop) _videoFor;

  static EYZFlowBackdropVideo? _defaultVideo(String? os, bool loop) =>
      switch (os) {
        'tizen' || 'linux' => AvplayBackdropVideo(),
        'android' || 'ios' => NativeBackdropVideo(loop: loop),
        _ => null,
      };

  EYZFlowBackdropStatus _status = EYZFlowBackdropStatus.idle;
  EYZFlowBackdropStatus get status => _status;

  bool _muted;
  bool get muted => _muted;

  EYZFlowBackdropVideo? _video;

  /// The video while there is one, for `EYZFlowBackdropView`.
  EYZFlowBackdropVideo? get video => _video;

  bool _started = false;
  bool _disposed = false;

  /// Checks the key, loads the stream and plays it. Once per controller.
  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    _set(EYZFlowBackdropStatus.starting);
    final String? os = _os ?? currentOperatingSystem();
    if (!await _checkKey(os) || _disposed) return;
    final EYZFlowBackdropVideo? video = _videoFor(os, loop);
    if (video == null) return _set(EYZFlowBackdropStatus.failed);
    _video = video;
    // The view mounts the surface on this; the native player waits for it.
    notifyListeners();
    try {
      await video.open(
        url ?? EYZFlowSource(id: streamId!, title: '').hlsStreamUrl,
        muted: _muted,
        onEvent: _onEvent,
        startBitrate: validStartBitrate(startBitrate),
        keepStartQuality: keepStartQuality,
      );
    } on Object catch (error) {
      logPlayback('backdrop ${streamId ?? url} failed', error: error);
      if (!_disposed) _fail();
    }
  }

  Future<bool> _checkKey(String? os) async {
    final String? key = playerKey;
    final String? streamId = this.streamId;
    if (key == null || key.isEmpty || streamId == null) return true;
    final http.Client client = _httpClient ?? http.Client();
    try {
      final PlayerPlatform? platform = resolvePlayerPlatform(
        isTv: isTv,
        os: os,
      );
      final String? id = appId ?? await readAppId();
      await PlayerLicenseClient(client: client, endpoints: endpoints).acquire(
        PlayerLicenseRequest(
          key: key,
          streamId: streamId,
          configId: configId,
          app: platform != null && id != null
              ? PlayerApp(platform: platform, id: id)
              : null,
        ),
      );
    } on PlayerLicenseException catch (refusal) {
      logPlayback('backdrop key refused: ${refusal.error.code.wireName}');
      if (!_disposed) _set(EYZFlowBackdropStatus.failed);
      return false;
    } on Object catch (error) {
      // The check could not be made: play on, as the full player does.
      logPlayback('backdrop key check failed', error: error);
    } finally {
      if (_httpClient == null) client.close();
    }
    return true;
  }

  void _onEvent(EYZFlowBackdropVideoEvent event) {
    if (_disposed) return;
    switch (event) {
      case EYZFlowBackdropVideoEvent.playing:
        _set(EYZFlowBackdropStatus.playing);
      case EYZFlowBackdropVideoEvent.paused:
        if (_status == EYZFlowBackdropStatus.playing) {
          _set(EYZFlowBackdropStatus.paused);
        }
      case EYZFlowBackdropVideoEvent.ended:
        _set(EYZFlowBackdropStatus.ended);
      case EYZFlowBackdropVideoEvent.failed:
        _fail();
    }
  }

  /// A failed video is released at once: the host shows its artwork.
  void _fail() {
    final EYZFlowBackdropVideo? video = _video;
    _video = null;
    _set(EYZFlowBackdropStatus.failed);
    if (video != null) unawaited(video.close());
  }

  Future<void> play() async {
    if (_status != EYZFlowBackdropStatus.paused) return;
    await _video?.play();
  }

  Future<void> pause() async {
    if (_status != EYZFlowBackdropStatus.playing) return;
    await _video?.pause();
  }

  Future<void> setMuted(bool muted) async {
    if (_muted == muted) return;
    _muted = muted;
    notifyListeners();
    await _video?.setMuted(muted);
  }

  /// Releases the player. Await [close] instead where the next player must
  /// not start before this one is gone (Tizen).
  Future<void> close() async {
    if (_disposed) return;
    _disposed = true;
    final EYZFlowBackdropVideo? video = _video;
    _video = null;
    _status = EYZFlowBackdropStatus.idle;
    if (video != null) await video.close();
  }

  @override
  void dispose() {
    unawaited(close());
    super.dispose();
  }

  void _set(EYZFlowBackdropStatus status) {
    if (_status == status || _disposed) return;
    _status = status;
    notifyListeners();
  }
}
