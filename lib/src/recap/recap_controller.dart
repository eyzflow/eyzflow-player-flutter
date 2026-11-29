import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import '../l10n/generated/eyzflow_streaming_localizations.dart';
import 'recap.dart';
import 'recap_moments.dart';
import 'recap_rules.dart';

/// What [EYZFlowRecapSession] gives the app: the recap the viewer opened.
@immutable
final class RecapOpened {
  const RecapOpened({
    required this.language,
    required this.title,
    required this.slides,
  });

  final String? language;
  final String? title;

  /// How many slides show: those up to the viewer's position, at most 12.
  final int slides;
}

/// The recaps found for the stream playing, and what the app asked of them.
/// `EYZFlowPlayer` puts it above the player; the players read it.
class RecapScope extends InheritedWidget {
  const RecapScope({super.key, required this.data, required super.child});

  final RecapScopeData data;

  static RecapScopeData? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RecapScope>()?.data;

  @override
  bool updateShouldNotify(RecapScope old) => old.data != data;
}

/// See [RecapScope].
@immutable
final class RecapScopeData {
  const RecapScopeData({
    this.film,
    this.season,
    this.video = false,
    this.sound = false,
    this.resumed = false,
    this.resumedAfterBreak = false,
    this.language,
    this.openOnStart = false,
    this.onOpen,
    this.onClose,
  });

  /// The film's own recap, once loaded.
  final EYZFlowRecap? film;

  /// The season recap (the episodes before), once loaded.
  final EYZFlowRecap? season;

  /// Recap with video asked for (`recapVideo`, `features.recapVideo`).
  final bool video;

  /// The sound under the moments when the viewer never chose.
  final bool sound;

  /// Playback started away from the beginning: the viewer is resuming.
  final bool resumed;

  /// ... after [recapResumeBreakDays] or more.
  final bool resumedAfterBreak;

  /// The language of the Recap button's text when no recap says its own.
  final String? language;

  /// Open the film's recap as soon as the film stands at its start position.
  final bool openOnStart;

  final ValueChanged<RecapOpened>? onOpen;
  final VoidCallback? onClose;

  bool get hasAny => film != null || season != null;

  @override
  bool operator ==(Object other) =>
      other is RecapScopeData &&
      identical(other.film, film) &&
      identical(other.season, season) &&
      other.video == video &&
      other.sound == sound &&
      other.resumed == resumed &&
      other.resumedAfterBreak == resumedAfterBreak &&
      other.language == language &&
      other.openOnStart == openOnStart &&
      other.onOpen == onOpen &&
      other.onClose == onClose;

  @override
  int get hashCode => Object.hash(
    film,
    season,
    video,
    sound,
    resumed,
    resumedAfterBreak,
    language,
    openOnStart,
    onOpen,
    onClose,
  );
}

/// What a player lets the recap do with the film.
abstract interface class RecapPlaybackHost {
  /// The film's position now, in seconds; null before it is known.
  double? get position;

  Future<void> pause();
  Future<void> play();

  /// Before the recap shows: e.g. leave the native full screen, hide the
  /// native controls and the Cast button.
  void recapWillOpen();

  /// After it closed.
  void recapDidClose();

  /// The film's moments on the recap's photos, or null where this player
  /// shows stills only.
  RecapMomentPlayer? get moments;

  /// A season recap's moments from the earlier episodes they name (`&s=`,
  /// EYF-542), on a second player; null where a second decoder is not
  /// reliable (TVs) and the season recap shows stills.
  RecapMomentPlayer? get episodeMoments;
}

/// Plays the recap's moments of the film on the player's own surface (recap
/// with video).
abstract interface class RecapMomentPlayer {
  /// Before the first slide: playback reporting holds, quality is capped, the
  /// sound goes quiet. [viewerPosition] is where the viewer was.
  Future<void> begin(double viewerPosition);

