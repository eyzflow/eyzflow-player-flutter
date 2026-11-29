import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart' show Locale;
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

import '../l10n/generated/eyzflow_streaming_localizations.dart';
import '../l10n/language_names.dart';
import '../l10n/player_language.dart';

/// Recaps: a slideshow (image, title, text per slide) that catches the viewer
/// up on the film so far. A stream publishes `{streamId}/recaps/index.json` on
/// the stream CDN, listing one WebVTT file per language. The VTT is read here
/// and never given to the player as a text track, or it would show as
/// subtitles.
///
/// A cue's times are the slideshow's own clock. Its first line is the image
/// path relative to the VTT, optionally with `#t=<seconds>`: the film moment
/// the slide is about, and `&p=<1-3>`: how much it matters (3 = a turning
/// point). The second line is the slide title, the rest its text.

/// Where stream files are served from (the same CDN as the HLS manifest).
final Uri eyzflowStreamCdn = Uri.parse('https://stream.eyzflow.com');

/// One entry of `recaps/index.json`. [url] is relative to the index.
@immutable
final class RecapIndexEntry {
  const RecapIndexEntry({
    required this.language,
    required this.url,
    this.title,
    this.slides,
    this.duration,
  });

  final String language;
  final String url;
  final String? title;
  final int? slides;
  final double? duration;
}

/// `recaps/index.json`: the film's own recaps, and `previously` (the season
/// recaps of the episodes before), one per language each.
@immutable
final class RecapIndex {
  const RecapIndex({required this.recaps, this.previously = const []});

  final List<RecapIndexEntry> recaps;
  final List<RecapIndexEntry> previously;

  /// The index, or null for anything but `version: 1` with a `recaps` list.
  static RecapIndex? parse(String? text) {
    if (text == null || text.isEmpty) return null;
    try {
      final Object? json = jsonDecode(text);
      if (json is! Map || json['version'] != 1 || json['recaps'] is! List) {
        return null;
      }
      return RecapIndex(
        recaps: _entries(json['recaps']),
        previously: _entries(json['previously']),
      );
    } on FormatException {
      return null;
    }
  }

  static List<RecapIndexEntry> _entries(Object? list) => <RecapIndexEntry>[
    if (list is List)
      for (final Object? e in list)
        if (e is Map && e['url'] is String && (e['url'] as String).isNotEmpty)
          RecapIndexEntry(
            language: e['language'] is String ? e['language'] as String : '',
            url: e['url'] as String,
            title: e['title'] is String ? e['title'] as String : null,
            slides: e['slides'] is num ? (e['slides'] as num).toInt() : null,
            duration: e['duration'] is num
                ? (e['duration'] as num).toDouble()
                : null,
          ),
  ];
}

/// One slide of a recap.
@immutable
final class RecapSlide {
  const RecapSlide({
    required this.start,
    required this.end,
    required this.image,
    required this.at,
    required this.ownMoment,
    required this.priority,
    required this.title,
    required this.body,
    this.imageUrl,
    this.stream,
  });

  /// Seconds on the slideshow clock.
  final double start;
  final double end;

  /// The image path as written in the VTT, without `#t`.
  final String image;

  /// [image] resolved against the VTT's URL; null in a parsed document that
  /// was not resolved yet ([resolveRecap]).
  final Uri? imageUrl;

  /// The film moment the slide is about, in seconds. A slide without `#t`
  /// takes the previous slide's (the first one 0).
  final double at;

  /// Whether [at] is the slide's own (`#t` in the file): only then can its
  /// moment be played.
  final bool ownMoment;

  /// How much the slide matters, 1–3 (3 = a turning point); null when the
  /// file gives none.
  final int? priority;
  final String title;
  final String body;

  /// The stream [at] is a moment of, when it is another one (`&s=`): a season
  /// recap's slide names its episode. Null for the recap's own stream, and
  /// for a slide without a moment of its own.
  final String? stream;

  /// How long the slide shows: its cue's length, else
  /// [recapFallbackSlideSeconds].
  double get seconds => end > start ? end - start : recapFallbackSlideSeconds;

  RecapSlide _withImageUrl(Uri url) => RecapSlide(
    start: start,
    end: end,
    image: image,
    imageUrl: url,
    at: at,
    ownMoment: ownMoment,
    priority: priority,
    title: title,
    body: body,
    stream: stream,
  );

  @override
  bool operator ==(Object other) =>
      other is RecapSlide &&
      other.start == start &&
      other.end == end &&
      other.image == image &&
      other.imageUrl == imageUrl &&
      other.at == at &&
      other.ownMoment == ownMoment &&
      other.priority == priority &&
      other.title == title &&
      other.body == body &&
      other.stream == stream;

  @override
  int get hashCode => Object.hash(
    start,
    end,
    image,
    imageUrl,
    at,
    ownMoment,
    priority,
    title,
    body,
    stream,
  );

