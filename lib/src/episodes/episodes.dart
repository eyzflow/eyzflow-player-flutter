/// Episodes of a series (EYF-557): the Next episode button, the Episodes
/// panel and the end screen's "Up next". The player finds them itself from
/// the episode it plays (`EYZFlowFilm(catalogueId)`) on the storefront, or
/// the app passes its own list (`EYZFlowPlayer.episodes`).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import '../core/api.dart';
import '../l10n/generated/eyzflow_streaming_localizations.dart';
import '../l10n/language_names.dart';
import '../l10n/player_language.dart';

/// One episode the player can switch to.
@immutable
final class EYZFlowEpisode {
  const EYZFlowEpisode({
    required this.catalogueId,
    required this.streamId,
    this.offerId,
    this.season,
    this.episode,
    this.title = '',
    this.description,
    this.image,
    this.duration,
    this.progressSeconds,
    this.completed = false,
    this.seasonRecaps = const <EYZFlowSeasonRecap>[],
    this.data,
  });

  /// The episode's catalogue entry (watch progress is saved to it).
  final String catalogueId;

  /// The stream it plays (its offer's full film).
  final String streamId;

  /// The offer, for licensor royalties.
  final String? offerId;
  final int? season;
  final int? episode;

  /// Its own title, without the series title or the `S01E03` code; empty
  /// when it has none (the player then says "Episode 3").
  final String title;
  final String? description;

  /// A picture of the episode, shown 16:9.
  final Uri? image;

  /// Its length.
  final Duration? duration;

  /// Where the viewer stopped, in seconds; null when not started.
  final double? progressSeconds;

  /// The viewer watched it to the end.
  final bool completed;

  /// Its season recaps ("Previously"), one per language: offered at the
  /// start of the episode.
  final List<EYZFlowSeasonRecap> seasonRecaps;

  /// Anything of the app's own, handed back with `onEpisodeChange`.
  final Object? data;

  @override
  bool operator ==(Object other) =>
      other is EYZFlowEpisode &&
      other.catalogueId == catalogueId &&
      other.streamId == streamId &&
      other.offerId == offerId &&
      other.season == season &&
      other.episode == episode &&
      other.title == title &&
      other.description == description &&
      other.image == image &&
      other.duration == duration &&
      other.progressSeconds == progressSeconds &&
      other.completed == completed &&
      listEquals(other.seasonRecaps, seasonRecaps) &&
      other.data == data;

  @override
  int get hashCode => Object.hash(
    catalogueId,
    streamId,
    offerId,
    season,
    episode,
    title,
    description,
    image,
    duration,
    progressSeconds,
    completed,
    Object.hashAll(seasonRecaps),
    data,
  );

  @override
  String toString() =>
      'EYZFlowEpisode($catalogueId, ${episodeBadge(this)}, stream $streamId)';
}

/// An episode's season recap in one language.
@immutable
final class EYZFlowSeasonRecap {
  const EYZFlowSeasonRecap({required this.language, required this.url});

  final String language;
  final Uri url;

  @override
  bool operator ==(Object other) =>
      other is EYZFlowSeasonRecap &&
      other.language == language &&
      other.url == url;

  @override
  int get hashCode => Object.hash(language, url);
}

/// Where a pick came from.
enum EYZFlowEpisodeSource {
  /// The Next episode button.
  next,

  /// The episode before (Shift+P on a keyboard).
  previous,

  /// The Episodes panel.
  panel,

  /// The end screen's "Up next".
  upNext,
}

/// The viewer picked another episode: `onEpisodeChange` hears it first.
final class EYZFlowEpisodeChange {
  EYZFlowEpisodeChange(this.episode, {required this.source});

  final EYZFlowEpisode episode;
  final EYZFlowEpisodeSource source;

  bool _prevented = false;
  bool get isPrevented => _prevented;

  /// The player does not play the episode itself: the app handles it (e.g.
  /// an episode the viewer still has to buy).
  void preventDefault() => _prevented = true;
}

int _rank(int? n) => n ?? 1 << 30;