  /// Plays [moment] (of [stream], for a season recap's episode moments);
  /// [onShowing] once a frame of it plays. Replaces the moment before.
  void show(
    RecapVideoMoment moment, {
    required void Function() onShowing,
    String? stream,
  });

  /// The slideshow paused (or finished): the moment holds still with it.
  void setPaused(bool paused);

  /// Stops the moment on screen (a step, or a slide without one).
  void stop();

  /// The sound under the moments, faded in or out.
  void setSound(bool on);

  /// Puts the film back where the viewer was, with its sound, and lets
  /// playback report again. [restore] false only gives the sound back and
  /// lets it report (the player went away).
  Future<void> end({bool restore = true});
}

/// The recap open now.
@immutable
final class RecapSession {
  const RecapSession({
    required this.recap,
    required this.kind,
    required this.slides,
    required this.video,
    this.sound = false,
    this.episodes = false,
  });

  final EYZFlowRecap recap;
  final RecapKind kind;
  final List<RecapSlide> slides;

  /// Each slide plays its moment of the film (recap with video).
  final bool video;

  /// With [video], a season recap's moments play from the episodes its
  /// slides name, on the second player ([RecapPlaybackHost.episodeMoments]).
  final bool episodes;

  /// The film's sound under the moments at the start: the viewer's own
  /// choice on this device, else the default.
  final bool sound;
}

/// One player's recap: whether one is offered now, and the one open.
///
/// The player feeds it [update] with every position report it takes as
/// watching (none while a moment plays), and [scope] from its
/// [RecapScope]; the Recap buttons (in the control bar, over the video) read
/// [offer] and call [open].
final class RecapController extends ChangeNotifier {
  RecapController({required this.host, this.reducedMotion = _noReduce});

  final RecapPlaybackHost host;

  /// Whether the platform asks for reduced motion (read at opening).
  final bool Function() reducedMotion;

  static bool _noReduce() => false;

  RecapScopeData? _scope;
  RecapScopeData? get scope => _scope;
  set scope(RecapScopeData? value) {
    if (value == _scope) return;
    _scope = value;
    _recompute();
  }

  /// Where the film playing on this player load started, so the button over
  /// the video knows how long the viewer has watched.
  double? _startPosition;
  double? _position;
  bool _finished = false;
  bool _blocked = true;
  bool _skipShowing = false;
  bool _ads = false;
  bool _openedOnStart = false;
  bool _disposed = false;

  RecapOffer? _offer;

  /// The recap offered now; null offers none.
  RecapOffer? get offer => _offer;

  RecapSession? _session;

  /// The recap open now.
  RecapSession? get session => _session;

  bool get isOpen => _session != null;

  /// The latest watching facts. [position] in seconds (null before it is
  /// known); [blocked]: loading, an error, an ad, casting, the app's overlay;
  /// [ads]: the stream plays ads (no recap video then).
  void update({
    required double? position,
    bool playing = true,
    required bool finished,
    required bool blocked,
    required bool skipShowing,
    required bool ads,
  }) {
    // Where playback started is the first position that plays: the ticks
    // before the resume seek report 0.
    if (position != null && playing) {
      _startPosition ??= position;
    }
    _position = position;
    _finished = finished;
    _blocked = blocked;
    _skipShowing = skipShowing;
    _ads = ads;
    _recompute();
    _maybeOpenOnStart();
  }

  /// A new stream on this player: its own start and recap.
  void reset() {
    _startPosition = null;
    _position = null;
    _finished = false;
    _openedOnStart = false;
    _recompute();
  }

