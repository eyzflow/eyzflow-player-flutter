import 'package:flutter/widgets.dart';

/// Set by a player while something it draws covers the whole screen (the
/// recap), so the view's shared Close button steps aside.
class PlayerChromeCover extends InheritedWidget {
  const PlayerChromeCover({
    super.key,
    required this.covered,
    required super.child,
  });

  final ValueNotifier<bool> covered;

  static ValueNotifier<bool>? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PlayerChromeCover>()?.covered;

  @override
  bool updateShouldNotify(PlayerChromeCover old) =>
      !identical(old.covered, covered);
}
