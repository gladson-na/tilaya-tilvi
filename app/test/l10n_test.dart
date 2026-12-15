import 'package:flutter_test/flutter_test.dart';
import 'package:tilda_app/l10n.dart';

void main() {
  tearDown(() => initUiLang('en'));

  test('English stays English until a language is picked by hand', () {
    expect(tr('Settings'), 'Settings');
  });

  test('a picked language translates, and unknown text falls back to English', () {
    initUiLang('hi');
    expect(tr('Settings'), 'सेटिंग्स');
    expect(tr('Some text with no translation'), 'Some text with no translation');
  });

  test('every row has all seven columns', () {
    for (final r in kRows) {
      expect(r.length, kUiLangs.length, reason: r[0]);
    }
  });

  test('a bad saved code falls back to English', () {
    initUiLang('xx');
    expect(uiLang, 'en');
  });
}
