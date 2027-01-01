import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tilda_app/screen_home.dart';
import 'package:tilda_app/widgets.dart';

void main() {
  testWidgets('branded home fits narrow screens and routes to the existing tools', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final actions = <String>[];
    await tester.pumpWidget(MaterialApp(
      theme: tildaTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      ),
      home: HomeScreen(
        onTalk: () => actions.add('talk'),
        onCapture: () => actions.add('capture'),
        onNotes: () => actions.add('notes'),
        onTranslate: () => actions.add('translate'),
        onSettings: () => actions.add('settings'),
      ),
    ));
    await tester.pump(const Duration(seconds: 9));
    expect(find.byType(TilayaMark), findsOneWidget);

    for (final label in ['Start talking', 'Capture', 'Take notes', 'Translate']) {
      final target = find.text(label);
      await tester.scrollUntilVisible(target, 120); // the list builds rows only when they come into view
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pump();
    }
    await tester.scrollUntilVisible(find.byTooltip('Settings'), -120);
    await tester.tap(find.byTooltip('Settings'));
    expect(actions, ['talk', 'capture', 'notes', 'translate', 'settings']);
    expect(tester.takeException(), isNull);

    await tester.binding.setSurfaceSize(const Size(1300, 800));
    await tester.pump();
    expect(tester.getSize(find.byType(ListView)).width, 680);
    expect(tester.takeException(), isNull);
  });
}
