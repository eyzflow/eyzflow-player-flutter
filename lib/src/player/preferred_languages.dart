import '../l10n/language_names.dart';
import 'player_policy.dart';

/// Starts [tracks] in the app's audio and subtitle languages
/// (`EYZFlowPlayer.preferredAudioLanguage` / `preferredSubtitleLanguage`),
/// each only when the stream has it; otherwise the player's own pick stays.
/// `de`, `de-DE`, `deu` and `ger` all match. Subtitles take a full track,
/// never a forced one.
///
/// The selection goes straight to the player: it is not the viewer's choice,
/// so nothing is remembered and no track event is reported.
Future<void> selectPreferredLanguages(
  VideoplaybackTracks tracks, {
  String? audio,
  String? subtitles,
}) async {
  if (audio != null) await selectAudioLanguage(tracks, audio);
  if (subtitles == null) return;
  final List<PlayerTextTrack> text = await tracks.textTracks();
  final PlayerTextTrack? match = text
      .where(
        (PlayerTextTrack t) =>
            !t.forced &&
            EYZFlowLanguageNames.sameBaseLanguage(subtitles, t.language),
      )
      .firstOrNull;
  if (match != null && match.trackId != tracks.selectedTextTrackId) {
    await tracks.selectTextTrack(match.trackId);
  }
}

/// Switches [tracks] to the audio in [language], when the stream has it and
/// it is not already playing. Returns the audio track that played before, to
/// switch back to; null when nothing changed.
Future<int?> selectAudioLanguage(
  VideoplaybackTracks tracks,
  String language,
) async {
  final List<PlayerAudioTrack> audio = await tracks.audioTracks();
  final Iterable<PlayerAudioTrack> matches = audio.where(
    (PlayerAudioTrack t) =>
        EYZFlowLanguageNames.sameBaseLanguage(language, t.language),
  );
  final int? current = tracks.selectedAudioTrackId;
  if (matches.isEmpty || matches.any((t) => t.trackId == current)) return null;
  final bool ok = await tracks.selectAudioTrack(matches.first.trackId);
  return ok ? current : null;
}
