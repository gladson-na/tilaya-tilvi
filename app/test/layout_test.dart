import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tilda_app/demo_code_screen.dart';
import 'package:tilda_app/l10n.dart';
import 'package:tilda_app/meeting_screen.dart';
import 'package:tilda_app/personal_style.dart';
import 'package:tilda_app/screen_home.dart';
import 'package:tilda_app/screen_shortcuts.dart';
import 'package:tilda_app/screen_signup.dart';
import 'package:tilda_app/widgets.dart';

/// Every first-run page, Home and the meeting box, in every language, on a small phone, a short window and a big one.
/// An overflow (the yellow and black stripes) fails the test.
void main() {
  tearDown(() => initUiLang('en'));
  void noop() {}
  final pages = <String, Widget Function()>{
    'setup': () => SetupScreen(style: PersonalStyle(), onDone: noop, onBack: noop),
    'demo code': () => DemoCodeScreen(style: PersonalStyle(), onDone: noop),
    'sign-up': () => SignUpScreen(style: PersonalStyle(), onDone: noop),
    'shortcuts': () => ShortcutsScreen(style: PersonalStyle(), onDone: noop),
    'home': () => HomeScreen(onTalk: noop, onCapture: noop, onNotes: noop, onTranslate: noop, onSettings: noop),
    'meeting box': () => Builder(builder: (c) => Center(child: TextButton(onPressed: () => showMeetingSetup(c, PersonalStyle()), child: const Text('go')))),
  };
  for (final p in pages.entries) {
    testWidgets('${p.key} fits everywhere', (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final size in const [Size(320, 568), Size(640, 400), Size(1280, 720)]) {
        await tester.binding.setSurfaceSize(size);
        for (final lang in kUiLangs.keys) {
          initUiLang(lang);
          await tester.pumpWidget(MaterialApp(
            key: UniqueKey(),
            theme: tildaTheme(),
            // the test font is about twice as wide as a real one, so 0.7 is like a phone set to larger text
            builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: true, textScaler: const TextScaler.linear(0.7)), child: child!),
            home: p.value(),
          ));
          await tester.pump(const Duration(seconds: 9));
          if (p.key == 'meeting box') {
            await tester.tap(find.text('go'));
            await tester.pump(const Duration(seconds: 1));
            expect(find.byType(AlertDialog), findsOneWidget);
          }
          expect(tester.takeException(), isNull, reason: '${p.key} in $lang at $size');
          if (p.key == 'meeting box') {
            Navigator.of(tester.element(find.byType(AlertDialog))).pop();
            await tester.pump(const Duration(seconds: 1));
          }
        }
      }
    });
  }
}