  @override
  String toString() =>
      'RecapSlide($start-$end, $image, at: $at${ownMoment ? '' : ' (inherited)'}, p: $priority${stream == null ? '' : ', s: $stream'}, $title)';
}

/// Seconds a slide shows when its cue has no usable length.
const double recapFallbackSlideSeconds = 7;

/// A recap VTT as read: its header and slides.
@immutable
final class RecapDocument {
  const RecapDocument({this.language, this.title, this.slides = const []});

  /// From the NOTE header (`language:`), if any.
  final String? language;

  /// From the NOTE header (`title:`), if any.
  final String? title;
  final List<RecapSlide> slides;
}

/// A recap ready to show: its slides with absolute image URLs.
@immutable
final class EYZFlowRecap {
  const EYZFlowRecap({
    required this.url,
    required this.slides,
    this.language,
    this.title,
  });

  final String? language;
  final String? title;

  /// The VTT it was read from.
  final Uri url;
  final List<RecapSlide> slides;
}

/// Where a stream's recaps are listed.
Uri recapIndexUrl(String streamId, {Uri? cdn}) {
  final Uri base = cdn ?? eyzflowStreamCdn;
  final String root = base.toString().replaceAll(RegExp(r'/+$'), '');
  return Uri.parse('$root/${Uri.encodeComponent(streamId)}/recaps/index.json');
}

final RegExp _timestamp = RegExp(
  r'^(?:(\d+):)?(\d{1,2}):(\d{1,2})(?:[.,](\d{1,3}))?$',
);

/// "01:02:03.500", "02:03.500" or "02:03" as seconds; NaN when it is no
/// timestamp.
double parseRecapTimestamp(String value) {
  final RegExpMatch? m = _timestamp.firstMatch(value.trim());
  if (m == null) return double.nan;
  final String? ms = m.group(4);
  return int.parse(m.group(1) ?? '0') * 3600 +
      int.parse(m.group(2)!) * 60 +
      int.parse(m.group(3)!) +
      (ms == null ? 0 : int.parse(ms.padRight(3, '0')) / 1000);
}

/// The image path, its `#t` film time, its `&p` priority and its `&s` stream
/// (each null without one). `#t=754` and `#t=754,760` both give 754; `p`
/// counts only as 1, 2 or 3; `s` only as a stream id (a UUID, lower-cased).
({String image, double? at, int? priority, String? stream}) splitRecapImageRef(
  String ref,
) {
  final int hash = ref.indexOf('#');
  if (hash < 0) return (image: ref, at: null, priority: null, stream: null);
  final String image = ref.substring(0, hash);
  final String fragment = ref.substring(hash + 1);
  final RegExpMatch? p = RegExp(
    r'(?:^|&)p=([1-3])(?:&|$)',
  ).firstMatch(fragment);
  final int? priority = p == null ? null : int.parse(p.group(1)!);
  final RegExpMatch? s = RegExp(
    r'(?:^|&)s=([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})(?:&|$)',
    caseSensitive: false,
  ).firstMatch(fragment);
  final String? stream = s?.group(1)!.toLowerCase();
  final RegExpMatch? t = RegExp(
    r'(?:^|&)t=(?:npt:)?([^,&]+)',
  ).firstMatch(fragment);
  if (t == null) {
    return (image: image, at: null, priority: priority, stream: stream);
  }
  final String raw = t.group(1)!;
  final double at = raw.contains(':')
      ? parseRecapTimestamp(raw)
      : (double.tryParse(raw) ?? double.nan);
  return (
    image: image,
    at: at.isFinite && at >= 0 ? at : null,
    priority: priority,
    stream: stream,
  );
}

