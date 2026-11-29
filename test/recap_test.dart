import 'dart:io';

import 'package:eyzflow_player/eyzflow_player.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String fixture(String path) =>
    File('test/fixtures/recap/$path').readAsStringSync();

RecapSlide slide({
  double start = 0,
  double end = 7,
  String image = '',
  double at = 0,
  bool ownMoment = true,
  int? priority,
  String title = '',
  String body = '',
  String? stream,
}) => RecapSlide(
  start: start,
  end: end,
  image: image,
  at: at,
  ownMoment: ownMoment,
  priority: priority,
  title: title,
  body: body,
  stream: stream,
);

/// A 95-minute film's recap as the backend writes it: 27 slides, one every
/// 210 s, priorities 1–3 (some missing).
String denseRecap() {
  String two(int n) => n.toString().padLeft(2, '0');
  String ts(int s) => '00:${two(s ~/ 60)}:${two(s % 60)}.000';
  final List<String> cues = <String>[
    'WEBVTT',
    '',
    'NOTE',
    'eyzrecap: 1',
    'language: en',
    'title: Dense',
    '',
  ];
  for (int i = 0; i < 27; i++) {
    final int at = (i + 1) * 210;
    final String p = i % 9 == 4
        ? '&p=3'
        : i % 3 == 0
        ? '&p=2'
        : i % 5 == 1
        ? ''
        : '&p=1';
    cues.addAll(<String>[
      '${i + 1}',
      '${ts(i * 6)} --> ${ts(i * 6 + 6)}',
      'images/${(i + 1).toString().padLeft(3, '0')}.jpg#t=$at$p',
      'Slide ${i + 1}',
      'One sentence.',
      '',
    ]);
  }
  return cues.join('\n');
}

List<double> ats(List<RecapSlide> slides) => <double>[
  for (final RecapSlide s in slides) s.at,
];

