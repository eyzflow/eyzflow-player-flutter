import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../l10n/generated/eyzflow_streaming_localizations.dart';
import '../player/player_options.dart';
import 'episodes.dart';

/// The Episodes panel (EYF-557): over the right of the player while the film
/// plays on, with the series' seasons as tabs and each episode's picture,
/// number, title, length, the viewer's progress and a line of its story. The
/// episode playing is marked.
///
/// Touch: tap an episode to play it, the close button or beside the panel
/// to close. Remote: focus starts on the episode playing; Up and Down move
/// through the list (Up from the first episode reaches the season tabs),
/// Left and Right switch seasons on the tabs, OK plays, Back closes.
class EpisodesPanel extends StatefulWidget {
  const EpisodesPanel({
    super.key,
    required this.episodes,
    required this.current,
    required this.onSelect,
    required this.onClose,
    this.seriesTitle,
    this.language,
    this.theme = const PlayerControlsTheme(),
    this.remote = false,
  });

  final List<EYZFlowEpisode> episodes;

  /// The episode playing: marked, and its season shown first.
  final EYZFlowEpisode? current;
  final ValueChanged<EYZFlowEpisode> onSelect;
  final VoidCallback onClose;
  final String? seriesTitle;
  final String? language;
  final PlayerControlsTheme theme;

  /// TV: drawn larger, driven by the remote.
  final bool remote;

  @override
  State<EpisodesPanel> createState() => _EpisodesPanelState();
}

class _EpisodesPanelState extends State<EpisodesPanel> {
  late List<EpisodeSeason> _seasons = episodesBySeason(widget.episodes);
  late int _season = _seasonOf(widget.current);
  final FocusNode _root = FocusNode(debugLabel: 'episodes.panel');
  final FocusNode _closeNode = FocusNode(debugLabel: 'episodes.close');
  final List<FocusNode> _tabNodes = <FocusNode>[];
  final List<FocusNode> _itemNodes = <FocusNode>[];
  final ScrollController _scroll = ScrollController();

  int _seasonOf(EYZFlowEpisode? episode) {
    final int index = _seasons.indexWhere(
      (EpisodeSeason s) =>
          episode != null &&
          s.episodes.any((e) => e.catalogueId == episode.catalogueId),
    );
    return index < 0 ? 0 : index;
  }

  List<EYZFlowEpisode> get _shown =>
      _seasons.isEmpty ? const <EYZFlowEpisode>[] : _seasons[_season].episodes;

