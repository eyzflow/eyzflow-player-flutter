import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../l10n/generated/eyzflow_streaming_localizations.dart';
import '../player/player_options.dart';
import 'recap.dart';
import 'recap_controller.dart';
import 'recap_rules.dart';

/// The open slideshow's state, shared by its two layers: the backdrop (glow
/// and the photos behind) and the foreground (front photo, text, buttons).
/// With recap video the film's surface lies between them, on the front photo.
final class RecapShow extends ChangeNotifier {
  RecapShow({required this.session, required bool sound})
    // ignore: prefer_initializing_formals
    : _sound = sound,
      // Out of sight from the start, also with stills: a native video view
      // left under the slideshow makes Flutter draw two layers around it
      // every frame, which halves the frame rate on a TV.
      surfaceRect = ValueNotifier<Rect?>(_offScreen);

  /// Out of sight before the first moment: card-sized, so a viewport-based
  /// quality cap does not drop to the lowest rendition.
  static const Rect _offScreen = Rect.fromLTWH(-10000, 0, 1280, 720);

  final RecapSession session;
  List<RecapSlide> get slides => session.slides;
  int get count => slides.length;

  RecapSlideState _state = const RecapSlideState();
  RecapSlideState get state => _state;

  bool _paused = false;
  bool get paused => _paused;

  bool _sound;
  bool get sound => _sound;

  /// A frame of the slide's moment plays: the still over it fades away.
  bool _momentShowing = false;
  bool get momentShowing => _momentShowing;

  /// Where the film's surface goes: the front photo while a moment is ready
  /// (recap with video), else out of sight.
  final ValueNotifier<Rect?> surfaceRect;

  bool _disposed = false;

  RecapSlide get slide => slides[_state.index];
  bool get last => _state.index == count - 1;

  void go(int to) {
    _state = _state.go(to, count);
    _momentShowing = false;
    _notify();
  }

  void forward() {
    if (last) {
      _state = _state.finish();
      _notify();
    } else {
      go(_state.index + 1);
    }
  }

  void back() => go(_state.index - 1);

  /// Play/pause: a finished slideshow starts again.
  void togglePause() {
    if (_state.done) {
      _paused = false;
      go(0);
      return;
    }
    _paused = !_paused;
    _notify();
  }

  void setSound(bool on) {
    _sound = on;
    _notify();
  }

  void setMomentShowing(bool showing) {
    if (_momentShowing == showing) return;
    _momentShowing = showing;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    surfaceRect.dispose();
    super.dispose();
  }
}

/// Where the slideshow's parts sit in a player of [size].
@immutable
final class RecapLayout {
  factory RecapLayout.of(Size size, EdgeInsets padding) {
    final double w = size.width;
    final double h = size.height;
    final bool narrow = w < 640;
    final double cardWidth = narrow ? w * 0.88 : w * 0.64;
    final double cardLeft = narrow ? w * 0.06 : w * 0.23;
    final double cardTop = narrow ? 70 + padding.top : h * 0.14;
    return RecapLayout._(
      card: Rect.fromLTWH(cardLeft, cardTop, cardWidth, cardWidth * 9 / 16),
      narrow: narrow,
      width: w,
      height: h,
    );
  }

  const RecapLayout._({
    required this.card,
    required this.narrow,
    required this.width,
    required this.height,
  });

  /// The front photo at rest.
  final Rect card;
  final bool narrow;
  final double width;
  final double height;

  double get titleSize => narrow ? 24 : (width * 0.057).clamp(22, 72);
  double get bodySize => narrow ? 15 : (width * 0.0255).clamp(14, 30);
}

/// How the slideshow looks: colours from the player config's theme.
@immutable
final class _Look {
  const _Look(this.theme);

  final PlayerControlsTheme theme;

  Color get text => theme.textColor;
  Color get accent => theme.focusColor;
  Color get onAccent => theme.onFocusColor;
  Color get background => theme.panelColor.withValues(alpha: 1);

  /// The frosted glass of the button groups and Continue watching, as in the
  /// controls overlay.
  Color get glass => text.withValues(alpha: text.a * 0.08);
  Color get glassEdge => text.withValues(alpha: text.a * 0.14);

  /// Dark ink on the solid light buttons (play, Continue watching at the end).
  Color get onText =>
      ThemeData.estimateBrightnessForColor(text) == Brightness.light
      ? const Color(0xFF0A0A0A)
      : const Color(0xFFFFFFFF);
}

/// A row of buttons on a frosted glass pill.
class _GlassGroup extends StatelessWidget {
  const _GlassGroup({required this.look, required this.children});

  final _Look look;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: look.glass,
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: look.glassEdge),
    ),
    child: Padding(
      padding: const EdgeInsets.all(4),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    ),
  );
}

const Duration _landDuration = Duration(milliseconds: 850);
const Duration _move = Duration(milliseconds: 800);
const Curve _cardEase = Cubic(0.2, 0.75, 0.25, 1);
const Curve _landEase = Cubic(0.18, 0.8, 0.22, 1);

bool _reduceMotion(BuildContext context) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// The glow and the photos behind the front one. With recap video it lies
/// under the film's surface; without, [RecapSlideshow] draws it itself.
class RecapBackdrop extends StatelessWidget {
  const RecapBackdrop({
    super.key,
    required this.show,
    this.theme = const PlayerControlsTheme(),
  });

