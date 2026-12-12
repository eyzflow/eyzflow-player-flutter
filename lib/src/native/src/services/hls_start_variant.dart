import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

/// `startBitrate` as the players use it: a positive, finite number of bits
/// per second, rounded; null when missing or not usable.
int? validStartBitrate(num? value) {
  if (value == null || !value.isFinite || value < 1) return null;
  return value.round();
}

/// The ad bitrate IMA should pick for [startBitrate] (bits per second), in
/// kbit/s (`AdsRenderingSettings.bitrate`), or null to leave the choice to
/// IMA. IMA plays the ad's media file at or below it, or the closest one when
/// none is, so ads start at the same quality as the content (EYF-1003).
int? imaAdBitrateKbps(num? startBitrate) {
  final int? bitrate = validStartBitrate(startBitrate);
  if (bitrate == null) return null;
  final int kbps = (bitrate / 1000).round();
  return kbps < 1 ? 1 : kbps;
}

/// Where AVPlayer starts a stream for a `startBitrate` (EYF-1003), as the
/// iOS player 0.12.0 works it out.
///
/// AVPlayer has no starting bitrate: with `startsOnFirstEligibleVariant` it
/// starts on the first variant of the master playlist, and EYZFlow's master
/// playlists list the lowest quality first. So the variant to start on is
/// moved to the top: the highest one at or below `startBitrate`, or the
/// lowest when all are above it. Quality still adapts after the start.
@immutable
final class HlsStartVariant {
  const HlsStartVariant({required this.bandwidth, this.playlist});

  /// The `BANDWIDTH` of the variant playback starts on.
  final int bandwidth;

  /// The master playlist with that variant first and every URI absolute (it
  /// is served from another URL); null when it already comes first, so the
  /// original playlist plays as it is.
  final String? playlist;

  @override
  bool operator ==(Object other) =>
      other is HlsStartVariant &&
      other.bandwidth == bandwidth &&
      other.playlist == playlist;

  @override
  int get hashCode => Object.hash(bandwidth, playlist);
}

/// `keepStartQuality`'s floor: qualities below half of the start one are
/// left out of the start playlist.
const double startQualityFloor = 0.5;

/// How long a floored start may wait for data before the full playlist
/// takes over.
const Duration startFloorPatience = Duration(seconds: 3);

/// The start variant for [startBitrate] in [master], loaded from [url]; null
/// when the playlist has no variants. With [maxHeight], variants taller than
/// it (by `RESOLUTION`) are left out of the choice, unless none is that low.
///
/// With [floor] (a share of the start variant's `BANDWIDTH`, e.g. 0.5),
/// variants below it are left out of the playlist: AVPlayer drops from the
/// first variant after its first, latency-bound reading, and without them it
/// cannot start lower. It cannot go lower for the rest of playback either.
HlsStartVariant? hlsStartVariant(
  String master, {
  required Uri url,
  required int startBitrate,
  int? maxHeight,
  double? floor,
}) {
  final List<String> lines = master.split('\n').map((line) {
    return line.endsWith('\r') ? line.substring(0, line.length - 1) : line;
  }).toList();

  // Each variant: its #EXT-X-STREAM-INF line up to and with its URI line.
  final List<({int first, int last, int bandwidth, int? height})> variants = [];
  var index = 0;
  while (index < lines.length) {
    final String line = lines[index];
    if (!line.startsWith('#EXT-X-STREAM-INF:')) {
      index++;
      continue;
    }
    var uriIndex = index + 1;
    while (uriIndex < lines.length &&
        (lines[uriIndex].isEmpty || lines[uriIndex].startsWith('#'))) {
      uriIndex++;
    }
    final int? bandwidth = int.tryParse(hlsAttribute('BANDWIDTH', line) ?? '');
    final String? resolution = hlsAttribute('RESOLUTION', line);
    final int? height = resolution == null
        ? null
        : int.tryParse(resolution.split('x').last);
    if (uriIndex < lines.length && bandwidth != null) {
      variants.add((
        first: index,
        last: uriIndex,
        bandwidth: bandwidth,
        height: height,
      ));
    }
    index = uriIndex + 1;
  }
  if (variants.isEmpty) return null;

  bool fits(int i) {
    final int? height = variants[i].height;
    return maxHeight == null || height == null || height <= maxHeight;
  }

  final bool anyFits =
      maxHeight == null || variants.indexed.any((v) => fits(v.$1));
  int? chosen;
  for (var i = 0; i < variants.length; i++) {
    final int b = variants[i].bandwidth;
    if ((!anyFits || fits(i)) &&
        b <= startBitrate &&
        (chosen == null || b > variants[chosen].bandwidth)) {
      chosen = i;
    }
  }
  if (chosen == null) {
    for (var i = 0; i < variants.length; i++) {
      if ((!anyFits || fits(i)) &&
          (chosen == null ||
              variants[i].bandwidth < variants[chosen].bandwidth)) {
        chosen = i;
      }
    }
  }
  final int pick = chosen!;
  final int bandwidth = variants[pick].bandwidth;
  final List<int> dropped = floor == null
      ? const <int>[]
      : [
          for (var i = 0; i < variants.length; i++)
            if (variants[i].bandwidth < bandwidth * floor) i,
        ];
  if (pick == 0 && dropped.isEmpty) {
    return HlsStartVariant(bandwidth: bandwidth);
  }

  // Absolute URIs: the playlist is served from another URL than [url].
  for (var i = 0; i < lines.length; i++) {
    final String line = lines[i];
    if (line.isEmpty) continue;
    lines[i] = line.startsWith('#')
        ? _absolutizingUriAttribute(line, url)
        : url.resolve(line).toString();
  }

  final List<String> moved = lines.sublist(
    variants[pick].first,
    variants[pick].last + 1,
  );
  // Later ranges first, so the earlier ones keep their place.
  for (final int i in [
    pick,
    ...dropped,
  ]..sort((a, b) => variants[b].first.compareTo(variants[a].first))) {
    lines.removeRange(variants[i].first, variants[i].last + 1);
  }
  lines.insertAll(variants[0].first, moved);
  return HlsStartVariant(bandwidth: bandwidth, playlist: lines.join('\n'));
}

