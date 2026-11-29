import 'dart:convert';

import 'package:eyzflow_player/eyzflow_player.dart';
import 'package:eyzflow_player/src/episodes/episodes.dart'
    show episodesBySeason, episodeNeighbours, episodeProgress;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

EYZFlowEpisode ep(
  int? season,
  int? episode, {
  String? catalogueId,
  String title = '',
  double? progressSeconds,
  bool completed = false,
  Duration? duration,
  List<EYZFlowSeasonRecap> seasonRecaps = const <EYZFlowSeasonRecap>[],
}) => EYZFlowEpisode(
  catalogueId: catalogueId ?? 'c-$season-$episode',
  streamId: 's-$season-$episode',
  season: season,
  episode: episode,
  title: title,
  progressSeconds: progressSeconds,
  completed: completed,
  duration: duration,
  seasonRecaps: seasonRecaps,
);

void main() {
  group('episode order and neighbours', () {
    final List<EYZFlowEpisode> list = <EYZFlowEpisode>[
      ep(2, 1),
      ep(1, 2),
      ep(1, 1),
      ep(null, null, catalogueId: 'extra'),
      ep(1, 3),
    ];

    test('sorts by season, then episode, unnumbered last', () {
      expect(sortEpisodes(list).map((e) => e.catalogueId), <String>[
        'c-1-1',
        'c-1-2',
        'c-1-3',
        'c-2-1',
        'extra',
      ]);
    });

    test('finds the episode before and after, across seasons, by catalogue '
        'entry or else by stream', () {
      final byCatalogue = episodeNeighbours(
        list,
        catalogueId: 'c-1-3',
        streamId: 'x',
      );
      expect(byCatalogue.current?.catalogueId, 'c-1-3');
      expect(byCatalogue.previous?.catalogueId, 'c-1-2');
      expect(byCatalogue.next?.catalogueId, 'c-2-1');

      final first = episodeNeighbours(list, streamId: 's-1-1');
      expect(first.previous, isNull);
      expect(first.next?.catalogueId, 'c-1-2');

      final last = episodeNeighbours(list, catalogueId: 'extra', streamId: '');
      expect(last.previous?.catalogueId, 'c-2-1');
      expect(last.next, isNull);

      final film = episodeNeighbours(
        list,
        catalogueId: 'film',
        streamId: 'film',
      );
      expect(film.current, isNull);
      expect(film.previous, isNull);
      expect(film.next, isNull);
    });

    test('groups by season', () {
      expect(
        episodesBySeason(
          list,
        ).map((s) => (s.season, s.episodes.length)).toList(),
        <(int?, int)>[(1, 3), (2, 1), (null, 1)],
      );
    });

    test('names episodes S1 E3', () {
      expect(episodeBadge(ep(1, 3)), 'S1 E3');
      expect(episodeBadge(ep(null, 3)), 'E3');
      expect(episodeBadge(ep(null, null)), '');
    });

    test('shows "Episode 3" for an episode without its own title', () {
      expect(episodeDisplayTitle(ep(1, 3), episodeLabels('en')), 'Episode 3');
      expect(episodeDisplayTitle(ep(1, 3), episodeLabels('de')), 'Folge 3');
      expect(
        episodeDisplayTitle(ep(1, 3, title: 'Die Probe'), episodeLabels('de')),
        'Die Probe',
      );
      expect(episodeDisplayTitle(ep(null, null), episodeLabels('en')), '');
    });

    test('measures the viewer\'s progress', () {
      const Duration length = Duration(minutes: 10);
      expect(episodeProgress(ep(1, 1, duration: length)), 0);
      expect(
        episodeProgress(ep(1, 1, duration: length, progressSeconds: 150)),
        0.25,
      );
      expect(episodeProgress(ep(1, 1, completed: true)), 1);
    });
  });

  group('the play rule: where a picked episode starts', () {
    const Duration length = Duration(seconds: 1700);

    test('from where the viewer stopped', () {
      expect(
        episodeStartTime(ep(1, 1, progressSeconds: 600, duration: length)),
        600,
      );
    });

    test('from the start when finished, barely started, at the very end or '
        'never started', () {
      expect(
        episodeStartTime(ep(1, 1, progressSeconds: 600, completed: true)),
        isNull,
      );
      expect(episodeStartTime(ep(1, 1, progressSeconds: 5)), isNull);
      expect(
        episodeStartTime(ep(1, 1, progressSeconds: 1690, duration: length)),
        isNull,
      );
      expect(episodeStartTime(ep(1, 1)), isNull);
    });

    test('picks the season recap in the wanted language, else the first', () {
      final EYZFlowEpisode episode = ep(
        1,
        2,
        seasonRecaps: <EYZFlowSeasonRecap>[
          EYZFlowSeasonRecap(language: 'de', url: Uri.parse('https://c/de')),
          EYZFlowSeasonRecap(language: 'en', url: Uri.parse('https://c/en')),
        ],
      );
      expect(
        episodeSeasonRecap(episode, <String?>[null, 'en-GB']).toString(),
        'https://c/en',
      );
      expect(
        episodeSeasonRecap(episode, <String?>['fr']).toString(),
        'https://c/de',
      );
      expect(episodeSeasonRecap(ep(1, 1), <String?>['de']), isNull);
    });
  });

  group('episode titles', () {
    test('lose the series title and the S01E03 code', () {
      expect(
        cleanEpisodeTitle(
          'Ballroom, danser pour exister - S01E03',
          'Ballroom, danser pour exister',
        ),
        '',
      );
      expect(cleanEpisodeTitle('Ballroom - S01E03 '), 'Ballroom');
      expect(cleanEpisodeTitle('Die Probe', 'Ballroom'), 'Die Probe');
      expect(cleanEpisodeTitle('Show: The Pilot', 'Show'), 'The Pilot');
      expect(cleanEpisodeTitle('Show S2E10', 'Show'), '');
    });
  });

  group('episodes from the content API', () {
    test('maps a hierarchy item: full film stream, localized text, picture, '
        'minutes, progress, season recaps', () {
      final EYZFlowEpisode? episode = episodeFromApi(
        <String, Object?>{
          'id': 'cat-3',
          'title': 'Ballroom - S01E03',
          'season_number': 1,
          'episode_number': 3,
          'runtime': 28,
          'localizations': <Object?>[
            <String, Object?>{
              'language_code': 'en',
              'title': '',
              'pitch': 'English pitch',
            },
            <String, Object?>{
              'language_code': 'de',
              'title': '',
              'overview': '',
              'pitch': 'Familie und Geschäft',
            },
          ],
          'artworks': <Object?>[
            <String, Object?>{'thumb_url': 'https://static.example/t.webp'},
          ],
          'offers': <Object?>[
            <String, Object?>{
              'id': 'offer-old',
              'availability': 'licence_ended',
              'full_film': <String, Object?>{'id': 'stream-old'},
            },
            <String, Object?>{
              'id': 'offer-3',
              'availability': 'available',
              'full_film': <String, Object?>{
                'id': 'stream-3',
                'season_recaps': <Object?>[
                  <String, Object?>{
                    'language': 'de',
                    'url': 'https://cdn/p.vtt',
                  },
                  <String, Object?>{'language': 'en'},
                ],
              },
            },
          ],
          'watch_progress': <String, Object?>{
            'progress_seconds': 300,
            'completed': false,
          },
        },
        language: 'de',
        seriesTitle: 'Ballroom',
      );
      expect(
        episode,
        EYZFlowEpisode(
          catalogueId: 'cat-3',
          streamId: 'stream-3',
          offerId: 'offer-3',
          season: 1,
          episode: 3,
          description: 'Familie und Geschäft',
          image: Uri.parse('https://static.example/t.webp'),
          duration: const Duration(minutes: 28),
          progressSeconds: 300,
          seasonRecaps: <EYZFlowSeasonRecap>[
            EYZFlowSeasonRecap(
              language: 'de',
              url: Uri.parse('https://cdn/p.vtt'),
            ),
          ],
        ),
      );
    });

    test('skips an episode without a full film', () {
      expect(
        episodeFromApi(<String, Object?>{
          'id': 'x',
          'offers': <Object?>[
            <String, Object?>{'id': 'o', 'full_film': null},
          ],
        }),
        isNull,
      );
    });
  });

  group('loadEYZFlowSeriesEpisodes', () {
    test('reads the series from the episode, then its episodes, and retries '
        'without an unknown token', () async {
      final List<(String, String?)> calls = <(String, String?)>[];
      final MockClient client = MockClient((http.Request request) async {
        final String? auth = request.headers['Authorization'];
        calls.add((request.url.toString(), auth));
        if (auth != null) return http.Response('{}', 401);
        if (request.url.path.endsWith('/hierarchy')) {
          return http.Response(
            jsonEncode(<String, Object?>{
              'total': 2,
              'items': <Object?>[
                <String, Object?>{
                  'id': 'e2',
                  'title': 'Show - S01E02',
                  'season_number': 1,
                  'episode_number': 2,
                  'offers': <Object?>[
                    <String, Object?>{
                      'id': 'o2',
                      'full_film': <String, Object?>{'id': 's2'},
                    },
                  ],
                },
                <String, Object?>{
                  'id': 'e1',
                  'title': 'Show - S01E01',
                  'season_number': 1,
                  'episode_number': 1,
                  'offers': <Object?>[
                    <String, Object?>{
                      'id': 'o1',
                      'full_film': <String, Object?>{'id': 's1'},
                    },
                  ],
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode(<String, Object?>{
            'content_type': 3,
            'series_context': <String, Object?>{
              'series': <String, Object?>{
                'id': 'series-1',
                'title': 'Show',
                'localizations': <Object?>[
                  <String, Object?>{'language_code': 'de', 'title': 'Die Show'},
                ],
              },
            },
          }),
          200,
        );
      });
      final EYZFlowSeries? found = await loadEYZFlowSeriesEpisodes(
        storefrontId: 'sf',
        catalogueId: 'e2',
        authorization: 'token',
        language: 'de',
        client: client,
        endpoints: const EYZFlowEndpoints(api: 'https://api.test'),
      );
      expect(found?.title, 'Die Show');
      expect(found?.episodes.map((e) => e.catalogueId), <String>['e1', 'e2']);
      expect(found?.episodes.first.title, '');
      expect(calls.first, (
        'https://api.test/v1/content/storefront/sf/catalogues/e2?lang=de',
        'token',
      ));
      expect(calls.skip(1).every((c) => c.$2 == null), isTrue);
      expect(
        calls.map((c) => c.$1),
        contains(
          'https://api.test/v1/content/storefront/sf/catalogues/series-1/'
          'hierarchy?content_type=3&limit=100&page=1&lang=de',
        ),
      );
    });

    test('is null for a film, and for a failure', () async {
      final MockClient film = MockClient(
        (_) async => http.Response(
          jsonEncode(<String, Object?>{
            'content_type': 0,
            'series_context': null,
          }),
          200,
        ),
      );
      expect(
        await loadEYZFlowSeriesEpisodes(
          storefrontId: 'sf',
          catalogueId: 'film',
          client: film,
        ),
        isNull,
      );
      final MockClient down = MockClient(
        (_) async => http.Response('nope', 500),
      );
      expect(
        await loadEYZFlowSeriesEpisodes(
          storefrontId: 'sf',
          catalogueId: 'e1',
          client: down,
        ),
        isNull,
      );
    });
  });
}