  final RecapShow show;
  final PlayerControlsTheme theme;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: show,
    builder: (BuildContext context, _) {
      final _Look look = _Look(theme);
      final bool still = _reduceMotion(context);
      final RecapSlideState state = show.state;
      return LayoutBuilder(
        builder: (BuildContext context, BoxConstraints box) {
          final RecapLayout layout = RecapLayout.of(
            box.biggest,
            MediaQuery.paddingOf(context),
          );
          return Stack(
            fit: StackFit.expand,
            children: <Widget>[
              ColoredBox(color: look.background),
              _Glow(
                key: const ValueKey<String>('eyzflow-recap-glow'),
                image: show.slide.imageUrl,
                run: state.run,
                still: still,
              ),
              _Vignette(color: look.background),
              for (final StackedSlide shown in state.trail.reversed)
                if (shown.index < show.count)
                  _PhotoCard(
                    key: ValueKey<String>('eyzflow-recap-card-${shown.run}'),
                    slide: show.slides[shown.index],
                    rect: layout.card,
                    place: _placeOf(state.trail.indexOf(shown)),
                    dir: state.dir,
                    still: still,
                    radius: theme.radius * 0.5,
                    // With recap video the front photo was in the other
                    // layer, at rest and untilted.
                    fromFrontAtRest: show.session.video,
                  ),
            ],
          );
        },
      );
    },
  );
}

_Place _placeOf(int trailIndex) => switch (trailIndex) {
  0 => _Place.behind,
  1 => _Place.further,
  _ => _Place.gone,
};

/// The recap: one slide at a time over the film, the photo beside its title
/// and text, moving on by itself on the recap's own clock (each cue's
/// length). Back, play/pause and Next step; "Continue watching" and the close
/// button go back to the film. Without recap video it draws the backdrop too;
/// with it, the player draws [RecapBackdrop] under its surface.
class RecapSlideshow extends StatefulWidget {
  const RecapSlideshow({
    super.key,
    required this.show,
    required this.onClose,
    this.moments,
    this.theme = const PlayerControlsTheme(),
    this.remote = false,
    this.onSoundChanged,
    this.viewerPosition = double.maxFinite,
  });

  final RecapShow show;

  /// Where the viewer was when the recap opened (seconds): no moment plays
  /// past it.
  final double viewerPosition;

  /// Back to the film.
  final VoidCallback onClose;

  /// The film's moments (recap with video); null shows stills.
  final RecapMomentPlayer? moments;
  final PlayerControlsTheme theme;

  /// TV: the buttons take the remote's focus.
  final bool remote;

  /// The viewer toggled the sound.
  final ValueChanged<bool>? onSoundChanged;

  @override
  State<RecapSlideshow> createState() => _RecapSlideshowState();
}