void main() {
  group('parseRecapVtt', () {
    test('reads the header and every slide of the fixture', () {
      final RecapDocument doc = parseRecapVtt(fixture('r1/recap.de.1.vtt'));
      expect(doc.language, 'de');
      expect(doc.title, 'Kein Sterbenswort');
      expect(doc.slides, hasLength(4));
      expect(
        doc.slides[0],
        slide(
          end: 7,
          image: 'images/001.jpg',
          at: 60,
          title: 'Der See',
          body:
              'Alex und Margot verbringen einen Sommerabend am See, wie jedes Jahr seit ihrer Kindheit.',
        ),
      );
      expect(doc.slides[1].start, 7);
      expect(doc.slides[1].end, 13.5);
      expect(doc.slides[1].at, 120);
      expect(doc.slides[1].title, 'Der Anruf');
      expect(doc.slides[1].body.split('\n'), hasLength(2));
    });

    test("gives a slide without #t the previous slide's moment", () {
      final RecapDocument doc = parseRecapVtt(fixture('r1/recap.de.1.vtt'));
      expect(doc.slides[2].image, 'images/003.jpg');
      expect(doc.slides[2].at, 120);
      expect(doc.slides[2].ownMoment, isFalse);
      expect(doc.slides[3].at, 300);
    });

    test('takes 0 for leading slides without #t', () {
      final RecapDocument doc = parseRecapVtt(
        'WEBVTT\n\n00:00.000 --> 00:05.000\na.jpg\nA\n\n00:05.000 --> 00:09.000\nb.jpg#t=40\nB\n',
      );
      expect(ats(doc.slides), <double>[0, 40]);
    });

    test(
      'tolerates a BOM, CRLF, no cue ids, mm:ss timestamps and cue settings',
      () {
        final RecapDocument doc = parseRecapVtt(
          '﻿WEBVTT\r\n\r\nNOTE language: fr\r\n\r\n00:01.000 --> 00:06.500 line:90%\r\nimg/1.png#t=12.5\r\nTitre\r\nTexte\r\n',
        );
        expect(doc.language, 'fr');
        expect(doc.slides, <RecapSlide>[
          slide(
            start: 1,
            end: 6.5,
            image: 'img/1.png',
            at: 12.5,
            title: 'Titre',
            body: 'Texte',
          ),
        ]);
      },
    );

    test('skips cues without an image line or with bad times, and reads '
        'nothing that is not WebVTT', () {
      expect(
        parseRecapVtt(
          'WEBVTT\n\n1\n00:00.000 --> 00:05.000\n\n2\n00:09.000 --> 00:05.000\nx.jpg\nT\n',
        ).slides,
        isEmpty,
      );
      expect(parseRecapVtt('<html>Not found</html>').slides, isEmpty);
      expect(parseRecapVtt('').slides, isEmpty);
    });

    test("reads the backend's sample package in both languages", () {
      final RecapDocument en = parseRecapVtt(
        fixture('backend-sample/recap.en.vtt'),
      );
      expect(en.language, 'en');
      expect(en.title, 'Sample');
      expect(en.slides, <RecapSlide>[
        slide(
          end: 5,
          image: 'images/001.png',
          at: 754,
          title: 'The call',
          body: 'An email changes everything.',
        ),
        slide(
          start: 5,
          end: 10,
          image: 'images/002.png',
          at: 1312,
          title: 'On the run',
          body: 'The police are after him.',
        ),
      ]);
      final RecapDocument de = parseRecapVtt(
        fixture('backend-sample/recap.de.vtt'),
      );
      expect(de.language, 'de');
      expect(
        de.slides.map((RecapSlide s) => (s.image, s.at)).toList(),
        en.slides.map((RecapSlide s) => (s.image, s.at)).toList(),
      );
    });
  });

  group('helpers', () {
    test('parses timestamps', () {
      expect(parseRecapTimestamp('01:02:03.500'), 3723.5);
      expect(parseRecapTimestamp('02:03.5'), 123.5);
      expect(parseRecapTimestamp('soon').isNaN, isTrue);
    });

    test('splits the image from #t and &p', () {
      expect(splitRecapImageRef('images/001.jpg#t=754'), (
        image: 'images/001.jpg',
        at: 754.0,
        priority: null,
        stream: null,
      ));
      expect(splitRecapImageRef('a.jpg#t=10,20').at, 10);
      expect(splitRecapImageRef('a.jpg#t=00:01:00').at, 60);
      expect(splitRecapImageRef('a.jpg#xywh=0,0,1,1').at, isNull);
      expect(splitRecapImageRef('a.jpg'), (
        image: 'a.jpg',
        at: null,
        priority: null,
        stream: null,
      ));
      expect(splitRecapImageRef('images/007.jpg#t=3367&p=3'), (
        image: 'images/007.jpg',
        at: 3367.0,
        priority: 3,
        stream: null,
      ));
      expect(splitRecapImageRef('a.jpg#p=2&t=10'), (
        image: 'a.jpg',
        at: 10.0,
        priority: 2,
        stream: null,
      ));
      expect(splitRecapImageRef('a.jpg#t=10&p=4').priority, isNull);
      expect(splitRecapImageRef('a.jpg#t=10&p=').priority, isNull);
      expect(splitRecapImageRef('a.jpg#p=3'), (
        image: 'a.jpg',
        at: null,
        priority: 3,
        stream: null,
      ));
    });

    test('builds the index URL from the stream id', () {
      expect(
        recapIndexUrl('s 1').toString(),
        'https://stream.eyzflow.com/s%201/recaps/index.json',
      );
    });

    test('picks the wanted language, else the first', () {
      final RecapIndex index = RecapIndex.parse(fixture('index.json'))!;
      expect(
        pickRecapEntry(index.recaps, <String>['en-GB', 'de'])?.language,
        'en',
      );
      expect(pickRecapEntry(index.recaps, <String>['deu'])?.language, 'de');
      expect(
        pickRecapEntry(index.recaps, <String?>['it', null])?.language,
        'de',
      );
      expect(pickRecapEntry(const <RecapIndexEntry>[], <String>['de']), isNull);
    });

    test('reads the index, its previously list, and nothing else', () {
      expect(RecapIndex.parse('<html></html>'), isNull);
      expect(RecapIndex.parse('{"version":2,"recaps":[]}'), isNull);
      final RecapIndex? index = RecapIndex.parse(
        '{"version":1,"recaps":[],"previously":[{"language":"de","url":"previously/recap.de.x.vtt","slides":5}]}',
      );
      expect(index!.previously.single.url, 'previously/recap.de.x.vtt');
      expect(index.previously.single.slides, 5);
    });

    test('resolves images against the VTT URL', () {
      final EYZFlowRecap recap = resolveRecap(
        parseRecapVtt(fixture('r1/recap.de.1.vtt')),
        Uri.parse('https://cdn.test/s1/recaps/r1/recap.de.1.vtt'),
      );
      expect(
        recap.slides[0].imageUrl.toString(),
        'https://cdn.test/s1/recaps/r1/images/001.jpg',
      );
      expect(recap.title, 'Kein Sterbenswort');
    });

    test('offers slides only up to the film position', () {
      final List<RecapSlide> slides = resolveRecap(
        parseRecapVtt(fixture('r1/recap.de.1.vtt')),
        Uri.parse('https://cdn.test/r/recap.de.1.vtt'),
      ).slides;
      final EYZFlowRecap recap = EYZFlowRecap(
        url: Uri.parse('https://cdn.test'),
        slides: slides,
      );
      expect(recapAvailableFrom(recap), 60);
      expect(
        recapAvailableFrom(
          EYZFlowRecap(url: Uri.parse('https://x'), slides: const []),
        ),
        isNull,
      );
      expect(recapSlidesUpTo(slides, 30), isEmpty);
      expect(
        recapSlidesUpTo(slides, 60).map((RecapSlide s) => s.title),
        <String>['Der See'],
      );
      expect(
        recapSlidesUpTo(slides, 200).map((RecapSlide s) => s.title),
        <String>['Der See', 'Der Anruf', 'Die Polizei'],
      );
      expect(recapSlidesUpTo(slides, 5000), hasLength(4));
    });

    test('has labels in en, de, fr and nl', () {
      expect(recapLabels('de').recap, 'Rückblick');
      expect(recapLabels('nl-BE').recapContinueWatching, 'Verder kijken');
      expect(recapLabels('xx').recap, 'Recap');
      expect(recapLabels('fr').recapSoundOn, 'Activer le son');
    });

    test("tries the app's languages before the device's", () {
      final List<String> wanted = recapLanguages(
        <String?>['de', null, ''],
        deviceLocales: const <Locale>[Locale('en', 'US'), Locale('en')],
      );
      expect(wanted, <String>['de', 'en-US', 'en']);
      const List<RecapIndexEntry> entries = <RecapIndexEntry>[
        RecapIndexEntry(language: 'en', url: 'en.vtt'),
        RecapIndexEntry(language: 'de', url: 'de.vtt'),
      ];
      expect(pickRecapEntry(entries, wanted)?.language, 'de');
      expect(
        pickRecapEntry(
          entries,
          recapLanguages(
            const <String?>[],
            deviceLocales: const <Locale>[Locale('en', 'US')],
          ),
        )?.language,
        'en',
      );
    });
  });

  group('condenseRecapSlides', () {
    final List<RecapSlide> slides = parseRecapVtt(denseRecap()).slides;

    test('reads all 27 slides with their priorities', () {
      expect(slides, hasLength(27));
      expect(slides.map((RecapSlide s) => s.priority).take(10), <int?>[
        2,
        null,
        1,
        2,
        3,
        1,
        2,
        1,
        1,
        2,
      ]);
    });

    test('at 20 minutes shows the 5 slides so far, unchanged', () {
      expect(ats(condenseRecapSlides(slides, 20 * 60)), <double>[
        210,
        420,
        630,
        840,
        1050,
      ]);
    });

    test('at 50 minutes keeps the last 15 minutes and the most important '
        'earlier slides, 12 in film order', () {
      expect(ats(condenseRecapSlides(slides, 50 * 60)), <double>[
        210,
        840,
        1050,
        1260,
        1470,
        1680,
        1890,
        2100,
        2310,
        2520,
        2730,
        2940,
      ]);
    });

    test('at 90 minutes keeps the last 15 minutes and fills the rest by '
        'priority, the later winning ties', () {
      expect(ats(condenseRecapSlides(slides, 90 * 60)), <double>[
        840,
        1050,
        1470,
        2100,
        2730,
        2940,
        3360,
        3990,
        4620,
        4830,
        5040,
        5250,
      ]);
    });

    test('counts a missing priority as 1 and keeps the 12 latest when the '
        'last 15 minutes alone hold more', () {
      final List<RecapSlide> flat = <RecapSlide>[
        for (int i = 0; i < 20; i++)
          slide(at: i * 10.0, priority: i == 0 ? 3 : null),
      ];
      expect(ats(condenseRecapSlides(flat, 190)), ats(flat.sublist(8)));
      final List<RecapSlide> spread = <RecapSlide>[
        for (int i = 0; i < 14; i++)
          slide(at: i * 600.0, priority: i == 2 ? 1 : null),
      ];
      expect(ats(condenseRecapSlides(spread, 7800)), <double>[
        1200,
        1800,
        2400,
        3000,
        3600,
        4200,
        4800,
        5400,
        6000,
        6600,
        7200,
        7800,
      ]);
    });
  });

  group('loadEYZFlowRecap', () {
    const String cdn = 'https://cdn.test';
    final Uri cdnUri = Uri.parse(cdn);

    MockClient serve(Map<String, Object> files, {List<Uri>? calls}) =>
        MockClient((http.Request request) async {
          calls?.add(request.url);
          final Object? body = files[request.url.toString()];
          if (body == null) return http.Response('Not found', 404);
          if (body is int) return http.Response('', body);
          return http.Response(
            body as String,
            200,
            headers: const <String, String>{
              'content-type': 'text/plain; charset=utf-8',
            },
          );
        });

    MockClient serveUtf8(Map<String, String> files) =>
        MockClient((http.Request request) async {
          final String? body = files[request.url.toString()];
          if (body == null) return http.Response('Not found', 404);
          return http.Response(
            body,
            200,
            headers: const <String, String>{
              'content-type': 'text/vtt; charset=utf-8',
            },
          );
        });

    test('loads the wanted language through the index', () async {
      final EYZFlowRecap? recap = await loadEYZFlowRecap(
        streamId: 's1',
        cdn: cdnUri,
        languages: const <String>['de-DE'],
        client: serveUtf8(<String, String>{
          '$cdn/s1/recaps/index.json': fixture('index.json'),
          '$cdn/s1/recaps/r1/recap.de.1.vtt': fixture('r1/recap.de.1.vtt'),
        }),
      );
      expect(recap?.language, 'de');
      expect(recap?.title, 'Kein Sterbenswort');
      expect(recap?.slides, hasLength(4));
      expect(recap?.slides[0].body, contains('Kindheit'));
      expect(
        recap?.slides[3].imageUrl.toString(),
        '$cdn/s1/recaps/r1/images/004.jpg',
      );
    });

    test('is null, quietly, without an index, on a 403, odd JSON, a missing '
        'VTT or a network error', () async {
      Future<EYZFlowRecap?> load(http.Client client) => loadEYZFlowRecap(
        streamId: 's1',
        cdn: cdnUri,
        languages: const <String>['de'],
        client: client,
      );
      expect(await load(serve(<String, Object>{})), isNull);
      expect(
        await load(serve(<String, Object>{'$cdn/s1/recaps/index.json': 403})),
        isNull,
      );
      expect(
        await load(
          serve(<String, Object>{'$cdn/s1/recaps/index.json': '<html></html>'}),
        ),
        isNull,
      );
      expect(
        await load(
          serve(<String, Object>{
            '$cdn/s1/recaps/index.json': '{"version":2,"recaps":[]}',
          }),
        ),
        isNull,
      );
      expect(
        await load(
          serve(<String, Object>{
            '$cdn/s1/recaps/index.json': fixture('index.json'),
          }),
        ),
        isNull,
      );
      expect(
        await load(
          MockClient((_) async => throw const SocketException('offline')),
        ),
        isNull,
      );
    });

    test('reads an explicit VTT URL without the index, language and title '
        'from its header', () async {
      final List<Uri> calls = <Uri>[];
      final EYZFlowRecap? recap = await loadEYZFlowRecap(
        streamId: 's1',
        cdn: cdnUri,
        url: Uri.parse('https://other.test/x/recap.vtt'),
        languages: const <String>['en'],
        client: MockClient((http.Request request) async {
          calls.add(request.url);
          return http.Response(
            fixture('r1/recap.de.1.vtt'),
            200,
            headers: const <String, String>{
              'content-type': 'text/vtt; charset=utf-8',
            },
          );
        }),
      );
      expect(calls, hasLength(1));
      expect(recap?.language, 'de');
      expect(recap?.title, 'Kein Sterbenswort');
      expect(
        recap?.slides[0].imageUrl.toString(),
        'https://other.test/x/images/001.jpg',
      );
    });

    test("reads the index's previously list for a season recap", () async {
      final EYZFlowRecap? recap = await loadEYZFlowRecap(
        streamId: 's1',
        cdn: cdnUri,
        season: true,
        languages: const <String>['de'],
        client: serveUtf8(<String, String>{
          '$cdn/s1/recaps/index.json':
              '{"version":1,"recaps":[],"previously":[{"language":"de","title":"Bisher","url":"previously/recap.de.h.vtt"}]}',
          '$cdn/s1/recaps/previously/recap.de.h.vtt': fixture(
            'r1/recap.de.1.vtt',
          ),
        }),
      );
      expect(recap?.title, 'Bisher');
      expect(
        recap?.slides[0].imageUrl.toString(),
        '$cdn/s1/recaps/previously/images/001.jpg',
      );
    });
  });

  group('recapOffer', () {
    RecapOffer? offer({
      double position = 40 * 60,
      bool hasRecap = true,
      int slidesSoFar = 6,
      bool hasSeasonRecap = false,
      bool finished = false,
      bool blocked = false,
      bool skipShowing = false,
      bool resumed = false,
      bool resumedAfterBreak = false,
      double? playedSinceStart = 300,
    }) => recapOffer(
      position: position,
      hasRecap: hasRecap,
      slidesSoFar: slidesSoFar,
      hasSeasonRecap: hasSeasonRecap,
      finished: finished,
      blocked: blocked,
      skipShowing: skipShowing,
      resumed: resumed,
      resumedAfterBreak: resumedAfterBreak,
      playedSinceStart: playedSinceStart,
    );
    const RecapOffer bar = RecapOffer(
      kind: RecapKind.film,
      button: false,
      prominent: false,
    );
    const RecapOffer button = RecapOffer(
      kind: RecapKind.film,
      button: true,
      prominent: false,
    );

    test("offers the film's recap in the control bar 5 minutes in", () {
      expect(offer(), bar);
    });

    test('not before the film starts, nor in the first 5 minutes', () {
      expect(offer(position: 0, playedSinceStart: null), isNull);
      expect(offer(position: 4 * 60 + 59), isNull);
      expect(offer(position: 5 * 60), isNotNull);
    });

    test('not without a recap, or with fewer than 2 slides so far', () {
      expect(offer(hasRecap: false), isNull);
      expect(offer(slidesSoFar: 1), isNull);
    });

    test('not once finished, nor while something else owns the screen', () {
      expect(offer(finished: true), isNull);
      expect(offer(blocked: true), isNull);
    });

    test(
      'the button over the video for the first 20 seconds after a resume',
      () {
        expect(offer(resumed: true, playedSinceStart: null), button);
        expect(offer(resumed: true, playedSinceStart: 12), button);
        expect(offer(resumed: true, playedSinceStart: 25), bar);
      },
    );

    test('prominently after a long break', () {
      expect(
        offer(resumed: true, resumedAfterBreak: true, playedSinceStart: 5),
        const RecapOffer(kind: RecapKind.film, button: true, prominent: true),
      );
      expect(
        offer(resumed: true, resumedAfterBreak: true, playedSinceStart: 25),
        bar,
      );
    });

    test('no button over the video while a skip button shows', () {
      expect(offer(resumed: true, skipShowing: true), bar);
    });

    test('the season recap at the start of an episode', () {
      const RecapOffer prominent = RecapOffer(
        kind: RecapKind.season,
        button: true,
        prominent: true,
      );
      RecapOffer? episode(double position, double? played) => offer(
        position: position,
        hasRecap: false,
        slidesSoFar: 0,
        hasSeasonRecap: true,
        playedSinceStart: played,
      );
      expect(episode(0, null), prominent);
      expect(episode(10, 10), prominent);
      expect(
        episode(60, 60),
        const RecapOffer(
          kind: RecapKind.season,
          button: false,
          prominent: false,
        ),
      );
      expect(episode(6 * 60, 360), isNull);
    });

    test('a long break is 3 days or more', () {
      final DateTime now = DateTime.utc(2026, 11, 28, 12);
      expect(isLongRecapBreak(DateTime.utc(2026, 11, 25, 12), now), isTrue);
      expect(isLongRecapBreak(DateTime.utc(2026, 11, 20), now), isTrue);
      expect(isLongRecapBreak(DateTime.utc(2026, 11, 26, 12), now), isFalse);
      expect(isLongRecapBreak(null, now), isFalse);
    });

    test('before playback, by the same rules', () {
      expect(
        recapBeforePlay(
          position: 100,
          completed: false,
          slidesSoFar: 3,
          longBreak: true,
        ),
        isNull,
      );
      expect(
        recapBeforePlay(
          position: 600,
          completed: true,
          slidesSoFar: 3,
          longBreak: false,
        ),
        isNull,
      );
      expect(
        recapBeforePlay(
          position: 600,
          completed: false,
          slidesSoFar: 1,
          longBreak: false,
        ),
        isNull,
      );
      expect(
        recapBeforePlay(
          position: 600,
          completed: false,
          slidesSoFar: 2,
          longBreak: true,
        )?.prominent,
        isTrue,
      );
    });
  });

  group('RecapSlideState', () {
    const RecapSlideState start = RecapSlideState();

    test('puts the slide before on top of the stack behind', () {
      final RecapSlideState next = start.go(1, 5);
      expect(next.index, 1);
      expect(next.run, 1);
      expect(next.dir, 1);
      expect(next.trail, const <StackedSlide>[StackedSlide(0, 0)]);
      final RecapSlideState back = next.go(0, 5);
      expect(back.index, 0);
      expect(back.run, 2);
      expect(back.dir, -1);
      expect(back.trail, const <StackedSlide>[
        StackedSlide(1, 1),
        StackedSlide(0, 0),
      ]);
    });

    test('keeps only the latest slides in the stack', () {
      RecapSlideState state = start;
      for (int i = 1; i <= 6; i++) {
        state = state.go(i, 10);
      }
      expect(state.trail, hasLength(recapStackDepth));
      expect(state.trail.map((StackedSlide s) => s.index), <int>[5, 4, 3]);
      expect(state.trail.map((StackedSlide s) => s.run), <int>[5, 4, 3]);
    });

    test('stays within the slides; finishing keeps the slide and stack', () {
      expect(start.go(9, 3).index, 2);
      expect(start.go(-1, 3).index, 0);
      final RecapSlideState twice = start.go(1, 3).finish();
      expect(twice.index, 1);
      expect(twice.done, isTrue);
      expect(twice.run, 1);
      expect(twice.trail, const <StackedSlide>[StackedSlide(0, 0)]);
    });
  });

  group('recapVideoMoment', () {
    final RecapSlide own = slide(at: 600);

    test("plays from the slide's moment for its length and a second more", () {
      expect(recapVideoMoment(own, 7, 3000), (from: 600.0, until: 608.0));
    });

    test("stops before the viewer's position", () {
      expect(recapVideoMoment(own, 7, 605), (from: 600.0, until: 604.0));
    });

    test("keeps the still too close to the viewer's position", () {
      expect(recapVideoMoment(own, 7, 602), isNull);
      expect(recapVideoMoment(own, 7, 590), isNull);
    });

    test('keeps the still for a slide without its own #t', () {
      expect(
        recapVideoMoment(slide(at: 600, ownMoment: false), 7, 3000),
        isNull,
      );
    });

    test('plays only a film recap, without ads or reduced motion', () {
      bool plays({
        RecapMedia media = RecapMedia.video,
        bool season = false,
        bool ads = false,
        bool reducedMotion = false,
      }) => recapPlaysVideo(
        media: media,
        season: season,
        ads: ads,
        reducedMotion: reducedMotion,
      );
      expect(plays(), isTrue);
      expect(plays(media: RecapMedia.image), isFalse);
      expect(plays(season: true), isFalse);
      expect(plays(ads: true), isFalse);
      expect(plays(reducedMotion: true), isFalse);
    });
  });

  group("a season recap's slides in their episodes (EYF-542)", () {
    const String e1 = '7d28c865-fe2a-4585-bd02-594738042eb8';

    test('reads &s= with the moment, and only a stream id', () {
      final RecapDocument doc = parseRecapVtt(
        <String>[
          'WEBVTT',
          '',
          '1',
          '00:00:00.000 --> 00:00:05.000',
          'images/a.jpg#t=252.5&p=3&s=7D28C865-FE2A-4585-BD02-594738042EB8',
          'Eins',
          '',
          '2',
          '00:00:05.000 --> 00:00:10.000',
          'images/b.jpg#p=2&s=$e1',
          'Zwei',
          '',
          '3',
          '00:00:10.000 --> 00:00:15.000',
          'images/c.jpg#t=12&s=nope',
          'Drei',
          '',
        ].join('\n'),
      );
      expect(
        doc.slides
            .map((RecapSlide s) => (s.at, s.ownMoment, s.stream, s.priority))
            .toList(),
        <(double, bool, String?, int?)>[
          (252.5, true, e1, 3),
          // No moment of its own: no stream either (it would play the slide
          // before's).
          (252.5, false, null, 2),
          (12, true, null, null),
        ],
      );
      expect(splitRecapImageRef('a.jpg#s=$e1&t=10'), (
        image: 'a.jpg',
        at: 10.0,
        priority: null,
        stream: e1,
      ));
    });

    test('keeps the stream when the images are resolved', () {
      final EYZFlowRecap recap = resolveRecap(
        parseRecapVtt(
          'WEBVTT\n\n00:00.000 --> 00:05.000\nimg/a.jpg#t=10&s=$e1\nA\n',
        ),
        Uri.parse('https://cdn.test/r/recap.vtt'),
      );
      expect(recap.slides.single.stream, e1);
      expect(
        recap.slides.single.imageUrl.toString(),
        'https://cdn.test/r/img/a.jpg',
      );
    });

    test('plays a season recap only when its slides name their episodes', () {
      bool plays({
        bool episodeMoments = true,
        RecapMedia media = RecapMedia.video,
        bool ads = false,
      }) => recapPlaysVideo(
        media: media,
        season: true,
        episodeMoments: episodeMoments,
        ads: ads,
        reducedMotion: false,
      );
      expect(plays(), isTrue);
      expect(plays(episodeMoments: false), isFalse);
      expect(plays(ads: true), isFalse);
      expect(plays(media: RecapMedia.image), isFalse);
    });

    test('finds episode moments only on slides with their own moment and a '
        'stream', () {
      expect(
        recapHasEpisodeMoments(<RecapSlide>[slide(at: 10, stream: e1)]),
        isTrue,
      );
      expect(
        recapHasEpisodeMoments(<RecapSlide>[
          slide(at: 10, ownMoment: false, stream: e1),
          slide(at: 10),
        ]),
        isFalse,
      );
    });

    test("plays a slide's moment in its episode, not limited by the viewer's "
        'position', () {
      expect(episodeMoment(slide(at: 2400, stream: e1), 8), (
        from: 2400.0,
        until: 2409.0,
        stream: e1,
      ));
      expect(episodeMoment(slide(at: 2400), 8), isNull);
      expect(episodeMoment(slide(ownMoment: false, stream: e1), 8), isNull);
    });
  });
}