  @override
  void initState() {
    super.initState();
    _syncNodes();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusCurrent());
  }

  @override
  void didUpdateWidget(EpisodesPanel old) {
    super.didUpdateWidget(old);
    if (!identical(old.episodes, widget.episodes)) {
      _seasons = episodesBySeason(widget.episodes);
      _season = _season.clamp(0, (_seasons.length - 1).clamp(0, 1 << 20));
      _syncNodes();
    }
  }

  void _syncNodes() {
    while (_tabNodes.length < _seasons.length) {
      _tabNodes.add(FocusNode(debugLabel: 'episodes.season'));
    }
    final int items = _seasons.fold<int>(
      0,
      (int most, EpisodeSeason s) =>
          s.episodes.length > most ? s.episodes.length : most,
    );
    while (_itemNodes.length < items) {
      _itemNodes.add(FocusNode(debugLabel: 'episodes.item'));
    }
  }

  /// Focus on the episode playing (else the first), scrolled into view.
  void _focusCurrent() {
    if (!mounted) return;
    final int index = _shown.indexWhere(
      (e) => e.catalogueId == widget.current?.catalogueId,
    );
    final int target = index < 0 ? 0 : index;
    if (_shown.isEmpty) {
      _root.requestFocus();
      return;
    }
    _itemNodes[target].requestFocus();
    _reveal(target);
  }

  double get _itemExtent => widget.remote ? 156 : 104;

  void _reveal(int index) {
    if (!_scroll.hasClients) return;
    final double top = index * _itemExtent;
    final ScrollPosition p = _scroll.position;
    if (top < p.pixels || top + _itemExtent > p.pixels + p.viewportDimension) {
      _scroll.jumpTo(
        (top - _itemExtent * 0.5).clamp(0, p.maxScrollExtent).toDouble(),
      );
    }
  }

  void _pickSeason(int index) {
    if (index == _season || index < 0 || index >= _seasons.length) return;
    setState(() => _season = index);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _select(EYZFlowEpisode episode) {
    if (episode.catalogueId == widget.current?.catalogueId) {
      widget.onClose();
    } else {
      widget.onSelect(episode);
    }
  }

  /// Set while a Back press is served, cleared on the next frame: Android TV
  /// delivers one press twice, as a `goBack` key and as a route pop.
  bool _backServed = false;

  void _back() {
    if (_backServed) return;
    _backServed = true;
    SchedulerBinding.instance.addPostFrameCallback((_) => _backServed = false);
    widget.onClose();
  }

  int get _focusedItem =>
      _itemNodes.indexWhere((FocusNode n) => n.hasPrimaryFocus);

  int get _focusedTab =>
      _tabNodes.indexWhere((FocusNode n) => n.hasPrimaryFocus);

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    if (key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) _back();
      return KeyEventResult.handled;
    }
    final int item = _focusedItem;
    final int tab = _focusedTab;
    final bool tabs = _seasons.length > 1;
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_closeNode.hasPrimaryFocus) {
        (tabs ? _tabNodes[_season] : _firstItem())?.requestFocus();
      } else if (tab >= 0) {
        _firstItem()?.requestFocus();
      } else if (item >= 0 && item + 1 < _shown.length) {
        _itemNodes[item + 1].requestFocus();
        _reveal(item + 1);
      } else if (item < 0) {
        _focusCurrent();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (item > 0) {
        _itemNodes[item - 1].requestFocus();
        _reveal(item - 1);
      } else if (item == 0) {
        (tabs ? _tabNodes[_season] : _closeNode).requestFocus();
      } else if (tab >= 0) {
        _closeNode.requestFocus();
      } else if (!_closeNode.hasPrimaryFocus) {
        _focusCurrent();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      final int delta = key == LogicalKeyboardKey.arrowRight ? 1 : -1;
      if (tab >= 0) {
        final int to = tab + delta;
        if (to >= 0 && to < _seasons.length) {
          _pickSeason(to);
          _tabNodes[to].requestFocus();
        }
      }
      // Left and right never leave the panel for the controls behind it.
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  FocusNode? _firstItem() => _shown.isEmpty ? null : _itemNodes.first;

  @override
  void dispose() {
    _root.dispose();
    _closeNode.dispose();
    for (final FocusNode n in <FocusNode>[..._tabNodes, ..._itemNodes]) {
      n.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final EYZFlowStreamingLocalizations labels = episodeLabels(widget.language);
    final PlayerControlsTheme theme = widget.theme;
    final Color text = theme.textColor;
    final Color panel = theme.panelColor.withValues(alpha: 0.96);
    final bool remote = widget.remote;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop) _back();
      },
      child: Focus(
        focusNode: _root,
        onKeyEvent: _onKey,
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints box) {
            final bool narrow = box.maxWidth < 640;
            final double width = narrow
                ? box.maxWidth
                : (box.maxWidth * (remote ? 0.42 : 0.4)).clamp(360, 760);
            final EdgeInsets safe = MediaQuery.paddingOf(context);
            return Stack(
              fit: StackFit.expand,
              children: <Widget>[
                GestureDetector(
                  key: const Key('episodes_backdrop'),
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onClose,
                  child: const ColoredBox(color: Color(0x66000000)),
                ),
                Positioned(
                  top: 0,
                  bottom: 0,
                  right: 0,
                  width: width,
                  child: Semantics(
                    scopesRoute: true,
                    namesRoute: true,
                    explicitChildNodes: true,
                    label: labels.episodes,
                    child: Material(
                      color: panel,
                      child: Padding(
                        padding: EdgeInsets.only(
                          top: safe.top + (remote ? 32 : 12),
                          right: safe.right + (remote ? 32 : 8),
                          bottom: safe.bottom,
                          left: remote ? 32 : 12,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            _header(labels, text),
                            if (_seasons.length > 1) _tabs(labels, text),
                            const SizedBox(height: 8),
                            Expanded(child: _list(labels, text)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _header(EYZFlowStreamingLocalizations labels, Color text) {
    final double scale = widget.remote ? 1.4 : 1;
    final String? series = widget.seriesTitle;
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (series != null && series.isNotEmpty)
                Text(
                  series,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: text.withValues(alpha: 0.7),
                    fontSize: 13 * scale,
                  ),
                ),
              Text(
                labels.episodes,
                style: TextStyle(
                  color: text,
                  fontSize: 20 * scale,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
        _Focusable(
          key: const Key('episodes_close'),
          focusNode: _closeNode,
          theme: widget.theme,
          onPressed: widget.onClose,
          radius: 24 * scale,
          child: Padding(
            padding: EdgeInsets.all(8 * scale),
            child: Icon(
              Icons.close,
              color: text,
              size: 24 * scale,
              semanticLabel: labels.episodesClose,
            ),
          ),
        ),
      ],
    );
  }

  Widget _tabs(EYZFlowStreamingLocalizations labels, Color text) {
    final double scale = widget.remote ? 1.4 : 1;
    return Padding(
      padding: EdgeInsets.only(top: 8 * scale),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            for (final (int i, EpisodeSeason s) in _seasons.indexed)
              Padding(
                padding: EdgeInsets.only(right: 8 * scale),
                child: _Focusable(
                  key: ValueKey<String>('episodes_season_${s.season}'),
                  focusNode: _tabNodes[i],
                  theme: widget.theme,
                  selected: i == _season,
                  radius: 999,
                  onPressed: () => _pickSeason(i),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: 14 * scale,
                      vertical: 6 * scale,
                    ),
                    child: Text(
                      s.season == null
                          ? labels.episodes
                          : labels.episodesSeason(s.season!),
                      style: TextStyle(
                        color: text,
                        fontSize: 14 * scale,
                        fontWeight: i == _season
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _list(EYZFlowStreamingLocalizations labels, Color text) {
    final List<EYZFlowEpisode> shown = _shown;
    return ListView.builder(
      controller: _scroll,
      itemExtent: _itemExtent,
      itemCount: shown.length,
      padding: const EdgeInsets.only(bottom: 16),
      itemBuilder: (BuildContext context, int index) {
        final EYZFlowEpisode episode = shown[index];
        return _EpisodeRow(
          key: ValueKey<String>('episodes_item_${episode.catalogueId}'),
          episode: episode,
          current: episode.catalogueId == widget.current?.catalogueId,
          labels: labels,
          theme: widget.theme,
          remote: widget.remote,
          focusNode: _itemNodes[index],
          onPressed: () => _select(episode),
        );
      },
    );
  }
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({
    super.key,
    required this.episode,
    required this.current,
    required this.labels,
    required this.theme,
    required this.remote,
    required this.focusNode,
    required this.onPressed,
  });

  final EYZFlowEpisode episode;
  final bool current;
  final EYZFlowStreamingLocalizations labels;
  final PlayerControlsTheme theme;
  final bool remote;
  final FocusNode focusNode;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final double scale = remote ? 1.3 : 1;
    final Color text = theme.textColor;
    final double progress = episodeProgress(episode);
    final String title = episodeDisplayTitle(episode, labels);
    final Duration? duration = episode.duration;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: _Focusable(
        focusNode: focusNode,
        theme: theme,
        selected: current,
        radius: theme.radius * 0.5 + 4,
        onPressed: onPressed,
        semanticLabel: <String>[
          episodeBadge(episode),
          title,
          if (current) labels.episodesNowPlaying,
        ].where((String s) => s.isNotEmpty).join(', '),
        child: Padding(
          padding: EdgeInsets.all(6 * scale),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(theme.radius * 0.5),
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      const ColoredBox(color: Color(0xFF222222)),
                      if (episode.image case final Uri image)
                        Image.network(
                          image.toString(),
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                      if (!current)
                        Center(
                          child: Icon(
                            Icons.play_circle_fill,
                            color: Colors.white.withValues(alpha: 0.85),
                            size: 28 * scale,
                          ),
                        ),
                      if (progress > 0)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          height: 3,
                          child: FractionallySizedBox(
                            alignment: Alignment.centerLeft,
                            widthFactor: progress,
                            child: ColoredBox(color: theme.focusColor),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              SizedBox(width: 10 * scale),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Wrap(
                      spacing: 8,
                      children: <Widget>[
                        Text(
                          episodeBadge(episode),
                          style: TextStyle(
                            color: text,
                            fontSize: 12 * scale,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (duration != null)
                          Text(
                            labels.episodesMinutes(
                              (duration.inSeconds / 60).round(),
                            ),
                            style: TextStyle(
                              color: text.withValues(alpha: 0.7),
                              fontSize: 12 * scale,
                            ),
                          ),
                        if (current)
                          Text(
                            labels.episodesNowPlaying,
                            style: TextStyle(
                              color: theme.focusColor,
                              fontSize: 12 * scale,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                    if (title.isNotEmpty)
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: text,
                          fontSize: 14 * scale,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    if (episode.description case final String description)
                      Expanded(
                        child: Text(
                          description,
                          maxLines: remote ? 3 : 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: text.withValues(alpha: 0.7),
                            fontSize: 12 * scale,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A tappable, remote-focusable box: a ring in the focus colour while it has
/// focus, a faint fill while [selected].
class _Focusable extends StatefulWidget {
  const _Focusable({
    super.key,
    required this.focusNode,
    required this.theme,
    required this.onPressed,
    required this.child,
    this.selected = false,
    this.radius = 8,
    this.semanticLabel,
  });

  final FocusNode focusNode;
  final PlayerControlsTheme theme;
  final VoidCallback onPressed;
  final Widget child;
  final bool selected;
  final double radius;
  final String? semanticLabel;

  @override
  State<_Focusable> createState() => _FocusableState();
}

class _FocusableState extends State<_Focusable> {
  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_changed);
  }

  @override
  void didUpdateWidget(_Focusable old) {
    super.didUpdateWidget(old);
    if (!identical(old.focusNode, widget.focusNode)) {
      old.focusNode.removeListener(_changed);
      widget.focusNode.addListener(_changed);
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool focused = widget.focusNode.hasFocus;
    final BorderRadius radius = BorderRadius.circular(widget.radius);
    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.semanticLabel,
      child: Focus(
        focusNode: widget.focusNode,
        onKeyEvent: (FocusNode _, KeyEvent event) {
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.select ||
                  event.logicalKey == LogicalKeyboardKey.enter ||
                  event.logicalKey == LogicalKeyboardKey.numpadEnter ||
                  event.logicalKey == LogicalKeyboardKey.space)) {
            widget.onPressed();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            decoration: BoxDecoration(
              borderRadius: radius,
              color: widget.selected
                  ? widget.theme.textColor.withValues(alpha: 0.12)
                  : Colors.transparent,
              border: Border.all(
                color: focused ? widget.theme.focusColor : Colors.transparent,
                width: 2,
              ),
            ),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}
