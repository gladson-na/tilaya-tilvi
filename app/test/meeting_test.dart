import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tilda_app/api.dart';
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
    void quiet(String channel) => m.setMockMethodCallHandler(MethodChannel(channel), (_) async => null);
    quiet('xyz.luan/audioplayers.global');
    quiet('xyz.luan/audioplayers.global/events');
    m.setMockMethodCallHandler(const MethodChannel('xyz.luan/audioplayers'), (c) async {
      if (c.method == 'create') quiet('xyz.luan/audioplayers/events/${(c.arguments as Map)['playerId']}');
      return null;
    });
    var path = '';
    m.setMockMethodCallHandler(const MethodChannel('com.llfbandit.record/messages'), (c) async {
      switch (c.method) {
        case 'create':
          final id = (c.arguments as Map)['recorderId'];
          quiet('com.llfbandit.record/events/$id');
          quiet('com.llfbandit.record/eventsRecord/$id');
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
    HttpOverrides.global = null; // flutter_test blocks the network; this talks only to the small server below
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    Api.base = 'http://127.0.0.1:${server.port}';
    server.listen((r) async {
      await r.drain<void>();
      if (!online) {
        (await r.response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode(r.uri.path.endsWith('/transcribe') ? {'text': 'line ${++sent}', 'language': 'en-IN', 'speaker': sent % 2} : {}));
      await r.response.close();
    });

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
      await server.close(force: true);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
