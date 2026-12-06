import 'dart:async';
import 'dart:ui' as ui;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show ValueListenable;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/language_names.dart';

import '../bloc/player_controls_bloc.dart';
import '../core/thumbnails.dart';
import 'thumbnail_images.dart';
import 'player_policy.dart';
import '../l10n/streaming_l10n.dart';
import 'player_loading_indicator.dart';
import 'player_options.dart';
import '../core/player_config.dart' show PlayerSkipButtonTypes;
import '../signals/stream_signals.dart';
import 'skip_signal_button.dart';
import '../recap/recap_slideshow.dart' show RecapOfferButton;
import 'track_panel.dart';
import 'tv_canvas.dart';

/// How long the overlay takes to fade in or out.
const Duration _fadeDuration = Duration(milliseconds: 250);

/// Draws the subtitles. [bottomInset] is how far up from the bottom of the
/// screen they must stay to clear the controls' bottom bar: its height while
/// the overlay shows, animating back to 0 as it hides.
typedef PlayerCaptionsBuilder =
    Widget Function(BuildContext context, double bottomInset);

/// One selectable row of a track panel: the track to switch to, and the name
/// to show for it. A `null` [trackId] is the subtitles panel's own `Off` row.
typedef _NamedTrack = ({int? trackId, String label});

/// The audio tracks a panel can offer: those whose language code resolves to
/// a name a viewer can read (see [EYZFlowLanguageNames.languageName], which
/// answers `null` for `und`, `zxx` and the untagged renditions EYZFlow emits
/// as `un`).
///
/// Read by the panel, by the button that opens it, and by the D-pad row
/// model, so the three can never disagree — a button that offered an empty
/// panel put a bare title on screen with no row for focus to land on.
List<_NamedTrack> _namedAudioTracks(
  List<PlayerAudioTrack> tracks,
) => <_NamedTrack>[
  for (final PlayerAudioTrack t in tracks)
    if (EYZFlowLanguageNames.languageName(t.language) case final String name)
      (
        trackId: t.trackId,
        label: audioTrackLabel(
          name,
          layout: t.surroundLabel,
          description: t.isAudioDescription,
        ),
      ),
];

/// The text tracks a panel can offer.
///
/// The `Off` row is deliberately not one of them: it belongs to the panel, and
/// a panel that could only ever say "Off" is nothing to offer, which is why
/// the subtitles button hides when this comes back empty.
List<_NamedTrack> _namedTextTracks(
  List<PlayerTextTrack> tracks,
) => <_NamedTrack>[
  for (final PlayerTextTrack t in tracks)
    if (EYZFlowLanguageNames.languageName(t.language) case final String name)
      (trackId: t.trackId, label: t.isSdh ? '$name (SDH)' : name),
];

/// Focus arriving on a control restarts the idle timer, but must never wake a
/// hidden overlay.
///
/// Restoring focus is not viewer input: after the overlay hides, or a track
/// panel closes over the node its rows were focusing, the view puts focus
/// back on a control — and dispatching plain activity there pulled the
/// overlay straight back onto the screen.
void _focusMoved(PlayerControlsBloc bloc) {
  if (bloc.state.visible) bloc.add(const PlayerControlsActivity());
}

/// Every control the overlay can put focus on, grouped into the rows the
/// D-pad walks between.
///
/// Focus on a TV is a grid, not a reading order: the viewer presses down and
/// expects the next band of controls, whatever its horizontal position.
/// Flutter's directional traversal decides that geometrically, which drops
/// controls that do not overlap the source's horizontal extent — the
/// audio/subtitle pair sits far right of the transport, so it was
/// unreachable. These rows are the model instead; traversal only runs
/// *within* a row, where geometry is right.
final class _ControlNodes {
  _ControlNodes();

  final FocusNode back = FocusNode(debugLabel: 'controls.back');
  final FocusNode skipBack = FocusNode(debugLabel: 'controls.skipBack');
  final FocusNode playPause = FocusNode(debugLabel: 'controls.playPause');
  final FocusNode skipForward = FocusNode(debugLabel: 'controls.skipForward');
  final FocusNode audio = FocusNode(debugLabel: 'controls.audio');
  final FocusNode subtitles = FocusNode(debugLabel: 'controls.subtitles');
  final FocusNode progress = FocusNode(debugLabel: 'controls.progress');
  final FocusNode recap = FocusNode(debugLabel: 'controls.recap');
  final FocusNode nextEpisode = FocusNode(debugLabel: 'controls.nextEpisode');
  final FocusNode episodes = FocusNode(debugLabel: 'controls.episodes');

  /// The skip button, focusable only while the overlay is hidden. Not in a
  /// row: the D-pad never walks onto it.
  final FocusNode skipSignal = FocusNode(debugLabel: 'controls.skipSignal');

  /// The Recap button over the video, like [skipSignal].
  final FocusNode recapOffer = FocusNode(debugLabel: 'controls.recapOffer');

  late final List<FocusNode> all = <FocusNode>[
    back,
    skipBack,
    playPause,
    skipForward,
    audio,
    subtitles,
    progress,
    recap,
    nextEpisode,
    episodes,
  ];

  /// The rows as they currently stand on screen, top to bottom: the back
  /// button, the seek bar, and the bottom row with the transport on the left
  /// and the audio/subtitle pair on the right.
  ///
  /// The audio/subtitle pair shrinks, or goes altogether, when a panel would
  /// have nothing to offer — and the D-pad must not walk onto a button that
  /// is not there: focusing a detached node loses focus outright, which reads
  /// as a dead remote until the reclaim net catches it a frame later.
  List<List<FocusNode>> visibleRows({
    required bool hasAudio,
    required bool hasSubtitles,
    bool hasRecap = false,
    bool hasNextEpisode = false,
    bool hasEpisodes = false,
  }) => <List<FocusNode>>[
    <FocusNode>[back],
    <FocusNode>[progress],
    <FocusNode>[
      skipBack,
      playPause,
      skipForward,
      if (hasNextEpisode) nextEpisode,
      if (hasEpisodes) episodes,
      if (hasAudio) audio,
      if (hasSubtitles) subtitles,
      if (hasRecap) recap,
    ],
  ];

  /// Where focus lands when [row] is entered from above or below. Carrying
  /// the column across instead would drop the viewer on skip-back or on a
  /// track button coming down from the seek bar, not on play/pause.
  int entryColumn(List<FocusNode> row) {
    final int transport = row.indexOf(playPause);
    return transport == -1 ? 0 : transport;
  }

  void dispose() {
    for (final FocusNode node in all) {
      node.dispose();
    }
    skipSignal.dispose();
    recapOffer.dispose();
  }
}

/// The recap offered in the TV controls: a Recap button in the bottom row,
/// beside audio and subtitles, and (with [button]) one over the video while
/// the controls are hidden, shaped like the skip button.
@immutable
final class PlayerControlsRecap {
  const PlayerControlsRecap({
    required this.label,
    required this.tooltip,
    required this.onOpen,
    this.button = false,
    this.prominent = false,
  });

  /// The button over the video's text.
  final String label;

  /// The bottom row button's name.
  final String tooltip;
  final VoidCallback onOpen;
  final bool button;
  final bool prominent;

  @override
  bool operator ==(Object other) =>
      other is PlayerControlsRecap &&
      other.label == label &&
      other.tooltip == tooltip &&
      other.button == button &&
      other.prominent == prominent;

  @override
  int get hashCode => Object.hash(label, tooltip, button, prominent);
}

/// The episode controls in the TV bottom row (EYF-557): Next episode, which
/// shows the next episode's card while it has focus, and Episodes, which
/// opens the panel.
@immutable
final class PlayerControlsEpisodes {
  const PlayerControlsEpisodes({
    this.next,
    this.onNext,
    this.onOpen,
    required this.nextLabel,
    required this.episodesLabel,
  });

  /// The next episode's card; null without one (no Next episode button).
  final PlayerControlsNextEpisode? next;
  final VoidCallback? onNext;

  /// Opens the Episodes panel; null shows no Episodes button.
  final VoidCallback? onOpen;
  final String nextLabel;
  final String episodesLabel;