class _RecapSlideshowState extends State<RecapSlideshow>
    with SingleTickerProviderStateMixin {
  /// The slide's clock: it fills the progress segment and moves on at its
  /// end. A pause stops it where it is.
  late final AnimationController _clock = AnimationController(vsync: this)
    ..addStatusListener(_onClock);
  final FocusNode _playNode = FocusNode(debugLabel: 'recap.playPause');
  final FocusNode _continueNode = FocusNode(debugLabel: 'recap.continue');
  int _shownRun = -1;
  Timer? _landed;
  Rect? _card;

  RecapShow get _show => widget.show;

  @override
  void initState() {
    super.initState();
    _show.addListener(_onShow);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _onShow();
      // The remote lands on the slideshow itself, no button focused: the
      // first left or right steps straight away.
      if (mounted) _rootNode.requestFocus();
    });
  }

  @override
  void didUpdateWidget(RecapSlideshow old) {
    super.didUpdateWidget(old);
    if (!identical(old.show, widget.show)) {
      old.show.removeListener(_onShow);
      widget.show.addListener(_onShow);
      _shownRun = -1;
      _onShow();
    }
  }

  void _onClock(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) _show.forward();
  }

  /// Starts each step's clock and moment; follows pause and finish.
  void _onShow() {
    if (!mounted) return;
    final RecapSlideState state = _show.state;
    if (state.run != _shownRun) {
      _shownRun = state.run;
      _clock
        ..duration = Duration(
          milliseconds: (_show.slide.seconds * 1000).round(),
        )
        ..value = 0;
      _startMoment();
      final int next = state.index + 1;
      if (next < _show.count) {
        final Uri? url = _show.slides[next].imageUrl;
        if (url != null) {
          unawaited(
            precacheImage(
              NetworkImage(url.toString()),
              context,
              // A missing image shows the card without it; nothing to log.
              onError: (Object _, StackTrace? _) {},
            ),
          );
        }
      }
    }
    final bool running = !_show.paused && !state.done;
    if (running && !_clock.isAnimating && _clock.value < 1) {
      unawaited(_clock.forward());
    } else if (!running && _clock.isAnimating) {
      _clock.stop();
    }
    if (state.done) _clock.value = 1;
    widget.moments?.setPaused(!running);
  }

  /// The slide's moment of the film, once its photo has landed.
  void _startMoment() {
    final RecapMomentPlayer? moments = widget.moments;
    _landed?.cancel();
    if (moments == null || !_show.session.video) return;
    moments.stop();
    _hideSurface();
    final RecapSlide slide = _show.slide;
    // A season recap's moment is in the episode its slide names, which the
    // viewer's position in this one does not limit.
    final RecapEpisodeMoment? inEpisode = _show.session.episodes
        ? episodeMoment(slide, slide.seconds)
        : null;
    final RecapVideoMoment? moment = _show.session.episodes
        ? (inEpisode == null
              ? null
              : (from: inEpisode.from, until: inEpisode.until))
        : recapVideoMoment(slide, slide.seconds, widget.viewerPosition);
    if (moment == null) return;
    final int run = _show.state.run;
    _landed = Timer(_reduceMotion(context) ? Duration.zero : _landDuration, () {
      if (!mounted || _show.state.run != run) return;
      _show.surfaceRect.value = _card;
      moments.show(
        moment,
        stream: inEpisode?.stream,
        onShowing: () {
          if (mounted && _show.state.run == run) _show.setMomentShowing(true);
        },
      );
    });
  }

  /// The surface out of sight, beside the screen at the photo's size (so a
  /// viewport-based quality cap keeps its rendition), never beside the
  /// landing photo.
  void _hideSurface() {
    final Rect card = _card ?? RecapShow._offScreen;
    _show.surfaceRect.value = Rect.fromLTWH(
      -card.width - 10000,
      card.top,
      card.width,
      card.height,
    );
  }

  @override
  void dispose() {
    _landed?.cancel();
    _show.removeListener(_onShow);
    _clock.dispose();
    _playNode.dispose();
    _continueNode.dispose();
    _rootNode.dispose();
    super.dispose();
  }

  /// The slideshow itself holds focus while the viewer steps through it;
  /// Down moves focus into the buttons, Up (or Back) brings it back here.
  final FocusNode _rootNode = FocusNode(debugLabel: 'recap.root');

  /// Whether one of the buttons has focus (not the slideshow itself).
  bool get _onButton {
    final FocusNode? focused = FocusManager.instance.primaryFocus;
    return focused != null &&
        !identical(focused, _rootNode) &&
        focused.ancestors.contains(_rootNode);
  }

  /// Set while a Back press is served and cleared on the next frame: Android
  /// TV delivers one press twice, as a `goBack` key and as a route pop.
  bool _backServed = false;

  /// Back (Android TV) or Return (Tizen): from the buttons it goes back to
  /// stepping; from the slideshow it closes, and the film plays on.
  void _back() {
    if (_backServed) return;
    _backServed = true;
    SchedulerBinding.instance.addPostFrameCallback((_) => _backServed = false);
    if (_onButton) {
      _rootNode.requestFocus();
    } else {
      widget.onClose();
    }
  }

  /// The keys, on a keyboard and on a TV remote alike:
  ///
  /// | Key                          | On the slideshow     | On a button          |
  /// | ---------------------------- | -------------------- | -------------------- |
  /// | Left / Right                 | previous / next slide | moves focus         |
  /// | OK / Enter                   | pause / resume       | presses it           |
  /// | Down                         | focus to the buttons | –                    |
  /// | Up                           | –                    | back to the slideshow |
  /// | Back / Return / Esc          | closes the recap     | back to the slideshow |
  /// | Play/Pause, FF, Rewind       | pause / next / previous, wherever focus is |
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    final bool down = event is KeyDownEvent;
    if (key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape) {
      if (down) _back();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      if (down) _show.togglePause();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaFastForward) {
      _show.forward();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaRewind) {
      _show.back();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM && widget.moments != null) {
      if (down) _toggleSound();
      return KeyEventResult.handled;
    }
    if (_onButton) {
      if (key == LogicalKeyboardKey.arrowUp) {
        _rootNode.requestFocus();
        return KeyEventResult.handled;
      }
      // Left and right move between the buttons; OK presses the one focused.
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _show.forward();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _show.back();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      if (down) _show.togglePause();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (down) _playNode.requestFocus();
      return KeyEventResult.handled;
    }
    // Nothing else may reach the player under the recap.
    return key == LogicalKeyboardKey.arrowUp
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  void _toggleSound() {
    final bool on = !_show.sound;
    _show.setSound(on);
    widget.moments?.setSound(on);
    widget.onSoundChanged?.call(on);
  }

  @override
  Widget build(BuildContext context) {
    final EYZFlowStreamingLocalizations l10n = recapLabels(
      _show.session.recap.language,
    );
    final _Look look = _Look(widget.theme);
    final bool video = _show.session.video;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop) _back();
      },
      child: Focus(
        focusNode: _rootNode,
        autofocus: true,
        // Only asked for by name (Up, Back, opening). Reachable by the remote's
        // left and right, the whole-screen slideshow sat "to the right" of
        // Play and Next, so Right jumped back to it and never reached
        // Continue watching.
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: _show.session.recap.title == null
              ? l10n.recap
              : '${l10n.recap}: ${_show.session.recap.title}',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {},
            child: ListenableBuilder(
              listenable: _show,
              builder: (BuildContext context, _) => LayoutBuilder(
                builder: (BuildContext context, BoxConstraints box) {
                  final EdgeInsets padding = MediaQuery.paddingOf(context);
                  final RecapLayout layout = RecapLayout.of(
                    box.biggest,
                    padding,
                  );
                  _card = layout.card;
                  final bool still = _reduceMotion(context);
                  final RecapSlideState state = _show.state;
                  return Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      if (!video)
                        RecapBackdrop(show: _show, theme: widget.theme),
                      _PhotoCard(
                        key: ValueKey<String>(
                          'eyzflow-recap-card-${state.run}',
                        ),
                        slide: _show.slide,
                        rect: layout.card,
                        place: _Place.front,
                        dir: state.dir,
                        still: still,
                        radius: widget.theme.radius * 0.5,
                        paused: _show.paused || state.done,
                        atRest: video,
                        fadeOut: video && _show.momentShowing,
                      ),
                      _Copy(
                        key: ValueKey<String>(
                          'eyzflow-recap-copy-${state.run}',
                        ),
                        slide: _show.slide,
                        layout: layout,
                        look: look,
                        dir: state.dir,
                        still: still,
                      ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                          (layout.narrow ? 14 : 24) + padding.left,
                          (layout.narrow ? 12 : 16) + padding.top,
                          (layout.narrow ? 14 : 24) + padding.right,
                          (layout.narrow ? 12 : 18) + padding.bottom,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            _Progress(
                              count: _show.count,
                              index: state.index,
                              done: state.done,
                              clock: _clock,
                              look: look,
                            ),
                            SizedBox(height: layout.narrow ? 10 : 14),
                            _Header(
                              l10n: l10n,
                              title: _show.session.recap.title,
                              look: look,
                              sound: video ? _show.sound : null,
                              onSound: _toggleSound,
                              onClose: widget.onClose,
                            ),
                            const Spacer(),
                            _Nav(
                              l10n: l10n,
                              look: look,
                              first: state.index == 0,
                              lastDone: _show.last && state.done,
                              paused: _show.paused || state.done,
                              done: state.done,
                              playNode: _playNode,
                              continueNode: _continueNode,
                              remote: widget.remote,
                              onBack: _show.back,
                              onPlayPause: _show.togglePause,
                              onNext: _show.forward,
                              onContinue: widget.onClose,
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The picture itself, blurred and dimmed, tinting the whole slideshow; the
/// new glow fades in over the one before.
class _Glow extends StatelessWidget {
  const _Glow({
    super.key,
    required this.image,
    required this.run,
    required this.still,
  });

  final Uri? image;
  final int run;
  final bool still;

  @override
  Widget build(BuildContext context) {
    final Uri? url = image;
    return AnimatedSwitcher(
      duration: still ? Duration.zero : const Duration(milliseconds: 1500),
      layoutBuilder: (Widget? current, List<Widget> previous) => Stack(
        fit: StackFit.expand,
        children: <Widget>[...previous, ?current],
      ),
      child: url == null
          ? SizedBox.expand(key: ValueKey<int>(run))
          : LayoutBuilder(
              key: ValueKey<int>(run),
              builder: (BuildContext context, BoxConstraints box) {
                final Size size = box.biggest;
                return OverflowBox(
                  maxWidth: size.width * 1.2,
                  maxHeight: size.height * 1.2,
                  child: _BlurredPicture(
                    url: url,
                    width: size.width * 1.2,
                    height: size.height * 1.2,
                  ),
                );
              },
            ),
    );
  }
}

/// The glow's picture, blurred once per slide into a small image that is
/// then only stretched over the screen. A blur filter on the full-size
/// picture looks the same but is computed again on every frame (Impeller
/// keeps no raster cache), which a TV's GPU cannot keep up with.
class _BlurredPicture extends StatefulWidget {
  const _BlurredPicture({
    required this.url,
    required this.width,
    required this.height,
  });

  final Uri url;
  final double width;
  final double height;

  @override
  State<_BlurredPicture> createState() => _BlurredPictureState();
}

class _BlurredPictureState extends State<_BlurredPicture> {
  /// The small image's width; the full-size blur of 48 px over a screen
  /// about 1900 px wide is about 4 px at this size.
  static const int _width = 192;
  static const double _sigma = 4;

  ui.Image? _blurred;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_stream == null) _load();
  }

  void _load() {
    final ImageStream stream = ResizeImage(
      NetworkImage(widget.url.toString()),
      width: _width,
      policy: ResizeImagePolicy.fit,
    ).resolve(createLocalImageConfiguration(context));
    final ImageStreamListener listener = ImageStreamListener(
      (ImageInfo info, bool _) => _blur(info.image),
      onError: (Object _, StackTrace? _) {},
    );
    stream.addListener(listener);
    _stream = stream;
    _listener = listener;
  }

  Future<void> _blur(ui.Image source) async {
    final double w = source.width.toDouble();
    final double h = source.height.toDouble();
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final Canvas canvas = Canvas(recorder);
    canvas.drawImage(
      source,
      Offset.zero,
      Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: _sigma,
          sigmaY: _sigma,
          tileMode: TileMode.clamp,
        )
        ..colorFilter = const ColorFilter.matrix(_dimSaturate)
        ..filterQuality = FilterQuality.medium,
    );
    final ui.Image blurred = await recorder.endRecording().toImage(
      w.round(),
      h.round(),
    );
    if (!mounted) {
      blurred.dispose();
      return;
    }
    setState(() {
      _blurred?.dispose();
      _blurred = blurred;
    });
  }

  @override
  void dispose() {
    final ImageStreamListener? listener = _listener;
    if (listener != null) _stream?.removeListener(listener);
    _blurred?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawImage(
    image: _blurred,
    width: widget.width,
    height: widget.height,
    fit: BoxFit.cover,
    filterQuality: FilterQuality.medium,
  );
}

/// brightness(0.5) saturate(1.25), as one matrix.
const List<double> _dimSaturate = <double>[
  0.5 * (0.2126 + 0.7874 * 1.25), 0.5 * (0.7152 - 0.7152 * 1.25),
  0.5 * (0.0722 - 0.0722 * 1.25), 0, 0, //
  0.5 * (0.2126 - 0.2126 * 1.25), 0.5 * (0.7152 + 0.2848 * 1.25),
  0.5 * (0.0722 - 0.0722 * 1.25), 0, 0, //
  0.5 * (0.2126 - 0.2126 * 1.25), 0.5 * (0.7152 - 0.7152 * 1.25),
  0.5 * (0.0722 + 0.9278 * 1.25), 0, 0, //
  0, 0, 0, 1, 0,
];

/// A soft vignette over the glow, darker at the bottom left where the text
/// sits.
class _Vignette extends StatelessWidget {
  const _Vignette({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Stack(
      fit: StackFit.expand,
      children: <Widget>[
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0.3, -0.2),
              radius: 1.1,
              colors: <Color>[
                color.withValues(alpha: 0),
                color.withValues(alpha: 0.7),
              ],
              stops: const <double>[0.3, 0.95],
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: <Color>[
                color.withValues(alpha: 0.75),
                color.withValues(alpha: 0),
              ],
              stops: const <double>[0, 0.45],
            ),
          ),
        ),
      ],
    ),
  );
}

/// Where a photo is in the stack.
enum _Place { front, behind, further, gone }

/// A photo's place in the stack as a pose: offset (share of its own size),
/// turn (degrees), how dark, how visible.
@immutable
final class _Pose {
  const _Pose(this.dx, this.dy, this.turn, this.dim, this.opacity);

  static _Pose of(_Place place, int dir) => switch (place) {
    _Place.front => const _Pose(0, 0, 0, 0, 1),
    _Place.behind => _Pose(-0.05 * dir, 0.03, -5.0 * dir, 0.15, 1),
    _Place.further => _Pose(0.05 * dir, -0.03, 5.0 * dir, 0.35, 0.7),
    _Place.gone => _Pose(0.05 * dir, -0.03, 5.0 * dir, 0.5, 0),
  };

  final double dx;
  final double dy;
  final double turn;
  final double dim;
  final double opacity;

  static _Pose lerp(_Pose a, _Pose b, double t) => _Pose(
    a.dx + (b.dx - a.dx) * t,
    a.dy + (b.dy - a.dy) * t,
    a.turn + (b.turn - a.turn) * t,
    a.dim + (b.dim - a.dim) * t,
    a.opacity + (b.opacity - a.opacity) * t,
  );

  @override
  bool operator ==(Object other) =>
      other is _Pose &&
      other.dx == dx &&
      other.dy == dy &&
      other.turn == turn &&
      other.dim == dim &&
      other.opacity == opacity;

  @override
  int get hashCode => Object.hash(dx, dy, turn, dim, opacity);
}

class _PoseTween extends Tween<_Pose> {
  _PoseTween({required _Pose begin, required _Pose end})
    : super(begin: begin, end: end);

  @override
  _Pose lerp(double t) => _Pose.lerp(begin!, end!, t);
}

/// One photo of the stack. It lands from the side the slideshow travels,
/// tilted, then floats gently for as long as its slide lasts. When the next
/// one lands on it, it moves back in the stack (tilted the other way,
/// darker), then further back, then fades out.
class _PhotoCard extends StatefulWidget {
  const _PhotoCard({
    super.key,
    required this.slide,
    required this.rect,
    required this.place,
    required this.dir,
    required this.still,
    required this.radius,
    this.paused = false,
    this.atRest = false,
    this.fadeOut = false,
    this.fromFrontAtRest = false,
  });

  final RecapSlide slide;
  final Rect rect;
  final _Place place;
  final int dir;

  /// Reduced motion: no landing, no float, no moving back.
  final bool still;
  final double radius;

  /// The slideshow is paused: the float holds.
  final bool paused;

  /// Recap with video: the front photo lands untilted and does not float,
  /// so the film's surface lies exactly over it.
  final bool atRest;

  /// A frame of the moment plays under it: the still fades away.
  final bool fadeOut;

  /// It was the front photo in the other layer (recap video), so it moves
  /// back from there.
  final bool fromFrontAtRest;

  @override
  State<_PhotoCard> createState() => _PhotoCardState();
}

class _PhotoCardState extends State<_PhotoCard> with TickerProviderStateMixin {
  late final AnimationController _land = AnimationController(
    vsync: this,
    duration: _landDuration,
  );
  late final AnimationController _float = AnimationController(
    vsync: this,
    duration: Duration(
      milliseconds: ((widget.slide.seconds + 1) * 1000).round(),
    ),
  );
  late final int _landDir = widget.dir;
  late final _Pose _from;

  @override
  void initState() {
    super.initState();
    final bool front = widget.place == _Place.front;
    _from = front || widget.fromFrontAtRest
        ? _Pose.of(_Place.front, widget.dir)
        : _Pose.of(widget.place, widget.dir);
    if (!front || widget.still) {
      _land.value = 1;
    } else {
      unawaited(_land.forward());
    }
    if (front && !widget.still && !widget.atRest) {
      Future<void>.delayed(_landDuration, () {
        if (mounted && !widget.paused) unawaited(_float.forward());
      });
    }
  }

  @override
  void didUpdateWidget(_PhotoCard old) {
    super.didUpdateWidget(old);
    if (widget.place != _Place.front) {
      // Behind: the landing and float hold where they are.
      _land.stop();
      _float.stop();
      if (_land.value < 1) _land.value = 1;
      return;
    }
    if (widget.paused != old.paused) {
      if (widget.paused) {
        _land.stop();
        _float.stop();
      } else {
        if (_land.value < 1) unawaited(_land.forward());
        if (!widget.atRest && !widget.still && _land.value >= 1) {
          unawaited(_float.forward());
        }
      }
    }
  }

  @override
  void dispose() {
    _land.dispose();
    _float.dispose();
    super.dispose();
  }

  /// The landing as CSS's `eyz-recap-land`: from off the side, tilted and a
  /// little large, to resting slightly turned (untilted for recap video).
  Matrix4 _landTransform(double t, Size size) {
    final double e = _landEase.transform(t);
    final int d = _landDir;
    final double restX = widget.atRest ? 0 : 0.01 * d;
    final double restY = widget.atRest ? 0 : -0.01;
    final double restTurn = widget.atRest ? 0 : 2.0 * d;
    final double x = 1.05 * d + (restX - 1.05 * d) * e;
    final double y = -0.16 + (restY + 0.16) * e;
    final double turn = 11.0 * d + (restTurn - 11.0 * d) * e;
    final double scale = 1.12 + (1 - 1.12) * e;
    return _transform(x * size.width, y * size.height, turn, scale, size);
  }

  Matrix4 _floatTransform(double t, Size size) {
    final double e = Curves.easeInOut.transform(t);
    return _transform(
      -0.026 * e * size.width,
      0.025 * e * size.height,
      -2.5 * e,
      1,
      size,
    );
  }

  static Matrix4 _transform(
    double dx,
    double dy,
    double turn,
    double scale,
    Size size,
  ) {
    final Offset c = size.center(Offset.zero);
    return Matrix4.identity()
      ..translateByDouble(dx + c.dx, dy + c.dy, 0, 1)
      ..rotateZ(turn * math.pi / 180)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-c.dx, -c.dy, 0, 1);
  }

  @override
  Widget build(BuildContext context) {
    final Size size = widget.rect.size;
    final Uri? url = widget.slide.imageUrl;
    final Widget photo = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.radius),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x99000000),
            blurRadius: 38,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            const ColoredBox(color: Color(0xFF111111)),
            if (url != null)
              Image.network(
                url.toString(),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            // A light shade across the photo, darker at the bottom left.
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomLeft,
                  end: Alignment(0.4, -0.6),
                  colors: <Color>[Color(0x80000000), Color(0x00000000)],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    final Widget moving = AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[_land, _float]),
      child: photo,
      builder: (BuildContext context, Widget? child) {
        final double landT = _land.value;
        return Opacity(
          opacity: (landT / 0.2).clamp(0, 1),
          child: Transform(
            transform: _landTransform(landT, size),
            child: Transform(
              transform: _floatTransform(_float.value, size),
              child: child,
            ),
          ),
        );
      },
    );
    return Positioned.fromRect(
      rect: widget.rect,
      child: IgnorePointer(
        child: TweenAnimationBuilder<_Pose>(
          tween: _PoseTween(
            begin: _from,
            end: _Pose.of(widget.place, widget.dir),
          ),
          duration: widget.still ? Duration.zero : _move,
          curve: _cardEase,
          child: AnimatedOpacity(
            opacity: widget.fadeOut ? 0 : 1,
            duration: widget.fadeOut
                ? const Duration(milliseconds: 900)
                : Duration.zero,
            child: moving,
          ),
          builder: (BuildContext context, _Pose pose, Widget? child) => Opacity(
            opacity: pose.opacity.clamp(0, 1),
            child: Transform(
              transform: _transform(
                pose.dx * size.width,
                pose.dy * size.height,
                pose.turn,
                1,
                size,
              ),
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  child!,
                  if (pose.dim > 0)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: Color.fromRGBO(0, 0, 0, pose.dim),
                        borderRadius: BorderRadius.circular(widget.radius),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The slide's title and text, bottom left, sliding in fresh with every
/// slide.
class _Copy extends StatelessWidget {
  const _Copy({
    super.key,
    required this.slide,
    required this.layout,
    required this.look,
    required this.dir,
    required this.still,
  });

  final RecapSlide slide;
  final RecapLayout layout;
  final _Look look;
  final int dir;
  final bool still;

  @override
  Widget build(BuildContext context) {
    final EdgeInsets padding = MediaQuery.paddingOf(context);
    const List<Shadow> shadow = <Shadow>[
      Shadow(color: Color(0xD9000000), blurRadius: 12, offset: Offset(0, 3)),
    ];
    final double left = layout.narrow
        ? 16 + padding.left
        : layout.width * 0.07 + padding.left;
    final double bottom = layout.narrow
        ? 68 + padding.bottom
        : math.max(layout.height * 0.18, 84) + padding.bottom;
    final Widget text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (slide.title.isNotEmpty)
          Text(
            slide.title,
            style: TextStyle(
              color: look.text,
              fontSize: layout.titleSize,
              fontWeight: FontWeight.w700,
              height: 1.03,
              letterSpacing: -0.045 * layout.titleSize,
              shadows: shadow,
            ),
          ),
        if (slide.title.isNotEmpty && slide.body.isNotEmpty)
          SizedBox(height: layout.narrow ? 6 : layout.width * 0.012),
        if (slide.body.isNotEmpty)
          FractionallySizedBox(
            widthFactor: layout.narrow ? 1 : 0.8,
            child: Text(
              slide.body,
              style: TextStyle(
                color: look.text.withValues(alpha: look.text.a * 0.92),
                fontSize: layout.bodySize,
                height: 1.4,
                shadows: shadow,
              ),
            ),
          ),
      ],
    );
    return Positioned(
      left: left,
      right: layout.narrow ? 16 + padding.right : null,
      width: layout.narrow ? null : layout.width * 0.76,
      bottom: bottom,
      child: Semantics(
        liveRegion: true,
        child: still
            ? text
            : TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0, end: 1),
                duration: const Duration(milliseconds: 700),
                curve: Curves.easeOut,
                child: text,
                builder: (BuildContext context, double t, Widget? child) =>
                    Opacity(
                      opacity: t,
                      child: Transform.translate(
                        offset: Offset(35.0 * dir * (1 - t), 0),
                        child: child,
                      ),
                    ),
              ),
      ),
    );
  }
}

/// The progress segments on top, one per slide; no numbers.
class _Progress extends StatelessWidget {
  const _Progress({
    required this.count,
    required this.index,
    required this.done,
    required this.clock,
    required this.look,
  });

  final int count;
  final int index;
  final bool done;
  final Animation<double> clock;
  final _Look look;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Row(
      children: <Widget>[
        for (int i = 0; i < count; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: 4),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: SizedBox(
                height: 3,
                child: ColoredBox(
                  color: look.text.withValues(alpha: 0.25),
                  child: i == index && !done
                      ? AnimatedBuilder(
                          animation: clock,
                          builder: (BuildContext context, _) =>
                              _fill(clock.value),
                        )
                      : _fill(i < index || (i == index && done) ? 1 : 0),
                ),
              ),
            ),
          ),
        ],
      ],
    ),
  );

  Widget _fill(double share) => FractionallySizedBox(
    alignment: Alignment.centerLeft,
    widthFactor: share.clamp(0, 1),
    heightFactor: 1,
    child: ColoredBox(color: look.accent),
  );
}

