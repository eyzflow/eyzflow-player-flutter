import 'package:flutter/painting.dart';
import 'package:meta/meta.dart';

import '../ads/ad_scheduler.dart';
import '../core/player_config.dart';
import '../signals/stream_signals.dart';

export '../ads/ad_scheduler.dart' show PlayerAds;

/// The TV controls overlay's colours and corner radius (Android TV and Tizen).
///
/// The default is the overlay's own look: white focus, white text, a black
/// panel. A player config's [PlayerTheme] replaces it ([fromPlayerTheme]).
@immutable
final class PlayerControlsTheme {
  const PlayerControlsTheme({
    this.accentColor,
    this.textColor = const Color(0xFFFFFFFF),
    this.panelColor = const Color.from(alpha: 0.9, red: 0, green: 0, blue: 0),
    this.barColor = const Color(0xDD000000),
    this.radius = 8,
  });

  /// A config's theme. A colour or radius that cannot be read keeps the
  /// overlay's own.
  factory PlayerControlsTheme.fromPlayerTheme(PlayerTheme theme) {
    const fallback = PlayerControlsTheme();
    return PlayerControlsTheme(
      accentColor: parseCssColor(theme.accentColor),
      textColor: parseCssColor(theme.textColor) ?? fallback.textColor,
      panelColor: parseCssColor(theme.backgroundColor) ?? fallback.panelColor,
      barColor: parseCssColor(theme.controlsBarColor) ?? fallback.barColor,
      radius: parseCssLength(theme.borderRadius) ?? fallback.radius,
    );
  }

  /// The focused control, the seek bar and its knob, and the playing track
  /// row's outline. Null draws them white.
  final Color? accentColor;

  /// The title, times and unfocused icons.
  final Color textColor;

  /// The audio and subtitle panels, the seek bar's thumbnail card, and the
  /// text on the TV skip button.
  final Color panelColor;

  /// The shade behind the seek bar and buttons, at the bottom (and, lighter,
  /// at the top).
  final Color barColor;

  /// The corners of track rows and the skip button, in logical pixels.
  final double radius;

  /// The focused button's disc and the focused track row.
  Color get focusColor => accentColor ?? const Color(0xFFFFFFFF);

  /// Icons and text on [focusColor]: black on a light accent, white on a dark
  /// one.
  Color get onFocusColor => focusColor.computeLuminance() > 0.5
      ? const Color(0xFF000000)
      : const Color(0xFFFFFFFF);

  @override
  bool operator ==(Object other) =>
      other is PlayerControlsTheme &&
      other.accentColor == accentColor &&
      other.textColor == textColor &&
      other.panelColor == panelColor &&
      other.barColor == barColor &&
      other.radius == radius;

  @override
  int get hashCode =>
      Object.hash(accentColor, textColor, panelColor, barColor, radius);
}

/// What a player config asks of the app players, after mapping it to what
/// each route can do. The default is the player's behaviour without a config.
@immutable
final class PlayerOptions {
  const PlayerOptions({
    this.controlsTheme = const PlayerControlsTheme(),
    this.controls = true,
    this.autoHideControls = true,
    this.captions = true,
    this.loop = false,
    this.pictureInPicture = true,
    this.airPlay = true,
    this.ads,
    this.adCountdown = true,
    this.adCountdownSeconds = defaultAdCountdownSeconds,
    this.skipButtons = true,
    this.skipButtonTypes = const PlayerSkipButtonTypes(),
    this.preferredAudioLanguage,
    this.preferredSubtitleLanguage,
    this.startBitrate,
    this.keepStartQuality = false,
    this.highlight,
  });

  /// [PlayerConfig.features] and [PlayerConfig.theme] as the app players
  /// read them. Without [applyTheme] the overlay keeps its own look.
  factory PlayerOptions.fromConfig(
    PlayerConfig config, {
    bool applyTheme = true,
  }) {
    final PlayerFeatures f = config.features;
    return PlayerOptions(
      controlsTheme: applyTheme
          ? PlayerControlsTheme.fromPlayerTheme(config.theme)
          : const PlayerControlsTheme(),
      controls: f.controls,
      autoHideControls: f.autoHideControls,
      captions: f.captions,
      loop: f.loop,
      pictureInPicture: f.pip,
      airPlay: f.airplay,
      ads: switch (config.adTagUrl) {
        final String url => PlayerAds(adTagUrl: url),
        null => null,
      },
      adCountdown: f.adCountdown,
      adCountdownSeconds: config.adCountdownSeconds,
      skipButtons: f.skipButtons,
      skipButtonTypes: config.skipButtonTypes ?? const PlayerSkipButtonTypes(),
      startBitrate: config.startBitrate,
      keepStartQuality: config.keepStartQuality,
    );
  }

