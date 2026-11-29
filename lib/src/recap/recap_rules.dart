import 'dart:math' as math;

import 'package:meta/meta.dart';

import 'recap.dart';

/// When the player offers a recap, and how. Wherever a recap is offered, a
/// Recap icon sits in the control bar beside the other icon buttons (and
/// shows and hides with it). Right after a resume or at the start of an
/// episode, a Recap button also shows over the video for a short while,
/// shaped like the Skip intro button:
///
/// | Moment                                               | Control bar icon | Button over the video   |
/// | ---------------------------------------------------- | ---------------- | ----------------------- |
/// | Film not started, or less than 5 minutes in          | no               | no                      |
/// | 5 minutes in, with at least 2 slides up to here      | yes              | no                      |
/// | Resuming there (first 20 s)                          | yes              | yes                     |
/// | Resuming after several days (first 20 s)             | yes              | yes, prominently        |
/// | Start of an episode with a season recap (first 5 min) | yes (season)    | first 20 s, prominently |
/// | Film finished (ended, end screen)                    | no               | no                      |
/// | No recap for the stream                              | no               | no                      |
/// | An ad, casting, the app's overlay, an open recap     | no               | no                      |
/// | A skip button showing                                | yes              | no                      |

/// Seconds into the film before its own recap is offered.
const double recapMinPosition = 5 * 60;

/// Slides up to the position a recap needs to be worth offering.
const int recapMinSlides = 2;

/// For this many seconds after playback starts (a resume, an episode's
/// start), the button over the video shows.
const double recapProminentSeconds = 20;

/// Days since the viewer last watched from which a resume counts as "after a
/// long break".
const int recapResumeBreakDays = 3;

/// Which recap is offered.
enum RecapKind {
  /// The film's own recap: the story so far.
  film,

  /// The season recap: the episodes before.
  season,
}

/// A recap offered now. [button]: the Recap button over the video shows too;
/// [prominent]: in the accent colour ("Catch up",
/// "Previously").
@immutable
final class RecapOffer {
  const RecapOffer({
    required this.kind,
    required this.button,
    required this.prominent,
  });

  final RecapKind kind;
  final bool button;
  final bool prominent;

  @override
  bool operator ==(Object other) =>
      other is RecapOffer &&
      other.kind == kind &&
      other.button == button &&
      other.prominent == prominent;

  @override
  int get hashCode => Object.hash(kind, button, prominent);

  @override
  String toString() =>
      'RecapOffer(${kind.name}, button: $button, prominent: $prominent)';
}

/// Whether a recap is offered now, for which recap, and whether with the
/// button over the video. Null: no recap is offered, not even in the control
/// bar.
///
/// * [position]: seconds into the film.
/// * [hasRecap]: the film's own recap was found; [slidesSoFar] its slides up
///   to [position].
/// * [hasSeasonRecap]: a season recap (the episodes before) was found.
/// * [finished]: ended, or the end screen shows.
/// * [blocked]: something else owns the screen: loading, an error, an ad,
///   casting, the app's overlay, an open recap.
/// * [skipShowing]: a skip button shows where the Recap button would go.
/// * [resumed]: playback started away from the beginning;
///   [resumedAfterBreak]: after [recapResumeBreakDays] or more.
/// * [playedSinceStart]: seconds played since playback started on this load;
///   null before it starts.
RecapOffer? recapOffer({
  required double position,
  required bool hasRecap,
  required int slidesSoFar,
  required bool hasSeasonRecap,
  required bool finished,
  required bool blocked,
  required bool skipShowing,
  required bool resumed,
  required bool resumedAfterBreak,
  required double? playedSinceStart,
}) {
  if (blocked || finished) return null;
  final bool early =
      playedSinceStart == null || playedSinceStart < recapProminentSeconds;
  final bool button = early && !skipShowing;

  // The start of an episode: the season so far.
  if (position < recapMinPosition) {
    if (!hasSeasonRecap) return null;
    return RecapOffer(
      kind: RecapKind.season,
      button: button,
      prominent: button,
    );
  }

  if (!hasRecap || slidesSoFar < recapMinSlides) return null;
  final bool resumeButton = button && resumed;
  return RecapOffer(
    kind: RecapKind.film,
    button: resumeButton,
    prominent: resumeButton && resumedAfterBreak,
  );
}

/// Whether [lastWatchedAt] lies [recapResumeBreakDays] or more before [now].
/// False without a date.
bool isLongRecapBreak(DateTime? lastWatchedAt, DateTime now) =>
    lastWatchedAt != null &&
    now.difference(lastWatchedAt) >= const Duration(days: recapResumeBreakDays);

/// A Recap button outside the player, e.g. next to "Continue watching" on an
/// app's film page: whether the film's recap is worth offering before
/// playback starts, by the same rules as the player's own button. Null: no
/// button; otherwise whether prominently ("Catch up").
({bool prominent})? recapBeforePlay({
  required double position,
  required bool completed,
  required int slidesSoFar,
  required bool longBreak,
}) {
  if (completed || position < recapMinPosition) return null;
  if (slidesSoFar < recapMinSlides) return null;
  return (prominent: longBreak);
}

