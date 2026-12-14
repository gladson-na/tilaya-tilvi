import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'personal_style.dart';

/// Windows: hold the two chosen keys to talk, let go to stop, and the words are typed into the active box.
/// Nothing records unless both keys are held, so a forgotten press costs nothing.
final kHotkeyCodes = <String, int>{
  'Ctrl': 0x11, 'Shift': 0x10, 'Alt': 0x12, 'Win': 0x5B, 'Space': 0x20, 'CapsLock': 0x14,
  for (var i = 1; i <= 12; i++) 'F$i': 0x6F + i,
  for (var c = 65; c <= 90; c++) String.fromCharCode(c): c,
};

String hotkeyName(int code) => kHotkeyCodes.entries.firstWhere((e) => e.value == code, orElse: () => MapEntry('$code', code)).key;

/// The app's navigator, so a shortcut can open a screen from anywhere in the app.
final kAppNav = GlobalKey<NavigatorState>();

const kDictationId = 1;
const kMeetingId = 2;

class WinHotkey {
  WinHotkey(this.style, this.mic, {this.onMeeting = _noMeeting});
  final PersonalStyle style;
  final Mic mic;
  /// Called when the meeting shortcut is pressed. The meeting screen is built separately.
  final Future<void> Function() onMeeting;
  static Future<void> _noMeeting() async {}
  static const _ch = MethodChannel('tilda/hotkey');
  bool _recording = false;

  Future<void> install() async {
    if (!Platform.isWindows) return;
    _ch.setMethodCallHandler((c) async {
      final id = c.arguments as int;
      if (c.method == 'down' && id == kDictationId) await _down();
      if (c.method == 'down' && id == kMeetingId) await onMeeting();
      if (c.method == 'up' && id == kDictationId) await _up();
    });
    try {
      await _ch.invokeMethod('setKeys', [kDictationId, 1, ...style.hotKeys]);
      await _ch.invokeMethod('setKeys', [kMeetingId, 0, ...style.meetingKeys]);
    } on MissingPluginException {
      // The Windows build without the native hook: the hotkey simply stays off.
    }
  }

  Future<void> _down() async {
    if (_recording || style.myLangs.isEmpty) return;
    _recording = await mic.start((_) {});
  }

  Future<void> _up() async {
    if (!_recording) return;
    _recording = false;
    final wav = await mic.stop();
    if (wav.isEmpty) return;
    try {
      final j = await Api.transcribe(wav, 'auto', style.myLangs.toList(), fast: true, ext: mic.ext);
      final text = (j['text'] ?? '').toString().trim();
      if (text.isNotEmpty) await _ch.invokeMethod('typeText', text);
    } catch (_) {
      // Nothing is typed when the server cannot be reached; the words are not kept anywhere.
    }
  }
}

/// Settings: pick the two keys. Saved on this device.
Future<void> pickHotkeys(BuildContext context, PersonalStyle style, Future<void> Function() onSaved) async {
  var a = style.hotKeys[0];
  var b = style.hotKeys[1];
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      DropdownButton<int> pick(int v, void Function(int) on) => DropdownButton<int>(
            value: v,
            items: [for (final e in kHotkeyCodes.entries) DropdownMenuItem(value: e.value, child: Text(e.key))],
            onChanged: (x) => set(() => on(x!)),
          );
      return AlertDialog(
        title: const Text('Hotkey: hold both to talk'),
        content: Row(mainAxisSize: MainAxisSize.min, children: [
          pick(a, (x) => a = x),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Text('+')),
          pick(b, (x) => b = x),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              if (a == b) return;
              style.hotKeys = [a, b];
              await style.save();
              await onSaved();
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Save'),
          ),
        ],
      );
    }),
  );
}
