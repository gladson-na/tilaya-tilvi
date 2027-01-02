import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tilda_app/hotkey_win.dart';
import 'package:tilda_app/personal_style.dart';
import 'package:tilda_app/screen_shortcuts.dart';
import 'package:tilda_app/widgets.dart';

void main() {
  testWidgets('each shortcut must be pressed before the next one is taught', (tester) async {
    var done = false;
    await tester.pumpWidget(MaterialApp(theme: tildaTheme(), home: ShortcutsScreen(style: PersonalStyle(), onDone: () => done = true)));
    bool open() => tester.widget<FilledButton>(find.byType(FilledButton)).onPressed != null;
    Future<void> step(int right, int wrong, String title) async {
      expect(find.text(title), findsOneWidget);
      expect(open(), false);
      WinHotkey.practice!(wrong);
      await tester.pump();
      expect(open(), false, reason: 'another shortcut must not count');
      WinHotkey.practice!(right);
      await tester.pump();
      expect(open(), true);
      await tester.ensureVisible(find.byType(FilledButton));
      await tester.tap(find.byType(FilledButton));
      await tester.pump(const Duration(milliseconds: 300));
    }

    await step(kDictationId, kMeetingId, 'Type with your voice');
    await step(kMeetingId, kCaptureId, 'Start a meeting');
    expect(done, false);
    await step(kCaptureId, kDictationId, 'Ask about your screen');
    expect(done, true);
    await tester.pumpWidget(const SizedBox());
    expect(WinHotkey.practice, null, reason: 'the shortcuts must do their real job again');
  });
}