/// Reads a recap VTT. Lenient about what WebVTT allows (BOM, CRLF, cue ids or
/// none, cue settings, `mm:ss.mmm`); cues without an image line are skipped.
/// Anything that is not WebVTT gives no slides.
RecapDocument parseRecapVtt(String text) {
  final List<String> blocks = text
      .replaceFirst(RegExp('^﻿'), '')
      .replaceAll(RegExp(r'\r\n?'), '\n')
      .split(RegExp(r'\n(?:[ \t]*\n)+'))
      .map((String b) => b.replaceFirst(RegExp(r'^\n+'), ''))
      .toList();
  if (blocks.isEmpty || !RegExp(r'^WEBVTT(?:[ \t\n]|$)').hasMatch(blocks[0])) {
    return const RecapDocument();
  }
  String? language;
  String? title;
  final List<RecapSlide> slides = <RecapSlide>[];
  double lastAt = 0;
  for (final String block in blocks.skip(1)) {
    final List<String> lines = block.split('\n');
    if (lines.isEmpty || lines[0].trim().isEmpty) continue;

    if (RegExp(r'^NOTE(?:[ \t]|$)').hasMatch(lines[0])) {
      // The header: `key: value` lines, on the NOTE line itself or below it.
      for (final String line in <String>[
        lines[0].replaceFirst(RegExp(r'^NOTE[ \t]*'), ''),
        ...lines.skip(1),
      ]) {
        final RegExpMatch? kv = RegExp(
          r'^([a-z_-]+)\s*:\s*(.*)$',
          caseSensitive: false,
        ).firstMatch(line.trim());
        if (kv == null) continue;
        final String key = kv.group(1)!.toLowerCase();
        final String value = kv.group(2)!.trim();
        if (value.isEmpty) continue;
        if (key == 'language') language ??= value;
        if (key == 'title') title ??= value;
      }
      continue;
    }
    if (RegExp(r'^(?:STYLE|REGION)(?:[ \t]|$)').hasMatch(lines[0])) continue;

    final int timing = lines.indexWhere((String l) => l.contains('-->'));
    if (timing < 0 || timing > 1) continue;
    final List<String> parts = lines[timing].split('-->');
    final double start = parseRecapTimestamp(parts[0]);
    final double end = parseRecapTimestamp(
      parts[1].trim().split(RegExp(r'[ \t]+')).first,
    );
    if (!start.isFinite || !end.isFinite || end <= start) continue;

    final List<String> payload = lines
        .skip(timing + 1)
        .map((String l) => l.trim())
        .toList();
    if (payload.isEmpty || payload[0].isEmpty) continue;
    final ref = splitRecapImageRef(payload[0]);
    if (ref.image.isEmpty) continue;
    final double? at = ref.at;
    if (at != null) lastAt = at;
    slides.add(
      RecapSlide(
        start: start,
        end: end,
        image: ref.image,
        at: at ?? lastAt,
        ownMoment: at != null,
        priority: ref.priority,
        title: payload.length > 1 ? payload[1] : '',
        body: payload.skip(2).where((String l) => l.isNotEmpty).join('\n'),
        // No moment of its own: no stream either (it would play the slide
        // before's moment in another episode).
        stream: at != null ? ref.stream : null,
      ),
    );
  }
  // A stable sort, as the web player's.
  final List<(int, RecapSlide)> indexed =
      <(int, RecapSlide)>[
        for (int i = 0; i < slides.length; i++) (i, slides[i]),
      ]..sort((a, b) {
        final int byStart = a.$2.start.compareTo(b.$2.start);
        return byStart != 0 ? byStart : a.$1.compareTo(b.$1);
      });
  return RecapDocument(
    language: language,
    title: title,
    slides: <RecapSlide>[for (final (_, s) in indexed) s],
  );
}

/// The entry to show: the first wanted language the list has, else the first
/// entry.
RecapIndexEntry? pickRecapEntry(
  List<RecapIndexEntry> entries,
  Iterable<String?> wanted,
) {
  for (final String? language in wanted) {
    if (language == null || language.trim().isEmpty) continue;
    for (final RecapIndexEntry entry in entries) {
      if (_matchesLanguage(entry.language, language)) return entry;
    }
  }
  return entries.isEmpty ? null : entries.first;
}

bool _matchesLanguage(String entry, String wanted) {
  final String e = entry.trim().toLowerCase();
  if (e.isEmpty || e == 'und') return false;
  return EYZFlowLanguageNames.sameBaseLanguage(e, wanted.trim());
}

/// Resolves the document's image paths against the VTT's URL.
EYZFlowRecap resolveRecap(
  RecapDocument doc,
  Uri vttUrl, {
  RecapIndexEntry? entry,
}) {
  final String? entryTitle = entry?.title;
  return EYZFlowRecap(
    language: doc.language ?? entry?.language,
    title: entryTitle != null && entryTitle.isNotEmpty ? entryTitle : doc.title,
    url: vttUrl,
    slides: <RecapSlide>[
      for (final RecapSlide s in doc.slides)
        s._withImageUrl(vttUrl.resolve(s.image)),
    ],
  );
}

/// From this film position on the recap has something to show: the first
/// slide's moment. Null without slides.
double? recapAvailableFrom(EYZFlowRecap? recap) {
  if (recap == null || recap.slides.isEmpty) return null;
  return recap.slides.map((RecapSlide s) => s.at).reduce(math.min);
}

/// The slides the viewer has already seen the moment of: [RecapSlide.at] at
/// or before [position] (seconds). No spoilers.
List<RecapSlide> recapSlidesUpTo(List<RecapSlide> slides, double position) =>
    <RecapSlide>[
      for (final RecapSlide s in slides)
        if (s.at <= position + 0.5) s,
    ];

/// The most slides a recap shows at once; a longer one is condensed.
const int recapMaxShown = 12;

