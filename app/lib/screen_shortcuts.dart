import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'hotkey_win.dart';
import 'l10n.dart';
import 'personal_style.dart';
import 'widgets.dart';

/// Windows, once after the first setup (and again from Settings): one page per shortcut.
/// Next opens only after Tilaya's own key listener has really seen the keys, so the person leaves knowing they work.
class ShortcutsScreen extends StatefulWidget {
  const ShortcutsScreen({super.key, required this.style, required this.onDone});
  final PersonalStyle style;
  final VoidCallback onDone;

  @override
  State<ShortcutsScreen> createState() => _ShortcutsScreenState();
}

class _ShortcutsScreenState extends State<ShortcutsScreen> {
  int _page = 0;
  bool _worked = false;

  late final _pages = <({int id, IconData icon, List<int> keys, String title, String text})>[
    (
      id: kDictationId,
      icon: Icons.keyboard_voice_outlined,
      keys: widget.style.hotKeys,
      title: 'Type with your voice',
      text: 'Hold these keys, speak, then let go. Your words are typed where the cursor is, in any app.',
    ),
    (
      id: kMeetingId,
      icon: Icons.groups_outlined,
      keys: widget.style.meetingKeys,
      title: 'Start a meeting',
      text: 'Press these keys together. Pick Audio for people in the room, or Video for Zoom and YouTube, then press Start.',
    ),
    (
      id: kCaptureId,
      icon: Icons.crop_free,
      keys: kCaptureKeys,
      title: 'Ask about your screen',
      text: 'Press these keys together, then drag a box around anything. Tilaya tells you what it is. Esc cancels.',
    ),
  ];

  @override
  void initState() {
    super.initState();
    WinHotkey.practice = _pressed;
    HardwareKeyboard.instance.addHandler(_redraw);
  }

  @override
  void dispose() {
    WinHotkey.practice = null;
    HardwareKeyboard.instance.removeHandler(_redraw);
    super.dispose();
  }

  void _pressed(int id) {
    if (id == _pages[_page].id) setState(() => _worked = true);
  }

  bool _redraw(KeyEvent _) {
    setState(() {}); // each key cap lights up while it is down
    return false;
  }

  bool _isDown(int code) {
    final k = HardwareKeyboard.instance;
    return switch (code) {
      0x11 => k.isControlPressed,
      0x10 => k.isShiftPressed,
      0x12 => k.isAltPressed,
      0x5B => k.isMetaPressed,
      _ => k.logicalKeysPressed.any((l) => l.keyLabel.toUpperCase() == (code == 0x20 ? ' ' : hotkeyName(code).toUpperCase())),
    };
  }

  void _next() {
    if (_page == _pages.length - 1) {
      widget.onDone();
      return;
    }
    setState(() {
      _page++;
      _worked = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = _pages[_page];
    final last = _page == _pages.length - 1;
    return Scaffold(
      body: TilayaBody(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const TilayaMark(size: 40),
              const SizedBox(width: 12),
              Expanded(child: Text('${tr('Keyboard shortcuts')}  ${_page + 1}/${_pages.length}', style: const TextStyle(color: kSub, fontSize: 16))),
              TextButton(onPressed: widget.onDone, child: Text(tr('Skip'))),
            ]),
            const SizedBox(height: 32),
            Icon(p.icon, size: 48, color: kPrimary),
            const SizedBox(height: 16),
            Text(tr(p.title), textAlign: TextAlign.center, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, height: 1.2)),
            const SizedBox(height: 12),
            Text(tr(p.text), textAlign: TextAlign.center, style: const TextStyle(color: kSub, fontSize: 17, height: 1.5)),
            const SizedBox(height: 32),
            Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 12, children: [
              for (var i = 0; i < p.keys.length; i++) ...[
                if (i > 0) const Text('+', style: TextStyle(fontSize: 22, color: kSub)),
                _KeyCap(hotkeyName(p.keys[i]), lit: _worked || _isDown(p.keys[i])),
              ],
            ]),
            const SizedBox(height: 32),
            Center(
              child: TilayaStatus(
                text: _worked ? tr('That works!') : tr('Press the keys now. Nothing is recorded on this page.'),
                icon: _worked ? Icons.check_circle : Icons.keyboard_outlined,
              ),
            ),
            const SizedBox(height: 32),
            TapScale(child: FilledButton(onPressed: _worked ? _next : null, child: Text(last ? tr('Start using Tilaya') : tr('Next')))),
          ]),
        ),
      ),
    );
  }
}

class _KeyCap extends StatelessWidget {
  const _KeyCap(this.label, {required this.lit});
  final String label;
  final bool lit;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        constraints: const BoxConstraints(minWidth: 72),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        decoration: BoxDecoration(
          color: lit ? kPrimary : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: lit ? kPrimary : kLine, width: 2),
        ),
        child: Text(label, textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: lit ? Colors.white : kInk)),
      );
}
