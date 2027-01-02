import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tilda_app/meeting_screen.dart';
import 'package:tilda_app/personal_style.dart';
import 'package:tilda_app/store.dart';
import 'package:tilda_app/widgets.dart';

/// A meeting from start to end in real time, with a stand-in microphone and server.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('text comes live, a dropped connection loses nothing, X asks first, Stop saves', (tester) async {
    final dir = Directory.systemTemp.createTempSync('meeting');
    final m = tester.binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    m.setMockMethodCallHandler(const MethodChannel('xyz.luan/audioplayers'), (_) async => null);
    m.setMockMethodCallHandler(const MethodChannel('xyz.luan/audioplayers.global'), (_) async => null);
    var path = '';
    m.setMockMethodCallHandler(const MethodChannel('com.llfbandit.record/messages'), (c) async {
      switch (c.method) {
        case 'hasPermission' || 'isEncoderSupported':
          return true;
        case 'start':
          path = (c.arguments as Map)['path'] as String;
          File(path).writeAsBytesSync(List.filled(2000, 1));
        case 'stop':
          return path;
        case 'getAmplitude':
          return {'current': -60.0, 'max': -60.0};
      }
      return null;
    });
    var online = true, sent = 0;
    final server = MockClient((r) async {
      if (!online) throw http.ClientException('no internet');
      if (r.url.path.endsWith('/transcribe')) return http.Response('{"text":"line ${++sent}","language":"en-IN","speaker":${sent % 2}}', 200);
      return http.Response('{}', 200);
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(theme: tildaTheme(), home: MeetingScreen(style: PersonalStyle(), video: false, capSeconds: 300)));
      Future<void> wait(int s) async {
        for (var i = 0; i < s * 2; i++) {
          await tester.pump(const Duration(milliseconds: 500));
        }
      }

      await wait(14);
      expect(sent, 1, reason: 'the first piece goes out after about 10 seconds, while recording');
      expect(find.byTooltip('Pause'), findsOneWidget);

      await tester.tap(find.byTooltip('Cancel and discard'));
      await wait(1);
      await tester.tap(find.text('Keep recording'));
      await wait(1);
      expect(find.byTooltip('Pause'), findsOneWidget, reason: 'still recording');

      online = false;
      await wait(10);
      await tester.tap(find.byTooltip('Stop and save'));
      await wait(3);
      expect(find.text('Try again'), findsOneWidget);
      expect(sent, 1);

      online = true;
      await tester.tap(find.text('Try again'));
      await wait(3);
      expect(find.text('Try again'), findsNothing);
      expect(sent, greaterThan(1));
      final note = Store.items.single.parts['spoken']!;
      for (var i = 1; i <= sent; i++) {
        expect(note, contains('line $i'), reason: 'every piece is in the saved note');
      }
      expect(note, contains('Person 2'));
      await tester.pumpWidget(const SizedBox());
      await wait(1);
    }, () => server);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
