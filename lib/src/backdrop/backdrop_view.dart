import 'package:flutter/widgets.dart';

import 'backdrop_controller.dart';

/// The picture of an [EYZFlowBackdropController], for a page's background.
///
/// Transparent until the backdrop plays, then fades in over [fadeDuration];
/// it stays on a paused frame and goes away when the backdrop ends, fails or
/// closes, so the host's artwork beneath shows through. It takes no touch,
/// focus or accessibility: the page keeps all of them.
final class EYZFlowBackdropView extends StatelessWidget {
  const EYZFlowBackdropView({
    super.key,
    required this.controller,
    this.fadeDuration = const Duration(milliseconds: 600),
  });

  final EYZFlowBackdropController controller;
  final Duration fadeDuration;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeFocus(
      child: ExcludeSemantics(
        child: ListenableBuilder(
          listenable: controller,
          builder: (BuildContext context, Widget? _) {
            final EYZFlowBackdropVideo? video = controller.video;
            if (video == null) return const SizedBox.expand();
            final bool showing = switch (controller.status) {
              EYZFlowBackdropStatus.playing ||
              EYZFlowBackdropStatus.paused => true,
              _ => false,
            };
            return AnimatedOpacity(
              opacity: showing ? 1 : 0,
              duration: fadeDuration,
              curve: Curves.easeOut,
              // Mounted while transparent: the native player waits for its
              // surface before it loads.
              child: SizedBox.expand(child: video.build(context)),
            );
          },
        ),
      ),
    ),
  );
}