/// The episodes in viewing order: season, then episode; unnumbered ones
/// last, in their order.
List<EYZFlowEpisode> sortEpisodes(Iterable<EYZFlowEpisode> list) {
  final List<(int, EYZFlowEpisode)> indexed = <(int, EYZFlowEpisode)>[
    for (final (int i, EYZFlowEpisode e) in list.indexed) (i, e),
  ];
  indexed.sort((a, b) {
    final int bySeason = _rank(a.$2.season).compareTo(_rank(b.$2.season));
    if (bySeason != 0) return bySeason;
    final int byEpisode = _rank(a.$2.episode).compareTo(_rank(b.$2.episode));
    if (byEpisode != 0) return byEpisode;
    return a.$1.compareTo(b.$1);
  });
  return <EYZFlowEpisode>[for (final (_, EYZFlowEpisode e) in indexed) e];
}

/// The episode playing and the ones before and after it in viewing order.
typedef EpisodeNeighbours = ({
  EYZFlowEpisode? current,
  EYZFlowEpisode? previous,
  EYZFlowEpisode? next,
});

const EpisodeNeighbours noEpisodeNeighbours = (
  current: null,
  previous: null,
  next: null,
);

/// The episode playing (by catalogue entry, else by stream) and the ones
/// before and after it in viewing order.
EpisodeNeighbours episodeNeighbours(
  Iterable<EYZFlowEpisode> list, {
  String? catalogueId,
  required String streamId,
}) {
  final List<EYZFlowEpisode> ordered = sortEpisodes(list);
  int index = catalogueId == null
      ? -1
      : ordered.indexWhere((EYZFlowEpisode e) => e.catalogueId == catalogueId);
  if (index < 0) {
    index = ordered.indexWhere((EYZFlowEpisode e) => e.streamId == streamId);
  }
  if (index < 0) return noEpisodeNeighbours;
  return (
    current: ordered[index],
    previous: index > 0 ? ordered[index - 1] : null,
    next: index + 1 < ordered.length ? ordered[index + 1] : null,
  );
}

/// One season's episodes; [season] null when none has a number.
typedef EpisodeSeason = ({int? season, List<EYZFlowEpisode> episodes});

/// The episodes grouped by season, in order.
List<EpisodeSeason> episodesBySeason(Iterable<EYZFlowEpisode> list) {
  final List<EpisodeSeason> groups = <EpisodeSeason>[];
  for (final EYZFlowEpisode episode in sortEpisodes(list)) {
    if (groups.isNotEmpty && groups.last.season == episode.season) {
      groups.last.episodes.add(episode);
    } else {
      groups.add((season: episode.season, episodes: <EYZFlowEpisode>[episode]));
    }
  }
  return groups;
}

/// "S1 E3", "E3" without a season, "" without either.
String episodeBadge(EYZFlowEpisode episode) => <String>[
  if (episode.season != null) 'S${episode.season}',
  if (episode.episode != null) 'E${episode.episode}',
].join(' ');

/// Where to start an episode, in seconds: the viewer's position, unless it
/// is finished, barely started or at the very end (null: from the start).
double? episodeStartTime(EYZFlowEpisode episode) {
  final double at = episode.progressSeconds ?? 0;
  if (episode.completed || at < 10) return null;
  final Duration? duration = episode.duration;
  if (duration != null && at >= duration.inMilliseconds / 1000 - 30) {
    return null;
  }
  return at;
}

/// The season recap in the first wanted language the episode has, else its
/// first one; null without any.
Uri? episodeSeasonRecap(EYZFlowEpisode episode, Iterable<String?> wanted) {
  final List<EYZFlowSeasonRecap> recaps = episode.seasonRecaps;
  for (final String? language in wanted) {
    if (language == null || language.trim().isEmpty) continue;
    for (final EYZFlowSeasonRecap recap in recaps) {
      if (EYZFlowLanguageNames.sameBaseLanguage(recap.language, language)) {
        return recap.url;
      }
    }
  }
  return recaps.isEmpty ? null : recaps.first.url;
}

final RegExp _episodeCode = RegExp(
  r'\s*[-–—:|]?\s*S\d{1,3}\s*E\d{1,4}\s*$',
  caseSensitive: false,
);
final RegExp _leadingSeparator = RegExp(r'^\s*[-–—:|]\s*');