  bool get hasNext => next != null && onNext != null;
  bool get hasPanel => onOpen != null;

  @override
  bool operator ==(Object other) =>
      other is PlayerControlsEpisodes &&
      other.next == next &&
      (other.onNext == null) == (onNext == null) &&
      (other.onOpen == null) == (onOpen == null) &&
      other.nextLabel == nextLabel &&
      other.episodesLabel == episodesLabel;

  @override
  int get hashCode => Object.hash(
    next,
    onNext == null,
    onOpen == null,
    nextLabel,
    episodesLabel,
  );
}

/// What the Next episode card shows.
@immutable
final class PlayerControlsNextEpisode {
  const PlayerControlsNextEpisode({
    required this.badge,
    required this.title,
    this.image,
    this.description,
  });

  /// "S1 E4".
  final String badge;
  final String title;
  final Uri? image;
  final String? description;

  @override
  bool operator ==(Object other) =>
      other is PlayerControlsNextEpisode &&
      other.badge == badge &&
      other.title == title &&
      other.image == image &&
      other.description == description;

  @override
  int get hashCode => Object.hash(badge, title, image, description);
}

/// The TV player controls overlay: an auto-hiding transport, a scrubbable
/// progress bar, and audio/subtitle pickers, all driven by
/// [PlayerControlsBloc] and the TV remote (Samsung on Tizen, Android TV
/// elsewhere).
class PlayerControls extends StatefulWidget {
  const PlayerControls({
    super.key,
    required this.title,
    this.onBack,
    this.thumbnailsUrl,
    this.thumbnailLoader,
    this.theme = const PlayerControlsTheme(),
    this.showControls = true,
    this.signal,
    this.onSkipSignal,
    this.skipButton = true,
    this.skipButtonTypes = const PlayerSkipButtonTypes(),
    this.captionsBuilder,
    this.recap,
    this.episodes,
    this.suspended = false,
  });

  /// The recap offered now; null offers none.
  final PlayerControlsRecap? recap;

  /// Next episode and Episodes; null on a film.
  final PlayerControlsEpisodes? episodes;

  /// Something over the controls owns the remote (the recap): no key, no
  /// Back, no focus.
  final bool suspended;

  final String title;
  final VoidCallback? onBack;

  /// The stream's WebVTT thumbnail track. While a skip previews or the bar
  /// is dragged, the frame of the previewed time shows above the thumb.
  /// Absent, or failing to load, the bar works as before.
  final Uri? thumbnailsUrl;

  /// Loads [thumbnailsUrl]; [ThumbnailLoader.shared] when null. A test seam.
  final ThumbnailLoader? thumbnailLoader;

  /// Colours and radius, from a player config's theme.
  final PlayerControlsTheme theme;

  /// False shows no overlay (a player config's `controls: false`): Back
  /// closes the player, media keys play, pause and skip, and left/right skip.
  final bool showControls;

  /// The intro, recap or credits signal playback is in. While there is one
  /// and the overlay is hidden, a "Skip …" button shows and holds focus, so OK
  /// sends [onSkipSignal]; any other key wakes the overlay as before, with
  /// focus back on the transport.
  final ValueListenable<StreamSignal?>? signal;
  final VoidCallback? onSkipSignal;

  /// False shows no skip button and leaves OK as it was (a player config's
  /// `skipButtons: false`).
  final bool skipButton;

  /// Which signal types get the button (a player config's
  /// `skipButtonTypes`): by default all but the closing credits.
  final PlayerSkipButtonTypes skipButtonTypes;

  /// The subtitles, drawn over the video and the overlay's gradient but under
  /// the track panels, and kept above the bottom bar while it shows so the
  /// progress bar never covers them. Null draws none (the player draws its
  /// own).
  final PlayerCaptionsBuilder? captionsBuilder;

  /// The signal OK skips right now, if any.
  StreamSignal? get _skippable {
    final StreamSignal? current = skipButton && onSkipSignal != null
        ? signal?.value
        : null;
    return current != null && skipButtonTypes.allows(current.type)
        ? current
        : null;
  }

  @override
  State<PlayerControls> createState() => _PlayerControlsState();
}

class _PlayerControlsState extends State<PlayerControls> {
  final _ControlNodes _nodes = _ControlNodes();

  /// The last state the focus listener saw, so it reacts to a transition
  /// rather than only a destination.
  late PlayerControlsState _previous;

  /// The film's thumbnail images, downloaded once the track loads.
  ThumbnailImages? _thumbnails;

  /// The bottom bar's laid-out height, which the captions are lifted by while
  /// the overlay shows. It changes with the track buttons coming and going.
  double _bottomBarHeight = 0;

  void _onBottomBarHeight(double height) {
    if (mounted && height != _bottomBarHeight) {
      setState(() => _bottomBarHeight = height);
    }
  }