/// Every slide from this many seconds before the position stays when a recap
/// is condensed.
const double recapRecentSeconds = 15 * 60;

/// The slides to show at [position] (seconds): those up to it, and when there
/// are more than [max], [max] of them. Every slide from the last 15 minutes
/// stays (only the latest [max] if even those are more); the rest of the room
/// goes to the earlier slides that matter most (priority, missing counts as
/// 1), the later one winning a tie. They show in film order.
List<RecapSlide> condenseRecapSlides(
  List<RecapSlide> slides,
  double position, {
  int max = recapMaxShown,
  double recentSeconds = recapRecentSeconds,
}) {
  final List<RecapSlide> shown = recapSlidesUpTo(slides, position);
  if (shown.length <= max) return shown;
  final List<(int, RecapSlide)> indexed = <(int, RecapSlide)>[
    for (int i = 0; i < shown.length; i++) (i, shown[i]),
  ];
  final double from = position - recentSeconds;
  final List<(int, RecapSlide)> recent = <(int, RecapSlide)>[
    for (final e in indexed)
      if (e.$2.at >= from) e,
  ];
  if (recent.length >= max) {
    return <RecapSlide>[
      for (final e in recent.sublist(recent.length - max)) e.$2,
    ];
  }
  final List<(int, RecapSlide)> earlier =
      <(int, RecapSlide)>[
        for (final e in indexed)
          if (e.$2.at < from) e,
      ]..sort((a, b) {
        final int byPriority = (b.$2.priority ?? 1).compareTo(
          a.$2.priority ?? 1,
        );
        if (byPriority != 0) return byPriority;
        final int byAt = b.$2.at.compareTo(a.$2.at);
        return byAt != 0 ? byAt : b.$1.compareTo(a.$1);
      });
  final List<(int, RecapSlide)> kept = <(int, RecapSlide)>[
    ...earlier.take(max - recent.length),
    ...recent,
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return <RecapSlide>[for (final e in kept) e.$2];
}

/// The languages to look for, best first: the app's own ([preferred], e.g.
/// the viewer's subtitle language, then the audio language), then the
/// device's.
List<String> recapLanguages(
  Iterable<String?> preferred, {
  List<Locale>? deviceLocales,
}) {
  final List<Locale> device =
      deviceLocales ?? PlatformDispatcher.instance.locales;
  return <String>[
    for (final String? l in preferred)
      if (l != null && l.trim().isNotEmpty) l.trim(),
    for (final Locale l in device) l.toLanguageTag(),
  ];
}

/// Reads [url] as text: null on any failure (a non-2xx status, a network
/// error).
Future<String?> _fetchText(http.Client client, Uri url) async {
  try {
    final http.Response response = await client
        .get(url)
        .timeout(const Duration(seconds: 15));
    if (response.statusCode < 200 || response.statusCode >= 300) return null;
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  } on Object {
    return null;
  }
}

/// A stream's recap in the best language, or null.
///
/// Reads `{streamId}/recaps/index.json` on the stream CDN and the VTT it
/// lists in the first of [languages] it has (else its first one). With [url]
/// that VTT is read instead, without the index. With [season] the index's
/// `previously` list (the season recap of the episodes before) is used.
///
/// Every failure (no index, 404, 403, a network error, odd JSON, a VTT
/// without slides) means "no recap" and stays silent.
Future<EYZFlowRecap?> loadEYZFlowRecap({
  required String streamId,
  Uri? url,
  Iterable<String?> languages = const <String?>[],
  bool season = false,
  http.Client? client,
  Uri? cdn,
}) async {
  final http.Client http0 = client ?? http.Client();
  try {
    Uri vttUrl;
    RecapIndexEntry? entry;
    if (url == null) {
      final Uri indexUrl = recapIndexUrl(streamId, cdn: cdn);
      final RecapIndex? index = RecapIndex.parse(
        await _fetchText(http0, indexUrl),
      );
      if (index == null) return null;
      entry = pickRecapEntry(
        season ? index.previously : index.recaps,
        languages,
      );
      if (entry == null) return null;
      vttUrl = indexUrl.resolve(entry.url);
    } else {
      vttUrl = url;
    }
    final String? text = await _fetchText(http0, vttUrl);
    if (text == null) return null;
    final EYZFlowRecap recap = resolveRecap(
      parseRecapVtt(text),
      vttUrl,
      entry: entry,
    );
    return recap.slides.isEmpty ? null : recap;
  } on Object {
    return null;
  } finally {
    if (client == null) http0.close();
  }
}

/// The recap's texts in [language] (en, de, fr, nl; English otherwise), so a
/// German recap never says "Next".
EYZFlowStreamingLocalizations recapLabels(String? language) =>
    lookupEYZFlowStreamingLocalizations(
      Locale(eyzflowPlayerLanguageFor(language)),
    );
