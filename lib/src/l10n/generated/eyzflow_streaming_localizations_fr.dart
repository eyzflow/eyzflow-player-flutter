// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'eyzflow_streaming_localizations.dart';

// ignore_for_file: type=lint

/// The translations for French (`fr`).
class EYZFlowStreamingLocalizationsFr extends EYZFlowStreamingLocalizations {
  EYZFlowStreamingLocalizationsFr([String locale = 'fr']) : super(locale);

  @override
  String get back => 'Retour';

  @override
  String get rewind15Seconds => 'Reculer de 15 secondes';

  @override
  String get forward15Seconds => 'Avancer de 15 secondes';

  @override
  String get audio => 'Audio';

  @override
  String get subtitles => 'Sous-titres';

  @override
  String get subtitlesOff => 'Désactivés';

  @override
  String get playbackUnavailable => 'Lecture indisponible';

  @override
  String get unableToLoadVideo => 'Impossible de charger la vidéo.';

  @override
  String get ok => 'OK';

  @override
  String get closePlayer => 'Fermer le lecteur';

  @override
  String get playbackNotAvailableOnPlatform =>
      'La lecture n’est pas encore disponible sur cette plateforme.';

  @override
  String get play => 'Lecture';

  @override
  String get pause => 'Pause';

  @override
  String get playbackTookTooLong =>
      'La lecture a mis trop de temps à démarrer.';

  @override
  String get licenceRequestTimedOut => 'La demande de licence a expiré.';

  @override
  String get licenceRequestNotSent =>
      'La demande de licence n’a pas pu être envoyée.';

  @override
  String get nativePlayerErrorNoDescription =>
      'Le lecteur s’est arrêté sans description de l’erreur.';

  @override
  String get retryPlayback => 'Réessayer';

  @override
  String get castTo => 'Caster';

  @override
  String get castSearching => 'Recherche d’appareils…';

  @override
  String get castNoDevices =>
      'Aucun appareil Cast trouvé. Votre téléphone et votre téléviseur doivent être sur le même réseau Wi-Fi.';

  @override
  String castConnecting(String device) {
    return 'Connexion à $device…';
  }

  @override
  String castPlayingOn(String device) {
    return 'Lecture sur $device';
  }

  @override
  String get castStop => 'Arrêter la diffusion';

  @override
  String castFailed(String device) {
    return 'Impossible de lire sur $device.';
  }

  @override
  String adCountdown(int seconds) {
    return 'Publicité dans $seconds';
  }

  @override
  String get skipIntro => 'Passer l’intro';

  @override
  String get skipRecap => 'Passer le récap';

  @override
  String get skipOpeningCredits => 'Passer le générique';

  @override
  String get skipClosingCredits => 'Passer le générique';

  @override
  String get endScreenUpNext => 'À suivre';

  @override
  String endScreenNextIn(int seconds) {
    return 'Suite dans $seconds';
  }

  @override
  String get endScreenPlay => 'Lecture';

  @override
  String get endScreenCancel => 'Annuler';

  @override
  String get endScreenMoreLikeThis => 'Titres similaires';

  @override
  String get endScreenBackToCredits => 'Revenir au générique';

  @override
  String adPosition(int index, int count) {
    return 'Publicité $index sur $count';
  }

  @override
  String get adSkip => 'Ignorer la publicité';

  @override
  String adSkipIn(int seconds) {
    return 'Ignorer dans $seconds';
  }

  @override
  String remainingTime(String time) {
    return 'Reste $time';
  }

  @override
  String get recap => 'Résumé';

  @override
  String get recapOpen => 'Résumé : l’histoire jusqu’ici';

  @override
  String get recapCatchUp => 'L’histoire jusqu’ici';

  @override
  String get recapPreviously => 'Précédemment';

  @override
  String get recapBack => 'Retour';

  @override
  String get recapNext => 'Suivant';

  @override
  String get recapPause => 'Pause';

  @override
  String get recapPlay => 'Lecture';

  @override
  String get recapClose => 'Fermer le résumé';

  @override
  String get recapContinueWatching => 'Reprendre la lecture';

  @override
  String get recapSoundOn => 'Activer le son';

  @override
  String get recapSoundOff => 'Couper le son';

  @override
  String get nextEpisode => 'Épisode suivant';

  @override
  String get episodes => 'Épisodes';

  @override
  String episodesSeason(int number) {
    return 'Saison $number';
  }

  @override
  String episodesEpisode(int number) {
    return 'Épisode $number';
  }

  @override
  String get episodesNowPlaying => 'En cours';

  @override
  String episodesMinutes(int minutes) {
    return '$minutes min';
  }

  @override
  String get episodesClose => 'Fermer les épisodes';
}