class _Header extends StatelessWidget {
  const _Header({
    required this.l10n,
    required this.title,
    required this.look,
    required this.sound,
    required this.onSound,
    required this.onClose,
  });

  final EYZFlowStreamingLocalizations l10n;
  final String? title;
  final _Look look;

  /// The sound's state (recap with video); null shows no speaker.
  final bool? sound;
  final VoidCallback onSound;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final bool? on = sound;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Text(
                l10n.recap.toUpperCase(),
                style: TextStyle(
                  color: look.accent,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 12 * 0.08,
                ),
              ),
              if (title != null && title!.isNotEmpty) ...<Widget>[
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    title!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: look.text.withValues(alpha: look.text.a * 0.75),
                      fontSize: 14,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        // Sound and close: a glass group at the top right, like the
        // player's top buttons.
        _GlassGroup(
          look: look,
          children: <Widget>[
            if (on != null)
              _RoundButton(
                key: const ValueKey<String>('eyzflow-recap-sound'),
                icon: on ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                label: on ? l10n.recapSoundOff : l10n.recapSoundOn,
                look: look,
                selected: on,
                onPressed: onSound,
              ),
            _RoundButton(
              key: const ValueKey<String>('eyzflow-recap-close'),
              icon: Icons.close_rounded,
              label: l10n.recapClose,
              look: look,
              onPressed: onClose,
            ),
          ],
        ),
      ],
    );
  }
}