  /// The captions at [bottomInset], eased there so they move with the
  /// overlay's fade rather than jump.
  Widget? _captions(double bottomInset) {
    final PlayerCaptionsBuilder? builder = widget.captionsBuilder;
    if (builder == null) return null;
    return IgnorePointer(
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: bottomInset),
        duration: _fadeDuration,
        curve: Curves.easeOut,
        builder: (BuildContext context, double inset, Widget? _) =>
            builder(context, inset),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _previous = context.read<PlayerControlsBloc>().state;
    // A bloc that starts hidden has nothing to fade out first.
    _fullyHidden = !_previous.visible;
    unawaited(_loadThumbnails());
    FocusManager.instance.addListener(_onFocusChanged);
    widget.signal?.addListener(_onSignalChanged);
    // The first frame has no render objects to focus yet.
    // The first frame has no render objects to focus yet. Taken whether or
    // not the overlay starts hidden, so the remote reaches it even when the
    // host had focus elsewhere.
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusPlayPause());
  }

  @override
  void didUpdateWidget(PlayerControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.signal, widget.signal)) {
      oldWidget.signal?.removeListener(_onSignalChanged);
      widget.signal?.addListener(_onSignalChanged);
    }
    // The Recap button over the video came or went, or the recap closed.
    if ((oldWidget.recap?.button ?? false) != (widget.recap?.button ?? false) ||
        (oldWidget.suspended && !widget.suspended)) {
      _onSignalChanged();
    }
    // A Recap button in the bottom row that goes away takes focus with it.
    if (oldWidget.recap != null &&
        widget.recap == null &&
        _nodes.recap.hasFocus) {
      _focusPlayPause();
    }
    // So does an episode button.
    if ((!(widget.episodes?.hasNext ?? false) && _nodes.nextEpisode.hasFocus) ||
        (!(widget.episodes?.hasPanel ?? false) && _nodes.episodes.hasFocus)) {
      _focusPlayPause();
    }
  }

  @override
  void dispose() {
    widget.signal?.removeListener(_onSignalChanged);
    FocusManager.instance.removeListener(_onFocusChanged);
    _nodes.dispose();
    _thumbnails?.dispose();
    super.dispose();
  }

  Future<void> _loadThumbnails() async {
    final Uri? url = widget.thumbnailsUrl;
    if (url == null) return;
    final ThumbnailLoader loader =
        widget.thumbnailLoader ?? ThumbnailLoader.shared;
    final ThumbnailTrack? track = await loader.load(url);
    if (!mounted || track == null) return;
    final ThumbnailImages images = ThumbnailImages(track, loader: loader);
    setState(() => _thumbnails = images);
    // In the background: the bar shows the track's frames as they arrive.
    unawaited(images.preload());
  }

  void _focusPlayPause() {
    if (mounted) _nodes.playPause.requestFocus();
  }

  /// Whether focus is the overlay's to move: on one of its controls, or on
  /// nothing (a scope). Focus elsewhere — the end screen, an app's own
  /// overlay — is left alone.
  bool get _focusIsOurs {
    final FocusNode? focused = FocusManager.instance.primaryFocus;
    return focused == null ||
        identical(focused, FocusScope.of(context)) ||
        _nodes.all.contains(focused) ||
        identical(focused, _nodes.skipSignal) ||
        identical(focused, _nodes.recapOffer);
  }

  /// Where focus rests while the overlay is hidden: the skip button while
  /// there is a signal to skip, else the transport.
  void _focusWhileHidden() {
    if (!mounted || !_focusIsOurs) return;
    if (widget._skippable != null && _nodes.skipSignal.context != null) {
      _nodes.skipSignal.requestFocus();
    } else if (_recapButtonShown && _nodes.recapOffer.context != null) {
      _nodes.recapOffer.requestFocus();
    } else {
      _focusPlayPause();
    }
  }

  /// A signal starting or ending while the overlay is hidden moves focus onto
  /// the skip button or back to the transport, once the button is (or is no
  /// longer) in the tree.
  void _onSignalChanged() {
    if (!mounted || !_fullyHidden || widget.suspended) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _fullyHidden && !widget.suspended) _focusWhileHidden();
    });
  }

  /// Puts focus back on a control whenever it lands nowhere.
  ///
  /// Removing a focused node — a track panel closing, the transport
  /// rebuilding — drops primary focus onto the enclosing scope, which is not
  /// a control: the remote then appears dead until the viewer stumbles onto
  /// something. A scope holding primary focus is exactly that state, and the
  /// only one worth reclaiming; a real control elsewhere (a dialog over the
  /// player) is left alone.
  void _onFocusChanged() {
    if (!mounted) return;
    final FocusNode? focused = FocusManager.instance.primaryFocus;
    if (focused != null && focused is! FocusScopeNode) return;
    final PlayerControlsState state = context.read<PlayerControlsBloc>().state;
    // A panel owns focus through its own rows, which the row model does not
    // know about.
    if (state.activePanel != PlayerPanel.none) return;
    // Deferred: requesting focus from inside a focus notification re-enters
    // this listener. By the next frame the tree has settled, so the check is
    // repeated there and only a still-empty focus is reclaimed.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final FocusNode? settled = FocusManager.instance.primaryFocus;
      // Only the scope the controls live in: another scope with focus (the
      // end screen's, an app overlay's) is not a lost focus.
      if (settled == null || identical(settled, FocusScope.of(context))) {
        _focusPlayPause();
      }
    });
  }

  /// Where focus currently sits, as `(row, column)`, or `null` when it has
  /// left the overlay entirely.
  (int, int)? _locateFocus(List<List<FocusNode>> rows) {
    final FocusNode? focused = FocusManager.instance.primaryFocus;
    if (focused == null) return null;
    for (int row = 0; row < rows.length; row++) {
      final int column = rows[row].indexOf(focused);
      if (column != -1) return (row, column);
    }
    return null;
  }

  /// Moves focus one row up or down, landing on that row's entry control.
  void _moveRow(List<List<FocusNode>> rows, int delta) {
    final (int, int)? location = _locateFocus(rows);
    if (location == null) {
      // Focus was lost — this is the net that keeps a control always lit.
      _focusPlayPause();
      return;
    }
    final int row = (location.$1 + delta).clamp(0, rows.length - 1);
    if (row == location.$1) return;
    rows[row][_nodes.entryColumn(rows[row])].requestFocus();
  }

  /// Moves focus left or right inside the current row, stopping at its ends.
  ///
  /// The row model owns this too rather than deferring to Flutter's
  /// directional traversal: that searches the enclosing focus *scope*, which
  /// a [FocusTraversalGroup] does not bound, so a press at the end of a row
  /// would jump to whatever sits nearest in that direction anywhere on
  /// screen.
  void _moveColumn(List<List<FocusNode>> rows, int delta) {
    final (int, int)? location = _locateFocus(rows);
    if (location == null) {
      _focusPlayPause();
      return;
    }
    final List<FocusNode> row = rows[location.$1];
    final int column = (location.$2 + delta).clamp(0, row.length - 1);
    if (column == location.$2) return;
    row[column].requestFocus();
  }

  /// Handles the arrow keys the row model owns, and reports whether it did.
  ///
  /// Anything it declines falls through to Flutter's own traversal, which is
  /// what moves focus left and right inside a row.
  bool _handleArrow(LogicalKeyboardKey key, PlayerControlsBloc bloc) {
    final PlayerControlsState state = bloc.state;
    final bool isLeft = key == LogicalKeyboardKey.arrowLeft;
    final bool isRight = key == LogicalKeyboardKey.arrowRight;

    // Hidden, an arrow only wakes the overlay — the caller has already
    // dispatched that activity. Scrubbing belongs to the progress bar, so
    // the press is consumed here rather than also moving focus on the way in;
    // revealing the overlay puts focus on the transport regardless.
    if (!state.visible) return true;

    // An open panel is a vertical list of its own; leave it to traversal.
    if (state.activePanel != PlayerPanel.none) return false;

    final List<List<FocusNode>> rows = _nodes.visibleRows(
      hasAudio: _namedAudioTracks(state.audioTracks).isNotEmpty,
      hasSubtitles: _namedTextTracks(state.textTracks).isNotEmpty,
      hasRecap: widget.recap != null,
      hasNextEpisode: widget.episodes?.hasNext ?? false,
      hasEpisodes: widget.episodes?.hasPanel ?? false,
    );

    if (key == LogicalKeyboardKey.arrowUp) {
      _moveRow(rows, -1);
      return true;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveRow(rows, 1);
      return true;
    }
    if (!isLeft && !isRight) return false;
    // On the progress row the arrows are the scrub control.
    if (_nodes.progress.hasFocus) {
      bloc.add(PlayerControlsSkipBy(isRight ? 1 : -1));
      return true;
    }
    _moveColumn(rows, isRight ? 1 : -1);
    return true;
  }

  /// Keeps a control lit across the state changes that used to drop focus:
  /// the overlay reappearing, and a track panel closing over the nodes its
  /// rows were focusing.
  void _restoreFocus(PlayerControlsState previous, PlayerControlsState state) {
    if (!previous.visible && state.visible) {
      // Reappearing resets to the transport, the control a viewer expects to
      // press first.
      if (_fullyHidden) setState(() => _fullyHidden = false);
      _focusPlayPause();
      return;
    }
    if (previous.visible && !state.visible) {
      // The reset to the transport waits for the fade to finish: moving focus
      // now shows the halo jumping across a still-visible overlay. See the
      // AnimatedOpacity's onEnd below.
      return;
    }
    if (previous.activePanel != PlayerPanel.none &&
        state.activePanel == PlayerPanel.none) {
      // The panel's own rows held focus and have just left the tree.
      final FocusNode opener = previous.activePanel == PlayerPanel.audio
          ? _nodes.audio
          : _nodes.subtitles;
      opener.requestFocus();
    }
  }

  /// How much the overlay is drawn larger than its layout: see [TvCanvas].
  double _scale = 1;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        _scale = TvCanvas.scaleFor(constraints);
        return _build(context);
      },
    );
  }

  Widget _build(BuildContext context) {
    final bloc = context.read<PlayerControlsBloc>();
    if (!widget.showControls) {
      final Widget remote = _BareRemote(
        bloc: bloc,
        onBack: () => _leave(context),
        skipSignal: _skipSignalWhileHidden,
        skipButton: _skipButton(),
        scale: _scale,
      );
      final Widget? captions = _captions(0);
      if (captions == null) return remote;
      return Stack(fit: StackFit.expand, children: <Widget>[captions, remote]);
    }
    return _ThemeScope(theme: widget.theme, child: _buildOverlay(bloc));
  }

  /// The skip button on its own canvas, so it scales with the overlay.
  Widget? _scaledSkipButton() {
    final Widget? button = _skipButton();
    if (button == null) return null;
    return TvCanvas(
      scale: _scale,
      child: Stack(fit: StackFit.expand, children: <Widget>[button]),
    );
  }

  Widget _buildOverlay(PlayerControlsBloc bloc) {
    return BlocConsumer<PlayerControlsBloc, PlayerControlsState>(
      listenWhen: (previous, current) =>
          previous.visible != current.visible ||
          previous.activePanel != current.activePanel,
      listener: (context, state) {
        final PlayerControlsState previous = _previous;
        _previous = state;
        _restoreFocus(previous, state);
      },
      builder: (context, state) {
        // Android — Android TV included — delivers the Back button as a
        // navigation pop, not as a key event: it never reaches the
        // `goBack`/`escape` branch below, so it popped the whole player even
        // with a track panel open. Tizen sends a real key, which is why the
        // ladder only worked there. Both now run the same one.
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (bool didPop, Object? result) {
            // The recap over the controls serves Back itself.
            if (didPop || widget.suspended) return;
            _handleBack(context, bloc);
          },
          child: ExcludeFocus(
            excluding: widget.suspended,
            child: _RemoteListener(
              isVisible: state.visible,
              onActivity: () => bloc.add(const PlayerControlsActivity()),
              onPlayPause: () =>
                  bloc.add(const PlayerControlsPlayPauseToggled()),
              onSkipForward: () => bloc.add(const PlayerControlsSkipBy(1)),
              onSkipBackward: () => bloc.add(const PlayerControlsSkipBy(-1)),
              onBack: () => _handleBack(context, bloc),
              onArrow: (LogicalKeyboardKey key) => _handleArrow(key, bloc),
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  // With the overlay off screen there is no elapsed time to sit
                  // beside, and a stall would otherwise show nothing at all.
                  if (state.isBuffering && _fullyHidden)
                    const Center(child: PlayerLoadingIndicator(isTv: true)),
                  TvCanvas(
                    scale: _scale,
                    child: IgnorePointer(
                      ignoring: !state.visible,
                      child: AnimatedOpacity(
                        opacity: state.visible ? 1 : 0,
                        duration: _fadeDuration,
                        onEnd: () {
                          if (!mounted || state.visible || _fullyHidden) return;
                          setState(() => _fullyHidden = true);
                          // Only now: the overlay is off screen, so the focus
                          // move cannot be seen.
                          _focusWhileHidden();
                        },
                        child: _ControlsScaffold(
                          title: widget.title,
                          onBack: widget.onBack,
                          nodes: _nodes,
                          thumbnails: _thumbnails,
                          onBottomBarHeight: _onBottomBarHeight,
                          recap: widget.recap,
                          episodes: widget.episodes,
                        ),
                      ),
                    ),
                  ),
                  // Not scaled: the player sizes its subtitles for the screen.
                  // Only the lift is, as the bar's height is laid out on the
                  // overlay's canvas.
                  ?_captions(state.visible ? _bottomBarHeight * _scale : 0),
                  if (state.activePanel != PlayerPanel.none)
                    TvCanvas(
                      scale: _scale,
                      child: _TrackPanel(panel: state.activePanel),
                    ),
                  if (!state.visible) ?_scaledSkipButton(),
                  if (!state.visible && widget._skippable == null)
                    ?_scaledRecapButton(),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Whether the Recap button over the video shows (the controls hidden, no
  /// skip button).
  bool get _recapButtonShown =>
      (widget.recap?.button ?? false) &&
      widget._skippable == null &&
      !widget.suspended;

  /// The Recap button over the video, on the overlay's canvas, holding focus
  /// while the controls are hidden so OK opens the recap.
  Widget? _scaledRecapButton() {
    final PlayerControlsRecap? recap = widget.recap;
    if (recap == null || !recap.button || widget.suspended) return null;
    return TvCanvas(
      scale: _scale,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          RecapOfferButton(
            key: ValueKey<PlayerControlsRecap>(recap),
            label: recap.label,
            tooltip: recap.tooltip,
            prominent: recap.prominent,
            theme: widget.theme,
            remote: true,
            focusNode: _nodes.recapOffer,
            bottom: skipSignalButtonBottom,
            onPressed: recap.onOpen,
          ),
        ],
      ),
    );
  }

  /// True once the overlay has finished fading out — not merely once the
  /// state says hidden. Anything that would be seen mid-fade waits for this.
  bool _fullyHidden = false;

  /// OK while the overlay is hidden: skips the signal playback is in, and
  /// reports whether there was one.
  bool _skipSignalWhileHidden() {
    if (widget._skippable == null) return false;
    widget.onSkipSignal!();
    return true;
  }

  /// The skip button as the focused control, for while the overlay is
  /// hidden; null without a signal source or with the button switched off.
  Widget? _skipButton() {
    final ValueListenable<StreamSignal?>? signal = widget.signal;
    final VoidCallback? onSkip = widget.onSkipSignal;
    if (!widget.skipButton || signal == null || onSkip == null) return null;
    return SkipSignalButton(
      signal: signal,
      onSkip: onSkip,
      theme: widget.theme,
      remote: true,
      focusNode: _nodes.skipSignal,
      types: widget.skipButtonTypes,
    );
  }

  /// Set while a Back press is being served, and cleared on the next frame,
  /// so the second delivery of the same press is ignored.
  bool _backServed = false;

  /// Walks one rung down the dismiss ladder: a track panel first, then the
  /// overlay, then the player itself.
  ///
  /// Android TV delivers one Back press twice — as a `goBack` key event and
  /// as a route pop — and taking a rung for each dismissed the panel and the
  /// overlay together. Both deliveries land between the same pair of frames,
  /// so the first serves the press and the second is dropped. Tizen, which
  /// sends only the key, is unaffected.
  // ponytail: two genuine presses within one frame (~16 ms) would coalesce
  // into one. If a remote ever repeats that fast, pairing key down/up is the
  // upgrade.
  void _handleBack(BuildContext context, PlayerControlsBloc bloc) {
    if (_backServed) return;
    _backServed = true;
    SchedulerBinding.instance.addPostFrameCallback((_) => _backServed = false);

    final PlayerControlsState state = bloc.state;
    // A track panel is dismissed by Back exactly as OK dismisses it, and
    // neither touches the player.
    if (state.activePanel != PlayerPanel.none) {
      bloc.add(const PlayerControlsPanelClosed());
      return;
    }
    if (state.visible) {
      bloc.add(const PlayerControlsHideRequested());
      return;
    }
    _leave(context);
  }

  void _leave(BuildContext context) {
    final VoidCallback? onBack = widget.onBack;
    if (onBack != null) {
      onBack();
    } else {
      // pop, not maybePop: maybePop consults the PopScope above and would
      // hand the press straight back to this method.
      Navigator.of(context).pop();
    }
  }
}

/// The overlay's [PlayerControlsTheme], for the widgets inside it.
class _ThemeScope extends InheritedWidget {
  const _ThemeScope({required this.theme, required super.child});

  final PlayerControlsTheme theme;

  static PlayerControlsTheme of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ThemeScope>()?.theme ??
      const PlayerControlsTheme();

  @override
  bool updateShouldNotify(_ThemeScope old) => old.theme != theme;
}

/// The remote without an overlay, for a config with `controls: false`.
class _BareRemote extends StatelessWidget {
  const _BareRemote({
    required this.bloc,
    required this.onBack,
    required this.skipSignal,
    this.skipButton,
    this.scale = 1,
  });

  final PlayerControlsBloc bloc;
  final VoidCallback onBack;

  /// The overlay's [TvCanvas] scale, for the skip button.
  final double scale;

  /// OK first offers this the press: true when it skipped a signal.
  final bool Function() skipSignal;

  /// Shown over the video, where the overlay would be.
  final Widget? skipButton;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) onBack();
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: (FocusNode node, KeyEvent event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          final LogicalKeyboardKey key = event.logicalKey;
          if (key == LogicalKeyboardKey.goBack ||
              key == LogicalKeyboardKey.escape) {
            onBack();
            return KeyEventResult.handled;
          }
          if ((key == LogicalKeyboardKey.select ||
                  key == LogicalKeyboardKey.enter) &&
              skipSignal()) {
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.mediaPlay ||
              key == LogicalKeyboardKey.mediaPause ||
              key == LogicalKeyboardKey.mediaPlayPause ||
              key == LogicalKeyboardKey.select ||
              key == LogicalKeyboardKey.enter) {
            bloc.add(const PlayerControlsPlayPauseToggled());
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.mediaFastForward ||
              key == LogicalKeyboardKey.arrowRight) {
            bloc.add(const PlayerControlsSkipBy(1));
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.mediaRewind ||
              key == LogicalKeyboardKey.arrowLeft) {
            bloc.add(const PlayerControlsSkipBy(-1));
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: TvCanvas(
          scale: scale,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[const SizedBox.expand(), ?skipButton],
          ),
        ),
      ),
    );
  }
}

