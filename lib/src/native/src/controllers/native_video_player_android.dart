part of 'native_video_player_controller.dart';

/// Which episode button the viewer tapped in the native controls.
enum EpisodeButtonRequest { next, episodes }

/// A native interruption or terminal close, scoped to this controller.
class AndroidPlaybackEvent {
  const AndroidPlaybackEvent({
    required this.reason,
    required this.position,
    required this.closed,
  });
  final String reason;
  final Duration position;
  final bool closed;
}

extension AndroidPlaybackController on NativeVideoPlayerController {
  bool get _isAndroidPlayback =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool get _isIOSPlayback =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  Stream<AndroidPlaybackEvent> get androidPlaybackEvents =>
      _androidPlaybackEvents.stream;

  /// Taps on the Cast button, with the playback position at the tap
  /// (EYZFlow patch). Playback goes on; the app decides.
  Stream<Duration> get castRequests => _castRequests.stream;

  /// Shows or hides the Cast button (EYZFlow patch): on Android the
  /// fullscreen route's, on iOS one over AVKit's controls. The app shows it
  /// once it found a Cast device.
  Future<void> setCastButtonVisible(bool visible) async {
    if (_castButtonVisible == visible) return;
    _castButtonVisible = visible;
    if (_isAndroidPlayback) {
      await _androidInvoke<void>('setCastButtonVisible', {'visible': visible});
    } else if (_isIOSPlayback && !_isDisposed) {
      await _methodChannel?.setCastButtonVisible(
        visible,
        label: androidCastLabel,
      );
    }
  }

  /// Taps on the Recap button in the native controls (EYZFlow patch).
  Stream<void> get recapRequests => _recapRequests.stream;

  /// Shows or hides the Recap button (EYZFlow patch): on Android in Media3's
  /// controls beside Cast, on iOS over AVKit's controls under the Cast
  /// button. [label] is its accessibility label.
  Future<void> setRecapButtonVisible(bool visible, {String? label}) async {
    if (_recapButtonVisible == visible && _recapButtonLabel == label) return;
    _recapButtonVisible = visible;
    _recapButtonLabel = label;
    try {
      if (_isAndroidPlayback) {
        await _androidInvoke<void>('setRecapButtonVisible', {
          'visible': visible,
          'label': ?label,
        });
      } else if (_isIOSPlayback && !_isDisposed) {
        await _methodChannel?.setRecapButtonVisible(visible, label: label);
      }
    } on Object catch (e) {
      debugPrint('Error calling setRecapButtonVisible: $e');
    }
  }

  /// Taps on the Next episode and Episodes buttons in the native controls
  /// (EYZFlow patch).
  Stream<EpisodeButtonRequest> get episodeRequests => _episodeRequests.stream;

  /// Shows the Next episode button with [next] as its label and the Episodes
  /// button with [episodes] (EYZFlow patch); null hides one. On Android in
  /// Media3's controls before Recap, on iOS over AVKit's controls under the
  /// Cast and Recap buttons.
  Future<void> setEpisodeButtons({String? next, String? episodes}) async {
    if (_nextEpisodeLabel == next && _episodesLabel == episodes) return;
    _nextEpisodeLabel = next;
    _episodesLabel = episodes;
    try {
      if (_isAndroidPlayback) {
        await _androidInvoke<void>('setEpisodeButtons', {
          'next': ?next,
          'episodes': ?episodes,
        });
      } else if (_isIOSPlayback && !_isDisposed) {
        await _methodChannel?.setEpisodeButtons(next: next, episodes: episodes);
      }
    } on Object catch (e) {
      debugPrint('Error calling setEpisodeButtons: $e');
    }
  }

  Future<T?> _androidInvoke<T>(
    String method, [
    Map<String, Object> arguments = const {},
  ]) async {
    if (!_isAndroidPlayback || _isDisposed) return null;
    return NativeVideoPlayerController._pluginMethodChannel.invokeMethod<T>(
      method,
      {'controllerId': id, ...arguments},
    );
  }

  Future<void> setAndroidPlayerRouteActive(bool active) async {
    await _androidInvoke<void>('setPlayerRouteActive', {'active': active});
  }

  Future<int> getAndroidPlaybackIntentRevision() async =>
      await _androidInvoke<int>('getPlaybackIntentRevision') ?? -1;

  Future<void> playIfAndroidIntentUnchanged(int revision) async {
    await _androidInvoke<void>('playIfIntentUnchanged', {'revision': revision});
    await firetvNativeFullscreenTest();
  }

  Future<void> _setAndroidPipPolicy(bool automatic) async {
    await _androidInvoke<void>('setPictureInPicturePolicy', {
      'allowed': allowsPictureInPicture,
      'automatic': automatic,
    });
  }

  bool _handleAndroidPlaybackEvent(Map<dynamic, dynamic> map) {
    if (_isDisposed) return false;
    final name = map['event'];
    // Android and iOS both send it.
    if (name == 'nextEpisodeRequested' || name == 'episodesRequested') {
      if (!_episodeRequests.isClosed) {
        _episodeRequests.add(
          name == 'nextEpisodeRequested'
              ? EpisodeButtonRequest.next
              : EpisodeButtonRequest.episodes,
        );
      }
      return true;
    }
    if (name == 'recapRequested') {
      if (!_recapRequests.isClosed) _recapRequests.add(null);
      return true;
    }
    if (name == 'castRequested') {
      if (!_castRequests.isClosed) {
        _castRequests.add(
          Duration(milliseconds: (map['positionMs'] as num?)?.toInt() ?? 0),
        );
      }
      return true;
    }
    if (!_isAndroidPlayback) return false;
    if (name != 'playbackPaused' && name != 'playbackClosed') return false;
    final reason = map['reason'];
    const reasons = {
      'hidden',
      'screenOff',
      'audioFocus',
      'noisy',
      'user',
      'pipDismissed',
      'closeButton',
    };
    if (reason is! String || !reasons.contains(reason)) return true;
    final position = Duration(
      milliseconds: (map['positionMs'] as num?)?.toInt() ?? 0,
    );
    _updateState(
      _state.copyWith(
        activityState: PlayerActivityState.paused,
        currentPosition: position,
      ),
    );
    _androidPlaybackEvents.add(
      AndroidPlaybackEvent(
        reason: reason,
        position: position,
        closed: name == 'playbackClosed',
      ),
    );
    return true;
  }
}