class _Nav extends StatelessWidget {
  const _Nav({
    required this.l10n,
    required this.look,
    required this.first,
    required this.lastDone,
    required this.paused,
    required this.done,
    required this.playNode,
    required this.continueNode,
    required this.remote,
    required this.onBack,
    required this.onPlayPause,
    required this.onNext,
    required this.onContinue,
  });

  final EYZFlowStreamingLocalizations l10n;
  final _Look look;
  final bool first;
  final bool lastDone;
  final bool paused;
  final bool done;
  final FocusNode playNode;
  final FocusNode continueNode;
  final bool remote;
  final VoidCallback onBack;
  final VoidCallback onPlayPause;
  final VoidCallback onNext;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    policy: OrderedTraversalPolicy(),
    child: Row(
      children: <Widget>[
        // Back, play / pause and forward: a glass group with play the one
        // solid button, like the player's panel.
        _GlassGroup(
          look: look,
          children: <Widget>[
            _RoundButton(
              key: const ValueKey<String>('eyzflow-recap-back'),
              icon: Icons.chevron_left_rounded,
              label: l10n.recapBack,
              look: look,
              onPressed: first ? null : onBack,
            ),
            const SizedBox(width: 4),
            _RoundButton(
              key: const ValueKey<String>('eyzflow-recap-play'),
              icon: paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
              label: paused ? l10n.recapPlay : l10n.recapPause,
              look: look,
              focusNode: playNode,
              primary: true,
              onPressed: onPlayPause,
            ),
            const SizedBox(width: 4),
            _RoundButton(
              key: const ValueKey<String>('eyzflow-recap-next'),
              icon: Icons.chevron_right_rounded,
              label: l10n.recapNext,
              look: look,
              onPressed: lastDone ? null : onNext,
            ),
          ],
        ),
        const Spacer(),
        _ContinueButton(
          focusNode: continueNode,
          label: l10n.recapContinueWatching,
          look: look,
          filled: done,
          onPressed: onContinue,
        ),
      ],
    ),
  );
}