/// Wraps the overlay in a [FocusableActionDetector] that turns TV-remote
/// keys into Bloc events. Any key wakes the overlay; media keys and D-pad
/// left/right act even while hidden. System keys are never intercepted.
class _RemoteListener extends StatelessWidget {
  const _RemoteListener({
    required this.isVisible,
    required this.onArrow,
    required this.onActivity,
    required this.onPlayPause,
    required this.onSkipForward,
    required this.onSkipBackward,
    required this.onBack,
    required this.child,
  });

  /// Whether the overlay is currently on screen. While it is, arrow keys
  /// belong to focus traversal; while it is hidden there is nothing to
  /// traverse, so they seek.
  final bool isVisible;

  /// Offered every arrow key. Returns true when the row model consumed it;
  /// false lets Flutter's traversal move focus within the row.
  final bool Function(LogicalKeyboardKey) onArrow;
  final VoidCallback onActivity;
  final VoidCallback onPlayPause;
  final VoidCallback onSkipForward;
  final VoidCallback onSkipBackward;
  final VoidCallback onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Focus(
      onKeyEvent: (FocusNode node, KeyEvent event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final LogicalKeyboardKey key = event.logicalKey;

        // Never swallow system keys.
        if (key == LogicalKeyboardKey.audioVolumeUp ||
            key == LogicalKeyboardKey.audioVolumeDown ||
            key == LogicalKeyboardKey.audioVolumeMute ||
            key == LogicalKeyboardKey.power) {
          return KeyEventResult.ignored;
        }

        if (key == LogicalKeyboardKey.goBack ||
            key == LogicalKeyboardKey.escape) {
          onBack();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.mediaPlay ||
            key == LogicalKeyboardKey.mediaPause ||
            key == LogicalKeyboardKey.mediaPlayPause) {
          onActivity();
          onPlayPause();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.mediaFastForward) {
          onActivity();
          onSkipForward();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.mediaRewind) {
          onActivity();
          onSkipBackward();
          return KeyEventResult.handled;
        }

        // Arrows go to the row model first: it owns up/down between rows and
        // the scrub on the progress row, and declines the rest so traversal
        // can move focus left and right within a row.
        if (key == LogicalKeyboardKey.arrowUp ||
            key == LogicalKeyboardKey.arrowDown ||
            key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight) {
          onActivity();
          return onArrow(key) ? KeyEventResult.handled : KeyEventResult.ignored;
        }

        // Wake the overlay on any other key, then let focus traversal /
        // ActivateIntent handle it normally.
        onActivity();
        return KeyEventResult.ignored;
      },
      child: child,
    );
  }
}

