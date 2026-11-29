// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'eyzflow_streaming_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Dutch Flemish (`nl`).
class EYZFlowStreamingLocalizationsNl extends EYZFlowStreamingLocalizations {
  EYZFlowStreamingLocalizationsNl([String locale = 'nl']) : super(locale);

  @override
  String get back => 'Terug';

  @override
  String get rewind15Seconds => '15 seconden terug';

  @override
  String get forward15Seconds => '15 seconden vooruit';

  @override
  String get audio => 'Audio';

  @override
  String get subtitles => 'Ondertitels';

  @override
  String get subtitlesOff => 'Uit';

  @override
  String get playbackUnavailable => 'Afspelen niet beschikbaar';

  @override
  String get unableToLoadVideo => 'Kan video niet laden.';

  @override
  String get ok => 'OK';

  @override
  String get closePlayer => 'Speler sluiten';

  @override
  String get playbackNotAvailableOnPlatform =>
      'Afspelen is nog niet beschikbaar op dit platform.';

  @override
  String get play => 'Afspelen';

  @override
  String get pause => 'Pauzeren';

  @override
  String get playbackTookTooLong =>
      'Het duurde te lang voordat het afspelen begon.';

  @override
  String get licenceRequestTimedOut => 'De licentieaanvraag is verlopen.';

  @override
  String get licenceRequestNotSent =>
      'De licentieaanvraag kon niet worden verzonden.';

  @override
  String get nativePlayerErrorNoDescription =>
      'De speler is gestopt zonder foutbeschrijving.';

  @override
  String get retryPlayback => 'Opnieuw proberen';

  @override
  String get castTo => 'Casten';

  @override
  String get castSearching => 'Apparaten zoeken…';

  @override
  String get castNoDevices =>
      'Geen Cast-apparaten gevonden. Je telefoon en je tv moeten op hetzelfde wifi-netwerk zitten.';

  @override
  String castConnecting(String device) {
    return 'Verbinden met $device…';
  }

  @override
  String castPlayingOn(String device) {
    return 'Speelt af op $device';
  }

  @override
  String get castStop => 'Casten stoppen';

  @override
  String castFailed(String device) {
    return 'Afspelen op $device is niet gelukt.';
  }

  @override
  String adCountdown(int seconds) {
    return 'Reclame over $seconds';
  }

  @override
  String get skipIntro => 'Intro overslaan';

  @override
  String get skipRecap => 'Samenvatting overslaan';

  @override
  String get skipOpeningCredits => 'Begintiteling overslaan';

  @override
  String get skipClosingCredits => 'Aftiteling overslaan';

  @override
  String get endScreenUpNext => 'Hierna';

  @override
  String endScreenNextIn(int seconds) {
    return 'Volgende over $seconds';
  }

  @override
  String get endScreenPlay => 'Afspelen';

  @override
  String get endScreenCancel => 'Annuleren';

  @override
  String get endScreenMoreLikeThis => 'Meer zoals dit';

  @override
  String get endScreenBackToCredits => 'Terug naar de aftiteling';

  @override
  String adPosition(int index, int count) {
    return 'Reclame $index van $count';
  }

  @override
  String get adSkip => 'Reclame overslaan';

  @override
  String adSkipIn(int seconds) {
    return 'Overslaan over $seconds';
  }

  @override
  String remainingTime(String time) {
    return 'Nog $time';
  }

  @override
  String get recap => 'Samenvatting';

  @override
  String get recapOpen => 'Samenvatting: het verhaal tot nu toe';

  @override
  String get recapCatchUp => 'Het verhaal tot nu toe';

  @override
  String get recapPreviously => 'Eerder';

  @override
  String get recapBack => 'Terug';

  @override
  String get recapNext => 'Volgende';

  @override
  String get recapPause => 'Pauzeren';

  @override
  String get recapPlay => 'Afspelen';

  @override
  String get recapClose => 'Samenvatting sluiten';

  @override
  String get recapContinueWatching => 'Verder kijken';

  @override
  String get recapSoundOn => 'Geluid aanzetten';

  @override
  String get recapSoundOff => 'Geluid uitzetten';

  @override
  String get nextEpisode => 'Volgende aflevering';

  @override
  String get episodes => 'Afleveringen';

  @override
  String episodesSeason(int number) {
    return 'Seizoen $number';
  }

  @override
  String episodesEpisode(int number) {
    return 'Aflevering $number';
  }

  @override
  String get episodesNowPlaying => 'Speelt nu';

  @override
  String episodesMinutes(int minutes) {
    return '$minutes min';
  }

  @override
  String get episodesClose => 'Afleveringen sluiten';
}