/// A round icon button: no background at rest, a light disc when pointed at,
/// the accent's when focused by the remote. [primary] (play / pause) is a
/// solid disc in the text colour with a dark icon, ringed when focused.
class _RoundButton extends StatefulWidget {
  const _RoundButton({
    super.key,
    required this.icon,
    required this.label,
    required this.look,
    required this.onPressed,
    this.focusNode,
    this.selected,
    this.primary = false,
  });

  final bool primary;
  final IconData icon;
  final String label;
  final _Look look;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final bool? selected;

  @override
  State<_RoundButton> createState() => _RoundButtonState();
}

class _RoundButtonState extends State<_RoundButton> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final bool enabled = widget.onPressed != null;
    final _Look look = widget.look;
    final bool primary = widget.primary;
    final Color fill = _focused
        ? look.accent
        : primary
        ? look.text
        : _hovered && enabled
        ? look.text.withValues(alpha: 0.12)
        : const Color(0x00000000);
    final Color ink = _focused
        ? look.onAccent
        : primary
        ? look.onText
        : look.text;
    final double diameter = primary ? 52 : 44;
    return Semantics(
      button: true,
      enabled: enabled,
      toggled: widget.selected,
      label: widget.label,
      child: Tooltip(
        message: widget.label,
        excludeFromSemantics: true,
        child: FocusableActionDetector(
          focusNode: widget.focusNode,
          enabled: enabled,
          onShowFocusHighlight: (bool v) => setState(() => _focused = v),
          onShowHoverHighlight: (bool v) => setState(() => _hovered = v),
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onPressed?.call();
                return null;
              },
            ),
          },
          shortcuts: const <ShortcutActivator, Intent>{
            SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPressed,
            child: AnimatedScale(
              scale: primary && _hovered && enabled && !_focused ? 1.04 : 1,
              duration: const Duration(milliseconds: 150),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: diameter,
                height: diameter,
                decoration: BoxDecoration(
                  color: fill,
                  shape: BoxShape.circle,
                  // Focus on the solid button: a ring of the accent with a
                  // dark gap, so it shows even when the accent is white.
                  boxShadow: primary && _focused
                      ? <BoxShadow>[
                          BoxShadow(spreadRadius: 5, color: look.accent),
                          const BoxShadow(
                            spreadRadius: 2.5,
                            color: Color(0xE6000000),
                          ),
                        ]
                      : null,
                ),
                child: Opacity(
                  opacity: enabled ? 1 : 0.35,
                  child: Icon(widget.icon, color: ink, size: primary ? 28 : 26),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Continue watching": a frosted glass pill, solid in the text colour once
/// the last slide finished, the accent's when focused by the remote.
class _ContinueButton extends StatefulWidget {
  const _ContinueButton({
    required this.focusNode,
    required this.label,
    required this.look,
    required this.filled,
    required this.onPressed,
  });

  final String label;
  final _Look look;
  final bool filled;
  final VoidCallback onPressed;
  final FocusNode focusNode;

  @override
  State<_ContinueButton> createState() => _ContinueButtonState();
}

class _ContinueButtonState extends State<_ContinueButton> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final _Look look = widget.look;
    final Color fill = _focused
        ? look.accent
        : widget.filled
        ? look.text
        : _hovered
        ? look.text.withValues(alpha: look.text.a * 0.16)
        : look.glass;
    final Color ink = _focused
        ? look.onAccent
        : widget.filled
        ? look.onText
        : look.text;
    final bool solid = _focused || widget.filled;
    return Semantics(
      button: true,
      label: widget.label,
      child: FocusableActionDetector(
        focusNode: widget.focusNode,
        onShowFocusHighlight: (bool v) => setState(() => _focused = v),
        onShowHoverHighlight: (bool v) => setState(() => _hovered = v),
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onPressed();
              return null;
            },
          ),
        },
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        },
        child: GestureDetector(
          key: const ValueKey<String>('eyzflow-recap-continue'),
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: 48,
            padding: const EdgeInsets.fromLTRB(16, 0, 20, 0),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: solid ? const Color(0x00000000) : look.glassEdge,
              ),
            ),
            child: ExcludeSemantics(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(Icons.play_arrow_rounded, color: ink, size: 22),
                  const SizedBox(width: 8),
                  Text(
                    widget.label,
                    style: TextStyle(
                      color: ink,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Recap button over the video, shaped like the Skip intro button, bottom
/// right. Prominent: in the accent colour, a little larger, pulsing three
/// times (not with reduced motion). On TV ([remote]) a light pill with the
/// OK key, focusable through [focusNode].
class RecapOfferButton extends StatefulWidget {
  const RecapOfferButton({
    super.key,
    required this.label,
    required this.tooltip,
    required this.prominent,
    required this.onPressed,
    this.theme = const PlayerControlsTheme(),
    this.remote = false,
    this.focusNode,
    this.bottom = 72,
  });

  final String label;
  final String tooltip;
  final bool prominent;
  final VoidCallback onPressed;
  final PlayerControlsTheme theme;
  final bool remote;
  final FocusNode? focusNode;

  /// Distance from the bottom edge (above the safe area).
  final double bottom;

  @override
  State<RecapOfferButton> createState() => _RecapOfferButtonState();
}

class _RecapOfferButtonState extends State<RecapOfferButton>
    with TickerProviderStateMixin {
  late final AnimationController _in = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  );
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_reduceMotion(context)) {
        _in.value = 1;
        return;
      }
      unawaited(_in.forward());
      if (widget.prominent) unawaited(_pulseThrice());
    });
  }

  Future<void> _pulseThrice() async {
    await Future<void>.delayed(const Duration(milliseconds: 400));
    for (int i = 0; i < 3 && mounted; i++) {
      await _pulse.forward(from: 0).orCancel.catchError((_) {});
    }
  }

  @override
  void dispose() {
    _in.dispose();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final PlayerControlsTheme theme = widget.theme;
    final bool prominent = widget.prominent;
    final Color accent = theme.focusColor;
    final Color fill;
    final Color ink;
    final Color border;
    if (widget.remote) {
      fill = theme.textColor.withValues(alpha: theme.textColor.a * 0.94);
      ink = theme.panelColor.withValues(alpha: 1);
      border = const Color(0x00000000);
    } else if (prominent) {
      fill = accent;
      ink = theme.onFocusColor;
      border = accent;
    } else {
      fill = theme.barColor;
      ink = theme.textColor;
      border = theme.textColor.withValues(alpha: 0.55);
    }
    final Widget face = AnimatedBuilder(
      animation: _pulse,
      builder: (BuildContext context, Widget? child) {
        final double t = _pulse.value;
        final double spread = t < 0.7 ? 14 * t / 0.7 : 14;
        final double alpha = t < 0.7 ? 0.55 * (1 - t / 0.7) : 0;
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(
              widget.remote ? theme.radius + 6 : theme.radius,
            ),
            boxShadow: <BoxShadow>[
              if (_pulse.isAnimating)
                BoxShadow(
                  color: accent.withValues(alpha: alpha),
                  spreadRadius: spread,
                ),
              if (widget.remote)
                const BoxShadow(
                  blurRadius: 24,
                  offset: Offset(0, 8),
                  color: Color(0x66000000),
                ),
            ],
          ),
          child: child,
        );
      },
      child: DecoratedBox(
        key: const ValueKey<String>('eyzflow-recap-offer'),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(
            widget.remote ? theme.radius + 6 : theme.radius,
          ),
          border: Border.all(color: border),
        ),
        child: Padding(
          padding: prominent
              ? const EdgeInsets.fromLTRB(16, 11, 20, 11)
              : const EdgeInsets.fromLTRB(12, 9, 16, 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.history_rounded, color: ink, size: 18),
              const SizedBox(width: 8),
              Text(
                widget.label,
                style: TextStyle(
                  color: ink,
                  fontSize: prominent ? 16 : 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (widget.remote) ...<Widget>[
                const SizedBox(width: 12),
                Text(
                  'OK',
                  style: TextStyle(
                    color: ink.withValues(alpha: 0.55),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.5,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    final Widget entering = AnimatedBuilder(
      animation: _in,
      child: face,
      builder: (BuildContext context, Widget? child) {
        final double t = Curves.easeOut.transform(_in.value);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, 8 * (1 - t)),
            child: child,
          ),
        );
      },
    );
    final FocusNode? node = widget.focusNode;
    final Widget button = Semantics(
      button: true,
      label: widget.label,
      hint: widget.tooltip == widget.label ? null : widget.tooltip,
      onTap: widget.onPressed,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: entering,
        ),
      ),
    );
    return Positioned(
      right: widget.remote ? 48 : 16,
      bottom: widget.bottom + MediaQuery.paddingOf(context).bottom,
      child: node == null
          ? ExcludeFocus(child: button)
          : FocusableActionDetector(
              focusNode: node,
              shortcuts: const <ShortcutActivator, Intent>{
                SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
                SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
              },
              actions: <Type, Action<Intent>>{
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) {
                    widget.onPressed();
                    return null;
                  },
                ),
              },
              child: button,
            ),
    );
  }
}
