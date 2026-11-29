import 'package:flutter/widgets.dart';

import '../l10n/generated/eyzflow_streaming_localizations.dart';
import '../player/player_controls.dart';
import 'episodes.dart';

/// The series' episodes around the one playing, and what picking one does.
/// `EYZFlowPlayer` puts it above the player; the players read it for the
/// Next episode button and the Episodes panel.
class EpisodesScope extends InheritedWidget {
  const EpisodesScope({super.key, required this.data, required super.child});

  final EpisodesScopeData data;

  static EpisodesScopeData? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<EpisodesScope>()?.data;

  @override
  bool updateShouldNotify(EpisodesScope old) => old.data != data;
}

/// See [EpisodesScope].
@immutable
final class EpisodesScopeData {
  const EpisodesScopeData({
    required this.episodes,
    required this.neighbours,
    required this.onPlay,
    this.seriesTitle,
    this.language,
  });

  /// In viewing order.
  final List<EYZFlowEpisode> episodes;
  final EpisodeNeighbours neighbours;

  /// The series' title in the viewer's language, over the panel.
  final String? seriesTitle;

  /// The texts' language (`preferredSubtitleLanguage`, …); null: the
  /// player's.
  final String? language;

  /// The viewer picked [episode].
  final void Function(EYZFlowEpisode episode, EYZFlowEpisodeSource source)
  onPlay;

  EYZFlowEpisode? get current => neighbours.current;
  EYZFlowEpisode? get next => neighbours.next;
  EYZFlowEpisode? get previous => neighbours.previous;

  /// The Episodes button shows: the episode playing is one of several.
  bool get hasPanel => current != null && episodes.length > 1;

  EYZFlowStreamingLocalizations get labels => episodeLabels(language);

  void playNext() {
    final EYZFlowEpisode? n = next;
    if (n != null) onPlay(n, EYZFlowEpisodeSource.next);
  }

  @override
  bool operator ==(Object other) =>
      other is EpisodesScopeData &&
      identical(other.episodes, episodes) &&
      other.neighbours == neighbours &&
      other.seriesTitle == seriesTitle &&
      other.language == language &&
      other.onPlay == onPlay;

  @override
  int get hashCode =>
      Object.hash(episodes, neighbours, seriesTitle, language, onPlay);
}

/// The episode controls for the TV bottom row: Next episode with its card,
/// and Episodes (which [onOpen] opens); null on a film.
PlayerControlsEpisodes? tvEpisodesEntry(
  EpisodesScopeData? scope, {
  required VoidCallback onOpen,
}) {
  if (scope == null || scope.current == null) return null;
  final EYZFlowEpisode? next = scope.next;
  if (next == null && !scope.hasPanel) return null;
  final EYZFlowStreamingLocalizations labels = scope.labels;
  return PlayerControlsEpisodes(
    next: next == null
        ? null
        : PlayerControlsNextEpisode(
            badge: episodeBadge(next),
            title: episodeDisplayTitle(next, labels),
            image: next.image,
            description: next.description,
          ),
    onNext: next == null ? null : scope.playNext,
    onOpen: scope.hasPanel ? onOpen : null,
    nextLabel: labels.nextEpisode,
    episodesLabel: labels.episodes,
  );
}
