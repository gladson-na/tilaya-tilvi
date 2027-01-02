import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tilda_app/callwords.dart';
import 'package:tilda_app/personal_style.dart';

void main() {
  final s = PersonalStyle();

  test('call-words and Tilaya are stripped from the start', () {
    expect(CallWords.strip('Ae Tilaya, capture this', s), 'capture this');
    expect(CallWords.strip('hey tilaya what is the weather', s), 'what is the weather');
    expect(CallWords.strip('Suno Tiliya I have a complaint', s), 'I have a complaint');
    expect(CallWords.strip('Oye टिलाया कैमरा खोलो', s), 'कैमरा खोलो');
    expect(CallWords.strip('ए तिलाया मौसम कैसा है', s), 'मौसम कैसा है');
  });

  test('the old Tilda-family names still work, for anyone already trained on them', () {
    expect(CallWords.strip('Ae Tilda, capture this', s), 'capture this');
    expect(CallWords.strip('Suno Telda I have a complaint', s), 'I have a complaint');
    expect(CallWords.strip('Oye टिल्डा कैमरा खोलो', s), 'कैमरा खोलो');
    expect(CallWords.strip('Arre Tilde read this', s), 'read this');
  });

  test('ordinary sentences are left alone', () {
    expect(CallWords.strip('what time is it', s), 'what time is it');
    expect(CallWords.strip('Tilaya', s), 'Tilaya');
    expect(CallWords.called('okay now what', s), false);
    expect(CallWords.called('Hey Tilaya', s), true);
  });

  test('practice accepts the name written in other Indian scripts', () {
    for (final h in ['ஹே டில்டா', 'హే టిల్డా', 'হে টিল্ডা', 'ହେ ଟିଲଡା', 'ಹೇ ಟಿಲ್ಡಾ', 'ഹേ ടിൽഡാ', 'હે ટિલ્ડા', 'ਹੇ ਟਿਲਡਾ']) {
      expect(CallWords.learn(h, PersonalStyle()), true, reason: h);
    }
    expect(CallWords.learn('good morning everyone', PersonalStyle()), false);
  });

  test('practice is kind to how phones mishear the name', () {
    for (final h in [
      'hey tillie', 'a dilla', 'hey zelda', 'hey tilly', 'ae telda', 'oye dilda', 'hey till the', 'Hai till the',
      'hey tell the', 'Airtel da', 'hey', 'hey tilaiya', 'ae teliya', 'oye dilaya',
    ]) {
      expect(CallWords.learn(h, PersonalStyle()), true, reason: h);
    }
    for (final h in ['hello there', 'okay now what', 'good morning everyone']) {
      expect(CallWords.learn(h, PersonalStyle()), false, reason: h);
    }
  });

  test('"that was me" keeps exactly what the engine wrote', () {
    final t = PersonalStyle();
    expect(CallWords.learnConfirmed('Hey Zilla.', t), true);
    expect(CallWords.called('hey zilla open camera', t), true);
    expect(CallWords.learnConfirmed('one two three four five', t), false);
  });

  test('practice learns how the engine wrote the call', () {
    final t = PersonalStyle();
    expect(CallWords.learn('Suno Telda.', t), true);
    expect(CallWords.learn('good morning everyone', t), false);
    expect(t.callHeard.contains('suno telda'), true);
    expect(CallWords.strip('Suno Telda open the camera', t), 'open the camera');
  });

  testWidgets('voice setup shows the phrases and keeps Done locked until practised', (tester) async {
    await tester.pumpWidget(MaterialApp(home: CallWordsScreen(style: PersonalStyle(), onDone: () {})));
    expect(find.text('Say hello to Tilaya'), findsOneWidget);
    expect(find.text('Hey Tilaya'), findsOneWidget);
    expect(find.text('Skip'), findsOneWidget);
    final done = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Done'));
    expect(done.onPressed, isNull);
  });

  testWidgets('voice setup: every phrase, the mic and Done are on one screen, nothing to scroll for', (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final (size, scale) in const [(Size(360, 640), 0.6), (Size(393, 800), 0.8), (Size(1000, 680), 0.6)]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        // the test font is about twice as wide as a real one
        builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
        home: CallWordsScreen(style: PersonalStyle(), onDone: () {}),
      ));
      await tester.tap(find.text('Hey Tilaya')); // the fullest page: a phrase picked, with its "Hear it" button
      await tester.pump();
      expect(tester.takeException(), isNull);
      final pos = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      expect(pos.maxScrollExtent, 0, reason: 'at $size there must be nothing below the edge');
    }
  });
}