/// An episode's title for the player: without the series title in front and
/// the "S01E03" code behind ("Ballroom - S01E03" → ""); empty when nothing
/// but those is left (the badge says enough).
String cleanEpisodeTitle(String raw, [String? seriesTitle]) {
  String title = raw.trim();
  final String series = seriesTitle?.trim() ?? '';
  if (series.isNotEmpty &&
      title.toLowerCase().startsWith(series.toLowerCase())) {
    title = title.substring(series.length);
  }
  return title
      .replaceFirst(_episodeCode, '')
      .replaceFirst(_leadingSeparator, '')
      .trim();
}

Map<String, Object?>? _map(Object? value) =>
    value is Map ? value.cast<String, Object?>() : null;

List<Map<String, Object?>> _maps(Object? value) => value is List
    ? <Map<String, Object?>>[for (final Object? item in value) ?_map(item)]
    : const <Map<String, Object?>>[];

String? _string(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

int? _int(Object? value) => value is num ? value.toInt() : null;

bool _languageMatches(Object? code, String? wanted) =>
    code is String &&
    wanted != null &&
    wanted.isNotEmpty &&
    EYZFlowLanguageNames.sameBaseLanguage(code, wanted);

/// One content API episode (`catalogues/:series/hierarchy`) as an
/// [EYZFlowEpisode]; null without a playable full film.
EYZFlowEpisode? episodeFromApi(
  Map<String, Object?> item, {
  String? language,
  String? seriesTitle,
}) {
  final List<Map<String, Object?>> offers = _maps(item['offers']);
  String? filmId(Map<String, Object?> o) =>
      _string(_map(o['full_film'])?['id']);
  final Map<String, Object?>? offer =
      offers
          .where(
            (o) => filmId(o) != null && o['availability'] != 'licence_ended',
          )
          .firstOrNull ??
      offers.where((o) => filmId(o) != null).firstOrNull;
  final String? id = _string(item['id']);
  final String? streamId = offer == null ? null : filmId(offer);
  if (id == null || streamId == null) return null;
  final List<Map<String, Object?>> localizations = _maps(item['localizations']);
  final Map<String, Object?>? localization =
      localizations
          .where((l) => _languageMatches(l['language_code'], language))
          .firstOrNull ??
      localizations.firstOrNull;
  final String title = cleanEpisodeTitle(
    _string(localization?['title']) ?? _string(item['title']) ?? '',
    seriesTitle,
  );
  final String? description =
      _string(localization?['pitch']) ?? _string(localization?['overview']);
  final Map<String, Object?>? artwork = _maps(
    item['artworks'],
  ).where((a) => _string(a['thumb_url'] ?? a['url']) != null).firstOrNull;
  final String? image = artwork == null
      ? null
      : _string(artwork['thumb_url']) ?? _string(artwork['url']);
  final int? runtime = _int(item['runtime']);
  final Map<String, Object?>? progress = _map(item['watch_progress']);
  final Object? seconds = progress?['progress_seconds'];
  return EYZFlowEpisode(
    catalogueId: id,
    streamId: streamId,
    offerId: _string(offer!['id']),
    season: _int(item['season_number']),
    episode: _int(item['episode_number']),
    title: title,
    description: description,
    image: image == null ? null : Uri.tryParse(image),
    duration: runtime == null || runtime <= 0
        ? null
        : Duration(minutes: runtime),
    progressSeconds: seconds is num ? seconds.toDouble() : null,
    completed: progress?['completed'] == true,
    seasonRecaps: <EYZFlowSeasonRecap>[
      for (final Map<String, Object?> r in _maps(
        _map(offer['full_film'])?['season_recaps'],
      ))
        if (_string(r['language']) case final String language)
          if (Uri.tryParse(_string(r['url']) ?? '') case final Uri url
              when url.hasScheme)
            EYZFlowSeasonRecap(language: language, url: url),
    ],
  );
}

/// A series and its episodes, as [loadEYZFlowSeriesEpisodes] found them.
@immutable
final class EYZFlowSeries {
  const EYZFlowSeries({required this.title, required this.episodes});

  /// The series' title in the viewer's language.
  final String title;

  /// In viewing order.
  final List<EYZFlowEpisode> episodes;
}

/// The pages of a series' episodes fetched at most (100 each).
const int _maxPages = 5;

/// The series of the episode [catalogueId] and all its episodes, from the
/// content API of [storefrontId]; null when it is not an episode or cannot be
/// read. With [authorization] (the viewer's token) the episodes carry the
/// viewer's watch progress; a token the storefront does not know (401) is
/// dropped and the list read without it.
Future<EYZFlowSeries?> loadEYZFlowSeriesEpisodes({
  required String storefrontId,
  required String catalogueId,
  String? authorization,
  String? language,
  http.Client? client,
  EYZFlowEndpoints endpoints = const EYZFlowEndpoints(),
}) async {
  final http.Client http0 = client ?? http.Client();
  String? auth = authorization == null || authorization.isEmpty
      ? null
      : authorization;
  final String base =
      '/v1/content/storefront/${Uri.encodeComponent(storefrontId)}';
  final String lang = language == null || language.isEmpty
      ? ''
      : 'lang=${Uri.encodeQueryComponent(language)}';
  Future<Map<String, Object?>?> get(String path) async {
    Future<http.Response> request(String? token) => http0
        .get(
          endpoints.apiUri('$base$path'),
          headers: <String, String>{'Authorization': ?token},
        )
        .timeout(const Duration(seconds: 15));
    http.Response res = await request(auth);
    if (res.statusCode == 401 && auth != null) {
      auth = null;
      res = await request(null);
    }
    if (res.statusCode < 200 || res.statusCode >= 300) return null;
    return _map(jsonDecode(utf8.decode(res.bodyBytes)));
  }

  try {
    final Map<String, Object?>? detail = await get(
      '/catalogues/${Uri.encodeComponent(catalogueId)}'
      '${lang.isEmpty ? '' : '?$lang'}',
    );
    final Map<String, Object?>? series = _map(
      _map(detail?['series_context'])?['series'],
    );
    final String? seriesId = _string(series?['id']);
    if (detail == null ||
        _int(detail['content_type']) != 3 ||
        seriesId == null) {
      return null;
    }
    final String rawTitle = _string(series!['title']) ?? '';
    final String title =
        _string(
          _maps(series['localizations'])
              .where((l) => _languageMatches(l['language_code'], language))
              .firstOrNull?['title'],
        ) ??
        rawTitle;
    final List<Map<String, Object?>> items = <Map<String, Object?>>[];
    for (int page = 1; page <= _maxPages; page++) {
      final String query = <String>[
        'content_type=3',
        'limit=100',
        'page=$page',
        if (lang.isNotEmpty) lang,
      ].join('&');
      final Map<String, Object?>? res = await get(
        '/catalogues/${Uri.encodeComponent(seriesId)}/hierarchy?$query',
      );
      final Object? pageItems = res?['items'];
      if (pageItems is! List) break;
      items.addAll(_maps(pageItems));
      if (pageItems.isEmpty || items.length >= (_int(res!['total']) ?? 0)) {
        break;
      }
    }
    final List<EYZFlowEpisode> episodes = <EYZFlowEpisode>[
      for (final Map<String, Object?> item in items)
        ?episodeFromApi(item, language: language, seriesTitle: rawTitle),
    ];
    if (episodes.isEmpty) return null;
    return EYZFlowSeries(title: title, episodes: sortEpisodes(episodes));
  } on Object catch (error) {
    debugPrint('[eyzflow-episodes] could not read the series: $error');
    return null;
  } finally {
    if (client == null) http0.close();
  }
}

/// The episode controls' texts in [language] (en, de, fr, nl), else the
/// player's language.
EYZFlowStreamingLocalizations episodeLabels(String? language) =>
    lookupEYZFlowStreamingLocalizations(
      Locale(eyzflowPlayerLanguageFor(language)),
    );

/// The title to show for an episode: its own, else "Episode 3".
String episodeDisplayTitle(
  EYZFlowEpisode episode,
  EYZFlowStreamingLocalizations labels,
) {
  if (episode.title.isNotEmpty) return episode.title;
  final int? n = episode.episode;
  return n == null ? '' : labels.episodesEpisode(n);
}

/// The viewer's progress through [episode], 0 to 1.
double episodeProgress(EYZFlowEpisode episode) {
  if (episode.completed) return 1;
  final Duration? duration = episode.duration;
  final double? at = episode.progressSeconds;
  if (duration == null || duration == Duration.zero || at == null) return 0;
  return (at / (duration.inMilliseconds / 1000)).clamp(0, 1).toDouble();
}
