import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'l10n.dart';
import 'capture_explain.dart';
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
const kCaptureId = 3;
/// Win + Shift + Ctrl + S: drag a box on the screen and Tilaya says what is in it.
const kCaptureKeys = [0x5B, 0x10, 0x11, 0x53];

class WinHotkey {
  WinHotkey(this.style, this.mic, {this.onMeeting = _noMeeting});
  final PersonalStyle style;
  final Mic mic;
  /// Called when the meeting shortcut is pressed. The meeting screen is built separately.
  final Future<void> Function() onMeeting;
  static Future<void> _noMeeting() async {}
  static const _ch = MethodChannel('tilda/hotkey');
  /// While the shortcut lesson is open, presses go to it and do nothing else: no recording, no meeting, no capture.
  static void Function(int id)? practice;
  bool _recording = false;

  Future<void> install() async {
    if (!Platform.isWindows) return;
    _ch.setMethodCallHandler((c) async {
      final id = c.arguments as int;
      if (practice != null) {
        if (c.method == 'down') practice!(id);
        return;
      }
      if (c.method == 'down' && id == kDictationId) await _down();
      if (c.method == 'down' && id == kMeetingId) {
        await _ch.invokeMethod('raise'); // pressed from Zoom: the question must be seen
        await onMeeting();
      }
      if (c.method == 'down' && id == kCaptureId) await _capture();
      if (c.method == 'up' && id == kDictationId) await _up();
      if (c.method == 'cancel' && id == kDictationId) await _cancel(); // more keys were added: a different shortcut
    });
    try {
      await _ch.invokeMethod('setKeys', [kDictationId, 1, ...style.hotKeys]);
      await _ch.invokeMethod('setKeys', [kMeetingId, 0, ...style.meetingKeys]);
      await _ch.invokeMethod('setKeys', [kCaptureId, 2, ...kCaptureKeys]); // 2: tap, and Windows' own Win+Shift+S stays quiet
    } on MissingPluginException {
      // The Windows build without the native hook: the hotkey simply stays off.
    }
  }

  Future<void> _down() async {
    if (_recording || style.myLangs.isEmpty) return;
    _recording = await mic.start((_) {});
  }

  Future<void> _cancel() async {
    if (!_recording) return;
    _recording = false;
    await mic.stop(); // what was heard is dropped, nothing is typed
  }

  bool _grabbing = false;

  Future<void> _capture() async {
    if (_grabbing) return;
    _grabbing = true;
    try {
      final got = await _ch.invokeMethod<Map<Object?, Object?>>('grabRegion');
      if (got == null) return; // cancelled
      final png = await pixelsToPng(got['bytes'] as Uint8List, got['w'] as int, got['h'] as int);
      final ctx = kAppNav.currentContext;
      if (ctx != null && ctx.mounted) await showCaptureExplain(ctx, style, png);
    } on MissingPluginException {
      // The Windows build without the native hook: nothing to capture with.
    } finally {
      _grabbing = false;
    }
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

/// Settings: pick 2 to 5 keys. Saved on this device.
Future<void> pickHotkeys(BuildContext context, PersonalStyle style, Future<void> Function() onSaved) async {
  final keys = [...style.hotKeys];
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      return AlertDialog(
        title: Text(tr('Hotkey: hold all of them to talk')),
        content: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (var i = 0; i < keys.length; i++) ...[
            if (i > 0) Text(tr('+')),
            DropdownButton<int>(
              value: keys[i],
              items: [for (final e in kHotkeyCodes.entries) DropdownMenuItem(value: e.value, child: Text(e.key))],
              onChanged: (x) => set(() => keys[i] = x!),
            ),
          ],
          if (keys.length < 5) IconButton(tooltip: 'Add a key', icon: const Icon(Icons.add), onPressed: () => set(() => keys.add(0x20))),
          if (keys.length > 2) IconButton(tooltip: 'Remove the last key', icon: const Icon(Icons.remove), onPressed: () => set(keys.removeLast)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
          FilledButton(
            onPressed: () async {
              if (keys.toSet().length != keys.length) return; // the same key twice cannot be held twice
              style.hotKeys = keys;
              await style.save();
              await onSaved();
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text(tr('Save')),
          ),
        ],
      );
    }),
  );
}