class _ControlsScaffold extends StatelessWidget {
  const _ControlsScaffold({
    required this.title,
    required this.onBack,
    required this.nodes,
    required this.onBottomBarHeight,
    this.thumbnails,
    this.recap,
    this.episodes,
  });

  final String title;
  final VoidCallback? onBack;
  final _ControlNodes nodes;
  final ThumbnailImages? thumbnails;
  final ValueChanged<double> onBottomBarHeight;
  final PlayerControlsRecap? recap;
  final PlayerControlsEpisodes? episodes;

  @override
  Widget build(BuildContext context) {
    final Color bar = _ThemeScope.of(context).barColor;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            // The top is lighter than the bottom, where the controls sit.
            bar.withValues(alpha: bar.a * 0.7),
            bar.withValues(alpha: 0),
            bar.withValues(alpha: 0),
            // Soft: the glass panel carries the controls, this only keeps a
            // bright picture from glaring around it.
            bar.withValues(alpha: bar.a * 0.45),
          ],
          stops: const <double>[0, 0.3, 0.6, 1],
        ),
      ),
      child: Column(
        children: <Widget>[
          _TopBar(title: title, onBack: onBack, nodes: nodes),
          const Spacer(),
          _HeightReporter(
            onHeight: onBottomBarHeight,
            child: _BottomBar(
              nodes: nodes,
              thumbnails: thumbnails,
              recap: recap,
              episodes: episodes,
            ),
          ),
        ],
      ),
    );
  }
}

