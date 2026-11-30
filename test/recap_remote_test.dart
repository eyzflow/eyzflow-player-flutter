import 'package:eyzflow_player/eyzflow_player.dart';
import 'package:eyzflow_player/src/recap/recap_controller.dart';
import 'package:eyzflow_player/src/recap/recap_slideshow.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

RecapSlide _slide(int i) => RecapSlide(
  start: i * 10.0,
  end: i * 10.0 + 10,
  image: 'images/$i.jpg',
  at: 60.0 * (i + 1),
  ownMoment: true,
  priority: null,
  title: 'Slide $i',
  body: 'Text $i.',
);

void main() {
  late RecapShow show;
  late int closed;

  Future<void> mount(WidgetTester tester, {required bool remote}) async {
    closed = 0;
    show = RecapShow(
      session: RecapSession(
        recap: EYZFlowRecap(
          url: Uri.parse('https://cdn.test/recap.en.vtt'),
          language: 'en',
          title: 'Film',
          slides: <RecapSlide>[for (int i = 0; i < 4; i++) _slide(i)],
        ),
        kind: RecapKind.film,
        slides: <RecapSlide>[for (int i = 0; i < 4; i++) _slide(i)],
        video: false,
      ),
      sound: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RecapSlideshow(
            show: show,
            remote: remote,
            onClose: () => closed++,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

  for (final bool remote in <bool>[true, false]) {
    group(remote ? 'TV remote' : 'keyboard', () {
      testWidgets('opens with no button focused; left and right step', (
        tester,
      ) async {
        await mount(tester, remote: remote);
        expect(focused(), 'recap.root');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(show.state.index, 1);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(show.state.index, 2);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();
        expect(show.state.index, 1);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
        show.dispose();
      });

      testWidgets('OK pauses and resumes; media keys work everywhere', (
        tester,
      ) async {
        await mount(tester, remote: remote);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump();
        expect(show.paused, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(show.paused, isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
        await tester.pump();
        expect(show.paused, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.mediaFastForward);
        await tester.pump();
        expect(show.state.index, 1);
        await tester.sendKeyEvent(LogicalKeyboardKey.mediaRewind);
        await tester.pump();
        expect(show.state.index, 0);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
        show.dispose();
      });

      testWidgets('Down goes to the buttons; there left and right move focus, '
          'and Up or Back return to stepping', (tester) async {
        await mount(tester, remote: remote);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(focused(), 'recap.playPause');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        // Focus moved to Next; the slide did not change.
        expect(focused(), isNot('recap.playPause'));
        expect(show.state.index, 0);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(focused(), 'recap.root');

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        // `escape` stands in for Back and Tizen's Return (`goBack`), which
        // has no simulatable physical key.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(focused(), 'recap.root');
        expect(closed, 0);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
        show.dispose();
      });

      testWidgets('Right from the buttons reaches Continue watching, and OK '
          'on it closes the recap', (tester) async {
        await mount(tester, remote: remote);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(focused(), 'recap.playPause');
        for (int i = 0; i < 4 && focused() != 'recap.continue'; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump();
        }
        expect(focused(), 'recap.continue');
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pump();
        expect(closed, 1);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
        show.dispose();
      });

      testWidgets('on the last slide, with Next off, Right from Play still '
          'reaches Continue watching', (tester) async {
        await mount(tester, remote: remote);
        for (int i = 0; i < 3; i++) {
          show.forward();
          await tester.pump();
        }
        await tester.pump(const Duration(seconds: 30));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(focused(), 'recap.playPause');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(focused(), 'recap.continue');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
        show.dispose();
      });

      testWidgets('Back on the slideshow closes the recap', (tester) async {
        await mount(tester, remote: remote);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        expect(closed, 1);
        // A second delivery of the same press in the same frame (Android TV
        // sends Back as a key and as a route pop) closes nothing more.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        expect(closed, 1);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
        show.dispose();
      });
    });
  }
}