/// A slide shown earlier, still in the stack behind the current one: which
/// slide, and the step it was shown at.
@immutable
final class StackedSlide {
  const StackedSlide(this.index, this.run);

  final int index;
  final int run;

  @override
  bool operator ==(Object other) =>
      other is StackedSlide && other.index == index && other.run == run;

  @override
  int get hashCode => Object.hash(index, run);

  @override
  String toString() => 'StackedSlide($index, $run)';
}

/// How many earlier slides the stack keeps: two fanned out behind the front
/// one, and one fading away.
const int recapStackDepth = 3;

/// The slideshow's place. [run] goes up by one on every step, so each showing
/// of a slide has its own key. [trail] holds the slides shown before, the
/// latest first, so they can stay in the stack behind the new one. [dir]: 1
/// forward, -1 back. [done]: finished, the last slide stays with "Continue
/// watching".
@immutable
final class RecapSlideState {
  const RecapSlideState({
    this.index = 0,
    this.done = false,
    this.run = 0,
    this.dir = 1,
    this.trail = const <StackedSlide>[],
  });

  final int index;
  final bool done;
  final int run;
  final int dir;
  final List<StackedSlide> trail;

  /// Steps to slide [to] (clamped to the [count] slides).
  RecapSlideState go(int to, int count) {
    final int next = to.clamp(0, count - 1);
    return RecapSlideState(
      index: next,
      done: false,
      run: run + 1,
      dir: next < index ? -1 : 1,
      trail: <StackedSlide>[
        StackedSlide(index, run),
        ...trail,
      ].take(recapStackDepth).toList(),
    );
  }

  /// The last slide finished: it stays, with "Continue watching".
  RecapSlideState finish() => RecapSlideState(
    index: index,
    done: true,
    run: run,
    dir: dir,
    trail: trail,
  );
}

/// How the recap shows its slides: stills, or the film's moments over them.
enum RecapMedia { image, video }

/// A slide's moment plays from [from] and stops at [until] (film seconds).
typedef RecapVideoMoment = ({double from, double until});

/// A moment ends this long before the viewer's position, so the recap never
/// plays into what comes next.
const double recapVideoMarginSeconds = 1;

/// The shortest moment worth playing; a shorter one keeps its still.
const double recapVideoMinSeconds = 2;

/// The part of the film a slide plays: from its own moment for as long as the
/// slide shows (and a second more), never past the viewer's position. Null
/// keeps the still: a slide without its own `#t`, or one too close to where
/// the viewer is.
RecapVideoMoment? recapVideoMoment(
  RecapSlide slide,
  double slideSeconds,
  double viewerPosition,
) {
  if (!slide.ownMoment || !slide.at.isFinite || slide.at < 0) return null;
  final double until = math.min(
    slide.at + slideSeconds + 1,
    viewerPosition - recapVideoMarginSeconds,
  );
  if (until - slide.at < recapVideoMinSeconds) return null;
  return (from: slide.at, until: until);
}

/// Whether this recap may play moments: asked for, not with ads (an ad SDK
/// watching the playhead could start a break), and not when the viewer asked
/// for reduced motion. A season recap plays only when its slides name the
/// episodes their moments are in ([episodeMoments], EYF-542) and the player
/// can play them on a second player; older season recaps keep their stills.
bool recapPlaysVideo({
  required RecapMedia media,
  required bool season,
  bool episodeMoments = false,
  required bool ads,
  required bool reducedMotion,
}) {
  if (season && !episodeMoments) return false;
  return media == RecapMedia.video && !ads && !reducedMotion;
}

/// Whether a season recap's slides name the episodes their moments are in,
/// so they can be played (`&s=` with `#t`).
bool recapHasEpisodeMoments(Iterable<RecapSlide> slides) =>
    slides.any((RecapSlide s) => s.ownMoment && s.stream != null);

/// A season recap slide's moment in the earlier episode it names.
typedef RecapEpisodeMoment = ({double from, double until, String stream});

/// The part of an earlier episode a season recap's slide plays: its moment
/// in that episode, for as long as the slide shows and a second more. The
/// viewer's position does not limit it (it is another episode, already
/// watched). Null keeps the still: no episode named, or no moment of its own.
RecapEpisodeMoment? episodeMoment(RecapSlide slide, double slideSeconds) {
  final String? stream = slide.stream;
  if (stream == null) return null;
  final RecapVideoMoment? moment = recapVideoMoment(
    slide,
    slideSeconds,
    double.infinity,
  );
  if (moment == null) return null;
  return (from: moment.from, until: moment.until, stream: stream);
}

/// The recap's video is about two thirds of the player wide: 720p is plenty,
/// and makes every seek lighter.
const int recapVideoMaxHeight = 720;

/// With sound on, the film plays this loud under the recap.
const double recapSoundVolume = 0.3;

/// A moment's sound fades in over this long once it shows, and out over the
/// same length at its end.
const Duration recapSoundFade = Duration(milliseconds: 600);