  /// The TV overlay's look.
  final PlayerControlsTheme controlsTheme;

  /// False hides the TV overlay; the remote's Back still closes the player
  /// and its media keys still play, pause and skip. Phones keep their native
  /// controls, which also hold the Close button.
  final bool controls;

  /// False keeps the TV overlay on screen while playing.
  final bool autoHideControls;

  /// False removes subtitles from the TV overlay and starts without them.
  final bool captions;

  /// Plays again from the start at the end (the native players on Android,
  /// Android TV and iOS; Tizen's player cannot loop).
  final bool loop;

  /// False turns Android's picture-in-picture off.
  final bool pictureInPicture;

  /// False keeps the video off AirPlay on iOS.
  final bool airPlay;

  /// The ads to play (Android, Android TV, iOS and Tizen), from the config's
  /// `features.ads` and `ads.adTagUrl`. Null plays no ads and makes no ad
  /// request. Compared by identity: one per impression.
  final PlayerAds? ads;

  /// Counts down the last 5 s before a mid-roll ("Ad in 5"), when [ads]
  /// play: the config's `features.adCountdown`. Read while playing, so
  /// changing it does not reload the stream.
  final bool adCountdown;

  /// How many seconds the countdown shows (1–30): the config's
  /// `ads.countdownSeconds`. Also read while playing.
  final int adCountdownSeconds;

  /// Shows "Skip intro", "Skip recap" and "Skip credits" while playback is in
  /// one of the stream's signals: the config's `features.skipButtons`. The
  /// signal playback events are reported either way.
  final bool skipButtons;

  /// Which signal types get a skip button: the config's `skipButtonTypes`
  /// (by default all but the closing credits).
  final PlayerSkipButtonTypes skipButtonTypes;

  /// The audio language to start in when the stream has it:
  /// `EYZFlowPlayer.preferredAudioLanguage`. Recap moments play in it too.
  final String? preferredAudioLanguage;

  /// The subtitles to show from the start when the stream has them and the
  /// viewer has not picked subtitles in the player before:
  /// `EYZFlowPlayer.preferredSubtitleLanguage`.
  final String? preferredSubtitleLanguage;

  /// The bitrate playback starts at, in bits per second (Android, Android TV
  /// and iOS): `EYZFlowPlayer.startBitrate`, else the config's
  /// `startBitrate`. Null: the native player's own start. Read when the
  /// stream loads.
  final int? startBitrate;

  /// With [startBitrate], iOS also leaves the qualities below half of the
  /// start one out of the playlist until playback stalls:
  /// `EYZFlowPlayer.keepStartQuality`. Off by default.
  final bool keepStartQuality;

  /// Play only this highlight of the stream (`EYZFlowPlayer.playback`), once
  /// the stream turned out to have one. Null plays the whole stream. Read
  /// when the stream loads.
  final PlayerHighlight? highlight;

  /// These options with [highlight] in place of the current one.
  PlayerOptions withHighlight(PlayerHighlight? highlight) => PlayerOptions(
    controlsTheme: controlsTheme,
    controls: controls,
    autoHideControls: autoHideControls,
    captions: captions,
    loop: loop,
    pictureInPicture: pictureInPicture,
    airPlay: airPlay,
    ads: ads,
    adCountdown: adCountdown,
    adCountdownSeconds: adCountdownSeconds,
    skipButtons: skipButtons,
    skipButtonTypes: skipButtonTypes,
    preferredAudioLanguage: preferredAudioLanguage,
    preferredSubtitleLanguage: preferredSubtitleLanguage,
    startBitrate: startBitrate,
    keepStartQuality: keepStartQuality,
    highlight: highlight,
  );