  void _recompute() {
    if (_disposed) return;
    final RecapScopeData? scope = _scope;
    final double? position = _position;
    final RecapOffer? next = scope == null || position == null
        ? null
        : recapOffer(
            position: position,
            hasRecap: scope.film != null,
            slidesSoFar: scope.film == null
                ? 0
                : recapSlidesUpTo(scope.film!.slides, position).length,
            hasSeasonRecap: scope.season != null,
            finished: _finished,
            blocked: _blocked || _session != null,
            skipShowing: _skipShowing,
            resumed: scope.resumed,
            resumedAfterBreak: scope.resumedAfterBreak,
            playedSinceStart: _startPosition == null
                ? null
                : (position - _startPosition!).clamp(0, double.infinity),
          );
    if (next == _offer) return;
    _offer = next;
    notifyListeners();
  }

  /// The app asked for the recap on start: once the film stands at its start
  /// position and the recap has loaded, in the first seconds only.
  void _maybeOpenOnStart() {
    final RecapScopeData? scope = _scope;
    if (_openedOnStart || scope == null || !scope.openOnStart) return;
    final double? position = _position;
    final double? start = _startPosition;
    if (position == null || start == null || _blocked || _session != null) {
      return;
    }
    if (position - start > recapProminentSeconds) {
      _openedOnStart = true;
      return;
    }
    if (scope.film == null || _opening) return;
    _openedOnStart = true;
    // Retried on the next report while nothing opened (no slides yet).
    unawaited(
      open(RecapKind.film).then((_) {
        if (_session == null) _openedOnStart = false;
      }),
    );
  }

  /// Opens [kind]'s recap: the film pauses and the slides up to here show.
  Future<void> open(RecapKind kind) async {
    final RecapScopeData? scope = _scope;
    if (scope == null || _session != null || _opening) return;
    _opening = true;
    try {
      await _open(scope, kind);
    } finally {
      _opening = false;
    }
  }

  bool _opening = false;

  Future<void> _open(RecapScopeData scope, RecapKind kind) async {
    final EYZFlowRecap? recap = kind == RecapKind.season
        ? scope.season
        : scope.film;
    if (recap == null) return;
    final double position = host.position ?? _position ?? 0;
    // The season recap is about the episodes before: all of it may show.
    final List<RecapSlide> slides = condenseRecapSlides(
      recap.slides,
      kind == RecapKind.season ? double.maxFinite : position,
    );
    if (slides.isEmpty) return;
    // A season recap whose slides name their episodes plays them on a second
    // player; the film's own player has none of their moments.
    final bool episodes =
        kind == RecapKind.season && recapHasEpisodeMoments(slides);
    final RecapMomentPlayer? moments = episodes
        ? host.episodeMoments
        : host.moments;
    final bool video =
        moments != null &&
        recapPlaysVideo(
          media: scope.video ? RecapMedia.video : RecapMedia.image,
          season: kind == RecapKind.season,
          episodeMoments: episodes,
          ads: _ads,
          reducedMotion: reducedMotion(),
        );
    // Read on every opening, so a default changed in the config applies to
    // the next recap.
    final bool sound = video && ((await readRecapSound()) ?? scope.sound);
    if (_disposed || _session != null) return;
    _session = RecapSession(
      recap: recap,
      kind: kind,
      slides: slides,
      video: video,
      sound: sound,
      episodes: video && episodes,
    );
    host.recapWillOpen();
    _viewerPosition = position;
    _recompute();
    notifyListeners();
    await host.pause();
    if (video) {
      moments.setSound(sound);
      await moments.begin(position);
    }
    scope.onOpen?.call(
      RecapOpened(
        language: recap.language,
        title: recap.title,
        slides: slides.length,
      ),
    );
  }

  double _viewerPosition = 0;

  /// Where the viewer was when the recap opened, in seconds.
  double get viewerPosition => _viewerPosition;

  bool _closing = false;

  /// Back to the film, which plays on from where the viewer was.
  Future<void> close() async {
    final RecapSession? session = _session;
    if (session == null || _closing) return;
    _closing = true;
    try {
      if (session.video) await _momentsOf(session)?.end();
      _session = null;
      if (_disposed) return;
      host.recapDidClose();
      _recompute();
      notifyListeners();
      await host.play();
      _scope?.onClose?.call();
    } finally {
      _closing = false;
    }
  }