/// The overlay's edge margin: the title, seek bar and buttons line up on it.
const double _edge = 32;

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.title,
    required this.onBack,
    required this.nodes,
  });

  final String title;
  final VoidCallback? onBack;
  final _ControlNodes nodes;

  @override
  Widget build(BuildContext context) {
    final bloc = context.read<PlayerControlsBloc>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(_edge, 24, _edge, 0),
      child: Row(
        children: <Widget>[
          _FocusIconButton(
            focusNode: nodes.back,
            icon: Icons.chevron_left,
            semanticLabel: streamingL10n.back,
            onPressed: () {
              if (onBack != null) {
                onBack!();
              } else {
                Navigator.of(context).maybePop();
              }
            },
            onFocused: () => _focusMoved(bloc),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _ThemeScope.of(context).textColor,
                fontSize: 24,
                height: 1.15,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                shadows: const <Shadow>[
                  Shadow(blurRadius: 12, color: Color(0x66000000)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Back, play/pause and forward, bottom left. They step aside while the
/// viewer is looking for a frame (a drag, or a skip previewed from the seek
/// bar), so only the seek bar and its thumbnail hold the eye.
class _Transport extends StatelessWidget {
  const _Transport({required this.nodes});

  final _ControlNodes nodes;

  @override
  Widget build(BuildContext context) {
    final bloc = context.read<PlayerControlsBloc>();
    return BlocBuilder<PlayerControlsBloc, PlayerControlsState>(
      buildWhen: (a, b) =>
          a.isPlaying != b.isPlaying || a.hidesMiddleRow != b.hidesMiddleRow,
      builder: (context, state) {
        final bool hidden = state.hidesMiddleRow;
        return IgnorePointer(
          ignoring: hidden,
          child: AnimatedOpacity(
            key: const Key('player_controls_middle_row'),
            opacity: hidden ? 0 : 1,
            duration: const Duration(milliseconds: 200),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                _FocusIconButton(
                  key: const Key('player_controls_skip_back'),
                  focusNode: nodes.skipBack,
                  // The real step is 15 s. Material has no replay_15, so we use the
                  // closest glyph (replay_10) and keep the accurate count in the
                  // label rather than implying a 10 s step in the icon.
                  icon: Icons.replay_10,
                  semanticLabel: streamingL10n.rewind15Seconds,
                  onPressed: () => bloc.add(
                    const PlayerControlsSkipBy(-1, fromSkipButton: true),
                  ),
                  onFocused: () => _focusMoved(bloc),
                ),
                const SizedBox(width: 12),
                _FocusIconButton(
                  key: const Key('player_controls_play_pause'),
                  focusNode: nodes.playPause,
                  icon: state.isPlaying
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                  semanticLabel: state.isPlaying
                      ? streamingL10n.pause
                      : streamingL10n.play,
                  diameter: 56,
                  size: 32,
                  primary: true,
                  onPressed: () =>
                      bloc.add(const PlayerControlsPlayPauseToggled()),
                  onFocused: () => _focusMoved(bloc),
                ),
                const SizedBox(width: 12),
                _FocusIconButton(
                  key: const Key('player_controls_skip_forward'),
                  focusNode: nodes.skipForward,
                  // 15 s step; Material has no forward_15, so forward_10 is the
                  // closest glyph and the label carries the accurate count.
                  icon: Icons.forward_10,
                  semanticLabel: streamingL10n.forward15Seconds,
                  onPressed: () => bloc.add(
                    const PlayerControlsSkipBy(1, fromSkipButton: true),
                  ),
                  onFocused: () => _focusMoved(bloc),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.nodes,
    this.thumbnails,
    this.recap,
    this.episodes,
  });

  final _ControlNodes nodes;
  final ThumbnailImages? thumbnails;
  final PlayerControlsRecap? recap;
  final PlayerControlsEpisodes? episodes;

  @override
  Widget build(BuildContext context) {
    final bloc = context.read<PlayerControlsBloc>();
    final PlayerControlsTheme theme = _ThemeScope.of(context);
    final TextStyle timeStyle = TextStyle(
      color: theme.textColor.withValues(alpha: theme.textColor.a * 0.85),
      fontSize: 13,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
    return Padding(
      // The panel's outer edge lines up with the title above it.
      padding: const EdgeInsets.fromLTRB(_edge, 0, _edge, 24),
      child: _GlassPanel(
        child: Padding(
          // The slider insets its track by the thumb's halo, so the panel's
          // inner padding is that much less on the sides.
          padding: const EdgeInsets.fromLTRB(
            _panelPadding - _ProgressSlider.inset,
            10,
            _panelPadding - _ProgressSlider.inset,
            16,
          ),
          child: BlocBuilder<PlayerControlsBloc, PlayerControlsState>(
            builder: (context, state) {
              // A button whose panel would have nothing to offer is not shown:
              // one language still is, so the viewer can see what is playing.
              final bool hasAudio = _namedAudioTracks(
                state.audioTracks,
              ).isNotEmpty;
              final bool hasSubtitles = _namedTextTracks(
                state.textTracks,
              ).isNotEmpty;
              final Duration remaining = state.duration > state.position
                  ? state.duration - state.position
                  : Duration.zero;
              final PlayerControlsEpisodes? series = episodes;
              final bool hasNext = series?.hasNext ?? false;
              final bool hasPanel = series?.hasPanel ?? false;
              final Widget bar = Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  // The time played and the time left either side of the bar.
                  Row(
                    children: <Widget>[
                      const SizedBox(width: _ProgressSlider.inset),
                      Text(_format(state.position), style: timeStyle),
                      // Beside the elapsed time, where the eye already is after reading
                      // the thumb, not on the transport below it.
                      if (state.isBuffering) ...<Widget>[
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: theme.textColor,
                          ),
                        ),
                      ],
                      Expanded(
                        child: _ProgressSlider(
                          focusNode: nodes.progress,
                          position: state.position,
                          duration: state.duration,
                          thumbnails: thumbnails,
                          previewing: state.isPreviewing,
                          onActivate: () =>
                              bloc.add(const PlayerControlsSeekBarActivated()),
                          onChangeStart: (_) =>
                              bloc.add(const PlayerControlsScrubStarted()),
                          onChangeEnd: (value) => bloc.add(
                            PlayerControlsScrubEnded(
                              Duration(milliseconds: value.round()),
                            ),
                          ),
                        ),
                      ),
                      Text(
                        streamingL10n.remainingTime(_format(remaining)),
                        style: timeStyle,
                      ),
                      const SizedBox(width: _ProgressSlider.inset),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: _ProgressSlider.inset,
                    ),
                    // Back, play and forward in the middle; the series,
                    // language and recap buttons on the right.
                    child: Row(
                      children: <Widget>[
                        const Expanded(child: SizedBox.shrink()),
                        _Transport(nodes: nodes),
                        Expanded(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: <Widget>[
                              if (hasNext)
                                _FocusIconButton(
                                  key: const Key(
                                    'player_controls_next_episode',
                                  ),
                                  focusNode: nodes.nextEpisode,
                                  icon: Icons.skip_next_rounded,
                                  semanticLabel:
                                      '${series!.nextLabel}: ${series.next!.badge} ${series.next!.title}'
                                          .trim(),
                                  onPressed: series.onNext!,
                                  onFocused: () => _focusMoved(bloc),
                                ),
                              if (hasNext && hasPanel)
                                const SizedBox(width: 12),
                              if (hasPanel)
                                _FocusIconButton(
                                  key: const Key('player_controls_episodes'),
                                  focusNode: nodes.episodes,
                                  icon: Icons.video_library_outlined,
                                  semanticLabel: series!.episodesLabel,
                                  onPressed: series.onOpen!,
                                  onFocused: () => _focusMoved(bloc),
                                ),
                              if ((hasNext || hasPanel) &&
                                  (hasAudio || hasSubtitles))
                                const SizedBox(width: 12),
                              if (hasAudio)
                                _FocusIconButton(
                                  key: const Key('player_controls_audio'),
                                  focusNode: nodes.audio,
                                  icon: Icons.graphic_eq_rounded,
                                  semanticLabel: streamingL10n.audio,
                                  onPressed: () => bloc.add(
                                    const PlayerControlsPanelOpened(
                                      PlayerPanel.audio,
                                    ),
                                  ),
                                  onFocused: () => _focusMoved(bloc),
                                ),
                              if (hasAudio && hasSubtitles)
                                const SizedBox(width: 12),
                              if (hasSubtitles)
                                _FocusIconButton(
                                  key: const Key('player_controls_subtitles'),
                                  focusNode: nodes.subtitles,
                                  icon: Icons.closed_caption_outlined,
                                  semanticLabel: streamingL10n.subtitles,
                                  onPressed: () => bloc.add(
                                    const PlayerControlsPanelOpened(
                                      PlayerPanel.subtitles,
                                    ),
                                  ),
                                  onFocused: () => _focusMoved(bloc),
                                ),
                              if (recap
                                  case final PlayerControlsRecap
                                      recap) ...<Widget>[
                                if (hasAudio || hasSubtitles)
                                  const SizedBox(width: 12),
                                _FocusIconButton(
                                  key: const Key('player_controls_recap'),
                                  focusNode: nodes.recap,
                                  icon: Icons.history_rounded,
                                  semanticLabel: recap.tooltip,
                                  onPressed: recap.onOpen,
                                  onFocused: () => _focusMoved(bloc),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
              if (!hasNext) return bar;
              // The next episode's card, over the bar while Next episode has
              // focus.
              return Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  bar,
                  Positioned(
                    right: _ProgressSlider.inset,
                    bottom: 0,
                    child: _NextEpisodeCard(
                      focusNode: nodes.nextEpisode,
                      label: series!.nextLabel,
                      next: series.next!,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The inner padding of the glass panel behind the seek bar and buttons.
const double _panelPadding = 20;

/// Frosted glass behind the bottom controls: the bar colour, translucent, with
/// a hairline edge. No blur: the video is a platform surface a backdrop filter
/// cannot always read, and a blur this large costs too much on a TV.
class _GlassPanel extends StatelessWidget {
  const _GlassPanel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final PlayerControlsTheme theme = _ThemeScope.of(context);
    final Color bar = theme.barColor;
    final Color text = theme.textColor;
    return DecoratedBox(
      key: const Key('player_controls_panel'),
      decoration: BoxDecoration(
        color: bar.withValues(alpha: bar.a * 0.72),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: text.withValues(alpha: text.a * 0.12)),
      ),
      child: child,
    );
  }
}

/// The next episode's card, shown above the bottom row while Next episode
/// has the remote's focus: "Next episode", its picture, "S1 E4" and title,
/// and a line of its story.
class _NextEpisodeCard extends StatelessWidget {
  const _NextEpisodeCard({
    required this.focusNode,
    required this.label,
    required this.next,
  });

  final FocusNode focusNode;
  final String label;
  final PlayerControlsNextEpisode next;

  static const double width = 360;

  @override
  Widget build(BuildContext context) {
    final PlayerControlsTheme theme = _ThemeScope.of(context);
    return ListenableBuilder(
      listenable: focusNode,
      builder: (BuildContext context, _) {
        final bool shown = focusNode.hasFocus;
        return IgnorePointer(
          child: AnimatedOpacity(
            key: const Key('player_controls_next_episode_card'),
            opacity: shown ? 1 : 0,
            duration: const Duration(milliseconds: 160),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 84),
              child: Container(
                width: width,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.panelColor.withValues(alpha: 0.95),
                  borderRadius: BorderRadius.circular(theme.radius * 0.6),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      label,
                      style: TextStyle(
                        color: theme.textColor.withValues(alpha: 0.7),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        if (next.image case final Uri image)
                          Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(
                                theme.radius * 0.4,
                              ),
                              child: SizedBox(
                                width: 128,
                                height: 72,
                                child: Image.network(
                                  image.toString(),
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => const ColoredBox(
                                    color: Color(0xFF222222),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                '${next.badge}  ${next.title}'.trim(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: theme.textColor,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (next.description case final String text)
                                Text(
                                  text,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: theme.textColor.withValues(
                                      alpha: 0.75,
                                    ),
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Owns its value for the duration of a drag.
///
/// Dispatching a seek per `onChanged` awaits `controller.seekTo` on every
/// intermediate value — a seek storm the native players cannot keep up with.
/// The drag is local; exactly one seek leaves here, from `onChangeEnd`.
class _ProgressSlider extends StatefulWidget {
  /// How far the slider insets its track from each side: the thumb's halo
  /// radius. The bottom bar and the thumbnail both line up on it.
  static const double inset = 16;

  const _ProgressSlider({
    required this.position,
    required this.duration,
    required this.focusNode,
    required this.onActivate,
    required this.onChangeStart,
    required this.onChangeEnd,
    this.thumbnails,
    this.previewing = false,
  });

  final Duration position;
  final Duration duration;

  /// Shown above the thumb while dragging or while [previewing].
  final ThumbnailImages? thumbnails;

  /// A skip burst is open: [position] is where it will seek.
  final bool previewing;

  /// The row model's node for the progress row. The [Slider] itself is kept
  /// out of traversal: it would eat the arrow keys to nudge its own value
  /// through `onChanged`, which never commits a seek — the overlay's own
  /// skip is what the arrows mean here.
  final FocusNode focusNode;

  /// OK (`select` / `enter`) while the bar has focus.
  final VoidCallback onActivate;
  final ValueChanged<double> onChangeStart;
  final ValueChanged<double> onChangeEnd;

  @override
  State<_ProgressSlider> createState() => _ProgressSliderState();
}

class _ProgressSliderState extends State<_ProgressSlider> {
  /// Non-null only while a drag is in flight.
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    final double max = widget.duration.inMilliseconds.toDouble();
    final double position = widget.position.inMilliseconds
        .clamp(0, max == 0 ? 0 : max)
        .toDouble();
    final double value = (_dragValue ?? position).clamp(0, max == 0 ? 0 : max);
    return Focus(
      focusNode: widget.focusNode,
      onKeyEvent: (FocusNode node, KeyEvent event) {
        if (event is KeyUpEvent) return KeyEventResult.ignored;
        final LogicalKeyboardKey key = event.logicalKey;
        if (key != LogicalKeyboardKey.select &&
            key != LogicalKeyboardKey.enter) {
          return KeyEventResult.ignored;
        }
        // Holding OK toggles once, not on every repeat.
        if (event is KeyDownEvent) widget.onActivate();
        return KeyEventResult.handled;
      },
      child: Builder(
        builder: (BuildContext context) {
          final bool focused = Focus.of(context).hasFocus;
          final PlayerControlsTheme theme = _ThemeScope.of(context);
          final Color accent = theme.focusColor;
          // Focus is the knob growing, ringed and glowing, on a thicker
          // track: no box around the bar, which would hide the film.
          return KeyedSubtree(
            key: const Key('player_controls_progress'),
            child: ExcludeFocus(
              child: _withThumbnail(
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: focused ? 7 : 5,
                    activeTrackColor: accent,
                    inactiveTrackColor: theme.textColor.withValues(
                      alpha: theme.textColor.a * 0.22,
                    ),
                    disabledActiveTrackColor: accent,
                    disabledInactiveTrackColor: theme.textColor.withValues(
                      alpha: theme.textColor.a * 0.22,
                    ),
                    thumbColor: accent,
                    disabledThumbColor: accent,
                    overlayColor: Colors.transparent,
                    trackShape: const RoundedRectSliderTrackShape(),
                    thumbShape: _GlowThumbShape(
                      radius: focused ? 9 : 7,
                      glow: accent,
                      ring: focused ? theme.textColor : null,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: _ProgressSlider.inset,
                    ),
                    showValueIndicator: ShowValueIndicator.never,
                  ),
                  child: _buildSlider(max, value),
                ),
                max,
                value,
              ),
            ),
          );
        },
      ),
    );
  }

  /// The slider, with the previewed frame above its thumb while the viewer
  /// is choosing where to go.
  Widget _withThumbnail(Widget slider, double max, double value) {
    final ThumbnailImages? images = widget.thumbnails;
    final ThumbnailTrack? track = images?.track;
    final bool choosing = _dragValue != null || widget.previewing;
    final ThumbnailTile? tile = track == null || !choosing || max == 0
        ? null
        : track.at(Duration(milliseconds: value.round()));
    if (tile == null) return slider;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        // The slider insets its track by the thumb's overlay radius.
        const double inset = _ProgressSlider.inset;
        final double track = (constraints.maxWidth - inset * 2).clamp(
          0,
          double.infinity,
        );
        final double x = inset + track * (value / max);
        final double left = (x - _ThumbnailPreview.width / 2).clamp(
          0,
          (constraints.maxWidth - _ThumbnailPreview.width).clamp(
            0,
            double.infinity,
          ),
        );
        return Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            slider,
            Positioned(
              left: left,
              bottom: 32,
              child: _ThumbnailPreview(
                tile: tile,
                images: images!,
                time: _format(Duration(milliseconds: value.round())),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSlider(double max, double value) {
    return Slider(
      min: 0,
      max: max == 0 ? 1 : max,
      value: max == 0 ? 0 : value,
      onChangeStart: max == 0
          ? null
          : (double v) {
              setState(() => _dragValue = v);
              widget.onChangeStart(v);
            },
      // Must stay non-null while enabled — Material disables a Slider whose
      // onChanged is null — but it only moves the thumb now.
      onChanged: max == 0 ? null : (double v) => setState(() => _dragValue = v),
      onChangeEnd: max == 0
          ? null
          : (double v) {
              setState(() => _dragValue = null);
              widget.onChangeEnd(v);
            },
    );
  }
}

/// One frame of the thumbnail track: a tile cut from its sprite, or a whole
/// image, at a fixed width. Until the frame is ready the last one stays up.
class _ThumbnailPreview extends StatefulWidget {
  const _ThumbnailPreview({
    required this.tile,
    required this.images,
    required this.time,
  });

  static const double width = 176;

  final ThumbnailTile tile;
  final ThumbnailImages images;

  /// The previewed time, on a strip under the frame.
  final String time;

  @override
  State<_ThumbnailPreview> createState() => _ThumbnailPreviewState();
}

class _ThumbnailPreviewState extends State<_ThumbnailPreview> {
  /// Our own handle on the frame shown: the cache may dispose its own.
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    widget.images.addListener(_onImagesChanged);
    _take();
  }

  @override
  void didUpdateWidget(_ThumbnailPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.images, widget.images)) {
      oldWidget.images.removeListener(_onImagesChanged);
      widget.images.addListener(_onImagesChanged);
    }
    if (!identical(oldWidget.tile, widget.tile) ||
        !identical(oldWidget.images, widget.images)) {
      _take();
    }
  }

  @override
  void dispose() {
    widget.images.removeListener(_onImagesChanged);
    _image?.dispose();
    super.dispose();
  }

  /// Takes the tile's frame when it is ready; false when nothing changed.
  bool _take() {
    final ui.Image? next = widget.images.imageFor(widget.tile);
    if (next == null || (_image?.isCloneOf(next) ?? false)) return false;
    final ui.Image? old = _image;
    _image = next.clone();
    old?.dispose();
    return true;
  }

  void _onImagesChanged() {
    if (mounted && _take()) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final ThumbnailTile tile = widget.tile;
    final int? tileWidth = tile.width;
    final int? tileHeight = tile.height;
    const double width = _ThumbnailPreview.width;
    final double height =
        tileWidth != null && tileHeight != null && tileWidth > 0
        ? width * tileHeight / tileWidth
        : width * 9 / 16;
    final ui.Image? image = _image;
    final PlayerControlsTheme theme = _ThemeScope.of(context);
    return Container(
      key: ValueKey<String>(
        'player_controls_thumbnail:${tile.image}#${tile.x},${tile.y}',
      ),
      width: width,
      decoration: BoxDecoration(
        color: theme.panelColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.textColor.withValues(alpha: theme.textColor.a * 0.12),
        ),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            blurRadius: 24,
            offset: Offset(0, 8),
            color: Color(0x80000000),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          SizedBox(
            width: width,
            height: height,
            child: image == null
                ? const ColoredBox(color: Colors.black)
                : RawImage(
                    image: image,
                    fit: tile.isSprite ? BoxFit.fill : BoxFit.cover,
                    filterQuality: FilterQuality.low,
                  ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              widget.time,
              style: TextStyle(
                color: theme.textColor,
                fontSize: 13,
                fontWeight: FontWeight.w500,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The seek bar's knob: a disc in the accent with a soft glow of the same
/// colour. While the bar has focus a ring circles it at a small gap, so focus
/// reads even when the accent and the ring are the same colour (no accent:
/// both white).
class _GlowThumbShape extends SliderComponentShape {
  const _GlowThumbShape({required this.radius, required this.glow, this.ring});

  final double radius;
  final Color glow;
  final Color? ring;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      Size.fromRadius(radius + 5);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final Canvas canvas = context.canvas;
    canvas.drawCircle(
      center,
      radius + 4,
      Paint()
        ..color = glow.withValues(alpha: 0.55)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawCircle(center, radius, Paint()..color = glow);
    final Color? ring = this.ring;
    if (ring != null) {
      canvas.drawCircle(
        center,
        radius + 4,
        Paint()
          ..color = ring
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }
}

class _TrackPanel extends StatelessWidget {
  const _TrackPanel({required this.panel});

  final PlayerPanel panel;

  @override
  Widget build(BuildContext context) {
    final bloc = context.read<PlayerControlsBloc>();
    final PlayerControlsState state = bloc.state;
    final bool isAudio = panel == PlayerPanel.audio;

    final List<_NamedTrack> rows = <_NamedTrack>[
      // Only subtitles can be turned off: there is no such thing as playing a
      // film with no audio track, so the audio panel never offers the row.
      if (!isAudio) (trackId: null, label: streamingL10n.subtitlesOff),
      if (isAudio)
        ..._namedAudioTracks(state.audioTracks)
      else
        ..._namedTextTracks(state.textTracks),
    ];
    final int? selectedId = isAudio
        ? state.selectedAudioTrackId
        : state.selectedTextTrackId;

    // The panel opens on the language that is playing. With nothing checked
    // — an audio list whose active track the native player never reported —
    // it opens on the first row instead, so the sidebar never appears with a
    // dead remote.
    final int selectedRow = rows.indexWhere(
      (_NamedTrack r) => r.trackId == selectedId,
    );
    final int autofocusRow = selectedRow == -1 ? 0 : selectedRow;

    return TrackPanel(
      theme: _ThemeScope.of(context),
      title: isAudio ? streamingL10n.audio : streamingL10n.subtitles,
      selectedRow: autofocusRow,
      rows: <TrackPanelRow>[
        for (final _NamedTrack row in rows)
          (
            label: row.label,
            selected: row.trackId == selectedId,
            onSelected: () => bloc.add(
              isAudio
                  // Only the subtitles panel has a null-id row.
                  ? PlayerControlsAudioSelected(row.trackId!)
                  : PlayerControlsTextSelected(row.trackId),
            ),
          ),
      ],
    );
  }
}

/// A focusable icon button with a TV-strength halo, wired to OK (`select` and
/// `enter`).
class _FocusIconButton extends StatelessWidget {
  const _FocusIconButton({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.onPressed,
    required this.onFocused,
    required this.focusNode,
    this.size = 22,
    this.diameter = 44,
    this.primary = false,
  });

  final IconData icon;
  final String semanticLabel;
  final VoidCallback onPressed;
  final VoidCallback onFocused;

  /// The icon's size.
  final double size;

  /// The disc's.
  final double diameter;

  /// Play / pause: a solid disc in the text colour with a dark icon, the one
  /// solid shape in the panel. Focused, it fills with the focus colour and is
  /// ringed, so focus still shows when that colour is the same white.
  final bool primary;

  /// Owned by the overlay's row model, not by this button — the model has to
  /// be able to move focus here without going through the widget tree.
  final FocusNode focusNode;

  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      focusNode: focusNode,
      onFocusChange: (focused) {
        if (focused) onFocused();
      },
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            onPressed();
            return null;
          },
        ),
      },
      child: Builder(
        builder: (context) {
          final bool focused = Focus.of(context).hasFocus;
          final PlayerControlsTheme theme = _ThemeScope.of(context);
          final Color text = theme.textColor;
          // Dark ink on the light disc of the primary button.
          final Color onText =
              ThemeData.estimateBrightnessForColor(text) == Brightness.light
              ? const Color(0xFF0A0A0A)
              : const Color(0xFFFFFFFF);
          final Color fill = focused
              ? theme.focusColor
              : primary
              ? text
              : text.withValues(alpha: text.a * 0.08);
          final Color ink = focused
              ? theme.onFocusColor
              : primary
              ? onText
              : text;
          final Widget disc = AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: diameter,
            height: diameter,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: fill,
              border: primary
                  ? null
                  : Border.all(
                      color: focused
                          ? theme.focusColor
                          : text.withValues(alpha: text.a * 0.14),
                    ),
            ),
            child: Semantics(
              label: semanticLabel,
              button: true,
              child: Icon(icon, size: size, color: ink),
            ),
          );
          return GestureDetector(
            onTap: onPressed,
            // Focused, the disc fills with the accent and glows: on a TV
            // across the room it has to be the one solid shape on screen.
            // The glow sits outside the clip, so it is not cut off.
            child: AnimatedScale(
              scale: focused ? 1.06 : 1,
              duration: const Duration(milliseconds: 120),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: <BoxShadow>[
                    if (focused)
                      BoxShadow(
                        blurRadius: 22,
                        spreadRadius: 1,
                        color: theme.focusColor.withValues(alpha: 0.55),
                      ),
                    // The primary button's ring: a band of the focus colour
                    // with a dark gap inside it, drawn as two spread shadows
                    // so the button keeps its size.
                    if (focused && primary) ...<BoxShadow>[
                      BoxShadow(spreadRadius: 6, color: theme.focusColor),
                      const BoxShadow(
                        spreadRadius: 3,
                        color: Color(0xE6000000),
                      ),
                    ],
                    if (primary && !focused)
                      const BoxShadow(
                        blurRadius: 20,
                        offset: Offset(0, 6),
                        color: Color(0x59000000),
                      ),
                  ],
                ),
                // Unfocused, the other discs are frosted glass rather than
                // flat grey: the film reads through them. The primary one is
                // opaque and needs no blur.
                // ponytail: a BackdropFilter per button, always on. Cheap
                // enough on Android TV; if a weak Tizen set stutters with the
                // overlay up, drop the filter and keep the translucent fill.
                child: primary
                    ? disc
                    : ClipOval(
                        child: BackdropFilter(
                          filter: focused
                              ? ImageFilter.blur()
                              : ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                          child: disc,
                        ),
                      ),
              ),
            ),
          );
        },
      ),
    );
  }
}

String _format(Duration d) {
  final int totalSeconds = d.inSeconds;
  final String two = totalSeconds.isNegative ? '00' : '';
  if (two.isNotEmpty) return '00:00';
  final int hours = d.inHours;
  final int minutes = d.inMinutes.remainder(60);
  final int seconds = d.inSeconds.remainder(60);
  final String mm = minutes.toString().padLeft(2, '0');
  final String ss = seconds.toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
}

/// Reports its child's height after each layout that changes it, a frame
/// later: a parent cannot rebuild in the middle of laying out.
class _HeightReporter extends SingleChildRenderObjectWidget {
  const _HeightReporter({required this.onHeight, required super.child});

  final ValueChanged<double> onHeight;

  @override
  _RenderHeightReporter createRenderObject(BuildContext context) =>
      _RenderHeightReporter(onHeight);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderHeightReporter renderObject,
  ) => renderObject.onHeight = onHeight;
}

class _RenderHeightReporter extends RenderProxyBox {
  _RenderHeightReporter(this.onHeight);

  ValueChanged<double> onHeight;
  double? _reported;

  @override
  void performLayout() {
    super.performLayout();
    final double height = size.height;
    if (height == _reported) return;
    _reported = height;
    SchedulerBinding.instance.addPostFrameCallback((_) => onHeight(height));
  }
}