  /// These options with the app's audio and subtitle languages.
  PlayerOptions withPreferredLanguages({String? audio, String? subtitles}) =>
      PlayerOptions(
        controlsTheme: controlsTheme,
        controls: controls,
        autoHideControls: autoHideControls,
        captions: captions,
        loop: loop,
        pictureInPicture: pictureInPicture,
        airPlay: airPlay,
        ads: ads,
        adCountdown: adCountdown,
        adCountdownSeconds: adCountdownSeconds,
        skipButtons: skipButtons,
        skipButtonTypes: skipButtonTypes,
        preferredAudioLanguage: audio,
        preferredSubtitleLanguage: subtitles,
        startBitrate: startBitrate,
        keepStartQuality: keepStartQuality,
        highlight: highlight,
      );

  /// These options with [ads] in place of the config's, e.g. once the
  /// viewer's plan has said whether it plays ads.
  PlayerOptions withAds(PlayerAds? ads) => PlayerOptions(
    controlsTheme: controlsTheme,
    controls: controls,
    autoHideControls: autoHideControls,
    captions: captions,
    loop: loop,
    pictureInPicture: pictureInPicture,
    airPlay: airPlay,
    ads: ads,
    adCountdown: adCountdown,
    adCountdownSeconds: adCountdownSeconds,
    skipButtons: skipButtons,
    skipButtonTypes: skipButtonTypes,
    preferredAudioLanguage: preferredAudioLanguage,
    preferredSubtitleLanguage: preferredSubtitleLanguage,
    startBitrate: startBitrate,
    keepStartQuality: keepStartQuality,
    highlight: highlight,
  );

  /// These options with [controlsTheme] in place of the current one, e.g.
  /// once a config that was slow to load has arrived.
  PlayerOptions withControlsTheme(PlayerControlsTheme controlsTheme) =>
      PlayerOptions(
        controlsTheme: controlsTheme,
        controls: controls,
        autoHideControls: autoHideControls,
        captions: captions,
        loop: loop,
        pictureInPicture: pictureInPicture,
        airPlay: airPlay,
        ads: ads,
        adCountdown: adCountdown,
        adCountdownSeconds: adCountdownSeconds,
        skipButtons: skipButtons,
        skipButtonTypes: skipButtonTypes,
        preferredAudioLanguage: preferredAudioLanguage,
        preferredSubtitleLanguage: preferredSubtitleLanguage,
        startBitrate: startBitrate,
        keepStartQuality: keepStartQuality,
        highlight: highlight,
      );

  /// These options with the countdown's switch and length changed; the same
  /// [ads].
  PlayerOptions withAdCountdown(bool adCountdown, int adCountdownSeconds) =>
      PlayerOptions(
        controlsTheme: controlsTheme,
        controls: controls,
        autoHideControls: autoHideControls,
        captions: captions,
        loop: loop,
        pictureInPicture: pictureInPicture,
        airPlay: airPlay,
        ads: ads,
        adCountdown: adCountdown,
        adCountdownSeconds: adCountdownSeconds,
        skipButtons: skipButtons,
        skipButtonTypes: skipButtonTypes,
        preferredAudioLanguage: preferredAudioLanguage,
        preferredSubtitleLanguage: preferredSubtitleLanguage,
        startBitrate: startBitrate,
        keepStartQuality: keepStartQuality,
        highlight: highlight,
      );

  /// These options with [startBitrate] in place of the config's, e.g. the
  /// app's `EYZFlowPlayer.startBitrate`, and [keepStartQuality] when given.
  PlayerOptions withStartBitrate(int? startBitrate, {bool? keepStartQuality}) =>
      PlayerOptions(
        controlsTheme: controlsTheme,
        controls: controls,
        autoHideControls: autoHideControls,
        captions: captions,
        loop: loop,
        pictureInPicture: pictureInPicture,
        airPlay: airPlay,
        ads: ads,
        adCountdown: adCountdown,
        adCountdownSeconds: adCountdownSeconds,
        skipButtons: skipButtons,
        skipButtonTypes: skipButtonTypes,
        preferredAudioLanguage: preferredAudioLanguage,
        preferredSubtitleLanguage: preferredSubtitleLanguage,
        startBitrate: startBitrate,
        keepStartQuality: keepStartQuality ?? this.keepStartQuality,
        highlight: highlight,
      );