  /// The viewer toggled the recap's sound: remembered on the device, and it
  /// wins over the default from then on.
  void soundChanged(bool on) => unawaited(writeRecapSound(on));

  /// The player goes on with another stream (or goes away): an open recap
  /// ends without touching the film, which is no longer the viewer's.
  void abandon() {
    final RecapSession? session = _session;
    if (session == null) return;
    _session = null;
    if (session.video) unawaited(_momentsOf(session)?.end(restore: false));
    if (_disposed) return;
    host.recapDidClose();
    _recompute();
    notifyListeners();
  }

  /// The player that plays [session]'s moments.
  RecapMomentPlayer? _momentsOf(RecapSession session) =>
      session.episodes ? host.episodeMoments : host.moments;

  /// The player playing the open recap's moments; null with stills.
  RecapMomentPlayer? get sessionMoments {
    final RecapSession? session = _session;
    return session == null || !session.video ? null : _momentsOf(session);
  }

  /// The labels of the Recap button for [offer]: what it says, and its
  /// tooltip.
  ({String label, String tooltip}) labelsFor(RecapOffer offer) {
    final EYZFlowStreamingLocalizations l10n = recapLabels(
      (offer.kind == RecapKind.season ? _scope?.season : _scope?.film)
              ?.language ??
          _scope?.language,
    );
    return (
      label: offer.kind == RecapKind.season
          ? l10n.recapPreviously
          : offer.prominent
          ? l10n.recapCatchUp
          : l10n.recap,
      tooltip: offer.kind == RecapKind.season
          ? l10n.recapPreviously
          : l10n.recapOpen,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    final RecapSession? session = _session;
    if (session != null && session.video) {
      unawaited(_momentsOf(session)?.end(restore: false));
    }
    _session = null;
    super.dispose();
  }
}

/// What [findEYZFlowRecapOffer] found: a Recap button for the app's film
/// page.
@immutable
final class RecapOfferBeforePlay {
  const RecapOfferBeforePlay({
    required this.prominent,
    required this.slides,
    this.language,
    this.title,
  });

  /// Show it prominently ("Catch up"): last watched 3 or more
  /// days ago.
  final bool prominent;

  /// How many slides the recap will show (at most 12).
  final int slides;
  final String? language;
  final String? title;
}

/// A Recap button outside the player, e.g. next to "Continue watching" on the
/// app's film page: whether the film's recap is worth offering before
/// playback, by the same rules as the player's own button. Fetches nothing
/// under 5 minutes; any failure means no recap and stays silent.
///
/// Open it with `EYZFlowPlayer(openRecapOnStart: true)`, which shows the same
/// slides at the same position.
Future<RecapOfferBeforePlay?> findEYZFlowRecapOffer({
  required String streamId,
  required double position,
  bool completed = false,
  DateTime? lastWatchedAt,
  Iterable<String?> languages = const <String?>[],
  Uri? recapUrl,
  http.Client? client,
}) async {
  if (recapBeforePlay(
        position: position,
        completed: completed,
        slidesSoFar: recapMinSlides,
        longBreak: false,
      ) ==
      null) {
    return null;
  }
  final EYZFlowRecap? recap = await loadEYZFlowRecap(
    streamId: streamId,
    url: recapUrl,
    languages: recapLanguages(languages),
    client: client,
  );
  if (recap == null) return null;
  final ({bool prominent})? offer = recapBeforePlay(
    position: position,
    completed: completed,
    slidesSoFar: recapSlidesUpTo(recap.slides, position).length,
    longBreak: isLongRecapBreak(lastWatchedAt, DateTime.now()),
  );
  if (offer == null) return null;
  return RecapOfferBeforePlay(
    prominent: offer.prominent,
    slides: condenseRecapSlides(recap.slides, position).length,
    language: recap.language,
    title: recap.title,
  );
}
