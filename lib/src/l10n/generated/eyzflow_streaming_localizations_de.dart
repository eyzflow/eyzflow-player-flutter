// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'eyzflow_streaming_localizations.dart';

// ignore_for_file: type=lint

/// The translations for German (`de`).
class EYZFlowStreamingLocalizationsDe extends EYZFlowStreamingLocalizations {
  EYZFlowStreamingLocalizationsDe([String locale = 'de']) : super(locale);

  @override
  String get back => 'Zurück';

  @override
  String get rewind15Seconds => '15 Sekunden zurück';

  @override
  String get forward15Seconds => '15 Sekunden vor';

  @override
  String get audio => 'Audio';

  @override
  String get subtitles => 'Untertitel';

  @override
  String get subtitlesOff => 'Aus';

  @override
  String get playbackUnavailable => 'Wiedergabe nicht verfügbar';

  @override
  String get unableToLoadVideo => 'Video konnte nicht geladen werden.';

  @override
  String get ok => 'OK';

  @override
  String get closePlayer => 'Player schließen';

  @override
  String get playbackNotAvailableOnPlatform =>
      'Wiedergabe ist auf dieser Plattform noch nicht verfügbar.';

  @override
  String get play => 'Abspielen';

  @override
  String get pause => 'Pause';

  @override
  String get playbackTookTooLong =>
      'Die Wiedergabe hat zu lange zum Starten gebraucht.';

  @override
  String get licenceRequestTimedOut =>
      'Die Lizenzanfrage hat zu lange gedauert.';

  @override
  String get licenceRequestNotSent =>
      'Die Lizenzanfrage konnte nicht gesendet werden.';

  @override
  String get nativePlayerErrorNoDescription =>
      'Der Player wurde ohne Fehlerbeschreibung beendet.';

  @override
  String get retryPlayback => 'Erneut versuchen';

  @override
  String get castTo => 'Streamen';

  @override
  String get castSearching => 'Geräte werden gesucht…';

  @override
  String get castNoDevices =>
      'Keine Cast-Geräte gefunden. Smartphone und Fernseher müssen im selben WLAN sein.';

  @override
  String castConnecting(String device) {
    return 'Verbindung zu $device…';
  }

  @override
  String castPlayingOn(String device) {
    return 'Wird auf $device abgespielt';
  }

  @override
  String get castStop => 'Streamen beenden';

  @override
  String castFailed(String device) {
    return 'Wiedergabe auf $device nicht möglich.';
  }

  @override
  String adCountdown(int seconds) {
    return 'Werbung in $seconds';
  }

  @override
  String get skipIntro => 'Intro überspringen';

  @override
  String get skipRecap => 'Rückblick überspringen';

  @override
  String get skipOpeningCredits => 'Vorspann überspringen';

  @override
  String get skipClosingCredits => 'Abspann überspringen';

  @override
  String get endScreenUpNext => 'Als Nächstes';

  @override
  String endScreenNextIn(int seconds) {
    return 'Weiter in $seconds';
  }

  @override
  String get endScreenPlay => 'Abspielen';

  @override
  String get endScreenCancel => 'Abbrechen';

  @override
  String get endScreenMoreLikeThis => 'Ähnliche Titel';

  @override
  String get endScreenBackToCredits => 'Zurück zum Abspann';

  @override
  String adPosition(int index, int count) {
    return 'Werbung $index von $count';
  }

  @override
  String get adSkip => 'Werbung überspringen';

  @override
  String adSkipIn(int seconds) {
    return 'Überspringen in $seconds';
  }

  @override
  String remainingTime(String time) {
    return 'Noch $time';
  }

  @override
  String get recap => 'Rückblick';

  @override
  String get recapOpen => 'Rückblick: was bisher geschah';

  @override
  String get recapCatchUp => 'Was bisher geschah';

  @override
  String get recapPreviously => 'Bisher';

  @override
  String get recapBack => 'Zurück';

  @override
  String get recapNext => 'Weiter';

  @override
  String get recapPause => 'Anhalten';

  @override
  String get recapPlay => 'Abspielen';

  @override
  String get recapClose => 'Rückblick schließen';

  @override
  String get recapContinueWatching => 'Weiterschauen';

  @override
  String get recapSoundOn => 'Ton einschalten';

  @override
  String get recapSoundOff => 'Ton ausschalten';

  @override
  String get nextEpisode => 'Nächste Folge';

  @override
  String get episodes => 'Folgen';

  @override
  String episodesSeason(int number) {
    return 'Staffel $number';
  }

  @override
  String episodesEpisode(int number) {
    return 'Folge $number';
  }

  @override
  String get episodesNowPlaying => 'Läuft gerade';

  @override
  String episodesMinutes(int minutes) {
    return '$minutes Min.';
  }

  @override
  String get episodesClose => 'Folgen schließen';
}