  @override
  bool operator ==(Object other) =>
      other is PlayerOptions &&
      other.controlsTheme == controlsTheme &&
      other.controls == controls &&
      other.autoHideControls == autoHideControls &&
      other.captions == captions &&
      other.loop == loop &&
      other.pictureInPicture == pictureInPicture &&
      other.airPlay == airPlay &&
      identical(other.ads, ads) &&
      other.adCountdown == adCountdown &&
      other.adCountdownSeconds == adCountdownSeconds &&
      other.skipButtons == skipButtons &&
      other.skipButtonTypes == skipButtonTypes &&
      other.preferredAudioLanguage == preferredAudioLanguage &&
      other.preferredSubtitleLanguage == preferredSubtitleLanguage &&
      other.startBitrate == startBitrate &&
      other.highlight == highlight;

  @override
  int get hashCode => Object.hash(
    controlsTheme,
    controls,
    autoHideControls,
    captions,
    loop,
    pictureInPicture,
    airPlay,
    ads,
    adCountdown,
    adCountdownSeconds,
    skipButtons,
    skipButtonTypes,
    preferredAudioLanguage,
    preferredSubtitleLanguage,
    startBitrate,
    highlight,
  );
}

/// Only the highlight of the stream plays (`EYZFlowPlayer.playback` set to
/// `EYZFlowPlayback.highlight` on a stream that has one): it starts there,
/// the seek bar covers only the highlight, and at its end playback pauses
/// ([onEnd]) or, with [PlayerOptions.loop], starts it again. No ads, skip
/// buttons, recap, end screen or casting.
@immutable
final class PlayerHighlight {
  const PlayerHighlight(this.signal, {this.muted = true, this.onEnd});

  /// The stream's highlight signal.
  final StreamSignal signal;

  /// Start muted; the viewer can turn the sound on.
  final bool muted;

  /// The highlight played to its end and paused there (not when looping).
  final VoidCallback? onEnd;

  @override
  bool operator ==(Object other) =>
      other is PlayerHighlight &&
      other.signal == signal &&
      other.muted == muted &&
      other.onEnd == onEnd;

  @override
  int get hashCode => Object.hash(signal, muted, onEnd);
}

/// A CSS colour as the dashboard stores it: `#rgb`, `#rgba`, `#rrggbb`,
/// `#rrggbbaa`, `rgb(r,g,b)` or `rgba(r,g,b,a)`. Null for anything else.
Color? parseCssColor(String value) {
  final String s = value.trim().toLowerCase();
  if (s.startsWith('#')) {
    String hex = s.substring(1);
    if (hex.length == 3 || hex.length == 4) {
      hex = hex.split('').map((c) => '$c$c').join();
    }
    if (hex.length != 6 && hex.length != 8) return null;
    final int? v = int.tryParse(hex, radix: 16);
    if (v == null) return null;
    return hex.length == 6
        ? Color(0xFF000000 | v)
        // CSS puts alpha last, Flutter first.
        : Color(((v & 0xFF) << 24) | (v >> 8));
  }
  final RegExpMatch? m = RegExp(
    r'^rgba?\(\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([\d.]+)\s*(?:,\s*([\d.]+%?)\s*)?\)$',
  ).firstMatch(s);
  if (m == null) return null;
  try {
    int channel(String v) => double.parse(v).round().clamp(0, 255);
    double alpha = 1;
    final String? a = m.group(4);
    if (a != null) {
      alpha = a.endsWith('%')
          ? double.parse(a.substring(0, a.length - 1)) / 100
          : double.parse(a);
    }
    return Color.fromARGB(
      (alpha.clamp(0, 1) * 255).round(),
      channel(m.group(1)!),
      channel(m.group(2)!),
      channel(m.group(3)!),
    );
  } on FormatException {
    // `1.2.3` matches the pattern but is no number.
    return null;
  }
}

/// A CSS length in `px` (or a bare number). Null for anything else, e.g.
/// `1rem` or `50%`.
double? parseCssLength(String value) {
  final String s = value.trim().toLowerCase();
  final String number = s.endsWith('px') ? s.substring(0, s.length - 2) : s;
  final double? v = double.tryParse(number.trim());
  return v == null || v < 0 ? null : v;
}