/// An attribute's value in an HLS tag line (quotes removed), e.g.
/// `BANDWIDTH` in `#EXT-X-STREAM-INF:BANDWIDTH=800000,…`. Commas inside
/// quotes don't split, and `AVERAGE-BANDWIDTH` is not `BANDWIDTH`.
@visibleForTesting
String? hlsAttribute(String name, String line) {
  final int colon = line.indexOf(':');
  if (colon < 0) return null;
  final List<String> attributes = [];
  var start = colon + 1;
  var quoted = false;
  for (var i = start; i < line.length; i++) {
    final String c = line[i];
    if (c == '"') quoted = !quoted;
    if (c == ',' && !quoted) {
      attributes.add(line.substring(start, i));
      start = i + 1;
    }
  }
  attributes.add(line.substring(start));
  for (final String attribute in attributes) {
    final int eq = attribute.indexOf('=');
    if (eq < 0 || attribute.substring(0, eq).trim() != name) continue;
    var value = attribute.substring(eq + 1).trim();
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
      value = value.substring(1, value.length - 1);
    }
    return value;
  }
  return null;
}

/// [line] with its `URI="…"` attribute made absolute against [base].
String _absolutizingUriAttribute(String line, Uri base) {
  const String key = 'URI="';
  final int start = line.indexOf(key);
  if (start < 0) return line;
  final int valueStart = start + key.length;
  final int end = line.indexOf('"', valueStart);
  if (end < 0) return line;
  final String value = line.substring(valueStart, end);
  final Uri? parsed = Uri.tryParse(value);
  if (parsed == null || parsed.hasScheme) return line;
  return line.replaceRange(valueStart, end, base.resolveUri(parsed).toString());
}

/// Loads the master playlist at [master] and works out its start variant
/// for [startBitrate]; null when it can't be loaded in time or has no
/// variants, and then playback starts as AVPlayer would.
Future<HlsStartVariant?> loadHlsStartVariant(
  Uri master, {
  required int startBitrate,
  int? maxHeight,
  double? floor,
  http.Client? client,
  Duration timeout = const Duration(seconds: 3),
}) async {
  final http.Client http0 = client ?? http.Client();
  try {
    final http.Response response = await http0.get(master).timeout(timeout);
    if (response.statusCode != 200) return null;
    return hlsStartVariant(
      utf8.decode(response.bodyBytes, allowMalformed: true),
      url: master,
      startBitrate: startBitrate,
      maxHeight: maxHeight,
      floor: floor,
    );
  } on Object {
    return null;
  } finally {
    if (client == null) http0.close();
  }
}
