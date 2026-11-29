import 'package:eyzflow_player/src/player/player_policy.dart';
import 'package:eyzflow_player/src/player/preferred_languages.dart';
import 'package:flutter_test/flutter_test.dart';

/// English and German audio; German subtitles as a forced and a full track.
final class _Tracks implements VideoplaybackTracks {
  _Tracks({this.selectedAudioTrackId, this.selectedTextTrackId});

  final List<String> calls = <String>[];

  @override
  int? selectedAudioTrackId;
  @override
  int? selectedTextTrackId;

  @override
  Future<List<PlayerAudioTrack>> audioTracks() async =>
      const <PlayerAudioTrack>[
        PlayerAudioTrack(trackId: 0, language: 'eng'),
        PlayerAudioTrack(trackId: 1, language: 'deu'),
      ];

  @override
  Future<List<PlayerTextTrack>> textTracks() async => const <PlayerTextTrack>[
    PlayerTextTrack(trackId: 10, language: 'de', forced: true),
    PlayerTextTrack(trackId: 11, language: 'de'),
    PlayerTextTrack(trackId: 12, language: 'en'),
  ];

  @override
  Future<bool> selectAudioTrack(int trackId) async {
    calls.add('audio $trackId');
    selectedAudioTrackId = trackId;
    return true;
  }

  @override
  Future<bool> selectTextTrack(int? trackId) async {
    calls.add('text $trackId');
    selectedTextTrackId = trackId;
    return true;
  }
}

void main() {
  group('selectPreferredLanguages', () {
    test(
      'starts in the app languages, in any spelling, never forced',
      () async {
        final tracks = _Tracks(selectedAudioTrackId: 0);
        await selectPreferredLanguages(
          tracks,
          audio: 'ger',
          subtitles: 'de-DE',
        );
        expect(tracks.calls, <String>['audio 1', 'text 11']);
      },
    );

    test('keeps the player pick for a language the stream lacks', () async {
      final tracks = _Tracks(selectedAudioTrackId: 0);
      await selectPreferredLanguages(tracks, audio: 'ja', subtitles: 'fr');
      expect(tracks.calls, isEmpty);
      expect(tracks.selectedAudioTrackId, 0);
    });

    test('does nothing without languages or when already playing', () async {
      final tracks = _Tracks(selectedAudioTrackId: 1, selectedTextTrackId: 11);
      await selectPreferredLanguages(tracks);
      await selectPreferredLanguages(tracks, audio: 'de', subtitles: 'de');
      expect(tracks.calls, isEmpty);
    });
  });

  group('selectAudioLanguage', () {
    test('returns the track to switch back to', () async {
      final tracks = _Tracks(selectedAudioTrackId: 0);
      expect(await selectAudioLanguage(tracks, 'de'), 0);
      expect(tracks.selectedAudioTrackId, 1);
      // Already German, or no such language: nothing to switch back.
      expect(await selectAudioLanguage(tracks, 'de'), isNull);
      expect(await selectAudioLanguage(tracks, 'ja'), isNull);
    });
  });
}
