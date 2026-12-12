import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'api.dart';
import 'personal_style.dart';
import 'widgets.dart';

/// Two people, two languages. The other person's side is at the top, turned around so they can
/// read it; yours is at the bottom. Hold your button, speak, let go: the phone says it in their language.
class TranslateScreen extends StatefulWidget {
  final PersonalStyle style;
  const TranslateScreen({super.key, required this.style});

  @override
  State<TranslateScreen> createState() => _TranslateScreenState();
}

class _TranslateScreenState extends State<TranslateScreen> {
  final _mic = Mic();
  final _player = AudioPlayer();
  final _tts = FlutterTts();
  late String _me;
  String _other = 'en-IN';
  String _meHeard = '', _otherHeard = ''; // what each person said, in their own language
  String _toMe = '', _toOther = ''; // what each person should read
  bool _recMe = false, _recOther = false, _busy = false;
  String _status = '';
  int _downAt = 0;
  bool _ttsDown = false;
  bool _buds = false; // earbud mode: my side plays in the right ear, the other person's in the left

  @override
  void initState() {
    super.initState();
    final mine = widget.style.myLangs;
    _me = mine.isNotEmpty ? mine.first : 'hi-IN';
    if (_me == _other) _other = 'hi-IN';
    _tts.awaitSpeakCompletion(true);
    unawaited(Api.wake());
  }

  @override
  void dispose() {
    _mic.dispose();
    _player.dispose();
    _tts.stop();
    super.dispose();
  }

  void _set(VoidCallback f) {
    if (mounted) setState(f);
  }

  bool _holding = false; // the finger is still on the button

  Future<void> _down(bool me) async {
    if (_busy || _mic.on) return;
    _holding = true;
    _downAt = DateTime.now().millisecondsSinceEpoch;
    final ok = await _mic.start((_) {});
    if (!ok) {
      _holding = false;
      _set(() => _status = 'Allow the microphone.');
      return;
    }
    if (!_holding) {
      // let go before the microphone was ready: do not leave it recording
      await _mic.stop();
      return;
    }
    _set(() {
      _recMe = me;
      _recOther = !me;
      _status = '';
    });
  }

  Future<void> _up(bool me) async {
    _holding = false;
    if (!_mic.on) return;
    final held = DateTime.now().millisecondsSinceEpoch - _downAt;
    final wav = await _mic.stop();
    _set(() {
      _recMe = false;
      _recOther = false;
    });
    if (held < 600 || wav.length < 600) {
      _set(() => _status = 'Keep holding while you speak.');
      return;
    }
    await _process(me, wav);
  }

  Future<void> _process(bool me, Uint8List wav) async {
    final src = me ? _me : _other;
    final dst = me ? _other : _me;
    _set(() {
      _busy = true;
      _status = 'Reading...';
    });
    try {
      final j = await Api.transcribe(wav, src, [src], ext: _mic.ext);
      final said = ((j['text'] ?? '') as String).trim();
      if (said.isEmpty) {
        _set(() => _status = 'Not heard. Hold and try again.');
        return;
      }
      _set(() => _status = 'Translating...');
      final out = await Api.translate(said, src, dst);
      _set(() {
        if (me) {
          _meHeard = said;
          _toOther = out;
        } else {
          _otherHeard = said;
          _toMe = out;
        }
        _status = '';
      });
      await _speak(out, dst, me);
    } catch (_) {
      _set(() => _status = 'No internet. Try again.');
    } finally {
      _set(() => _busy = false);
    }
  }

  Future<void> _speak(String text, String lang, bool me) async {
    try {
      if (!_ttsDown) {
        final b = await Api.speak(text, lang, pan: _buds ? (me ? 'l' : 'r') : null);
        if (b != null) {
          final done = _player.onPlayerComplete.first;
          await _player.play(BytesSource(b));
          await done.timeout(const Duration(seconds: 90));
          return;
        }
        _ttsDown = true;
      }
      await _tts.setLanguage(lang == 'od-IN' ? 'or-IN' : lang);
      await _tts.speak(text);
    } catch (_) {}
  }

  Widget _ear(String side, bool lit, Color accent) => Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: lit ? accent : Colors.transparent,
          border: Border.all(color: lit ? accent : kLine, width: 2),
        ),
        child: Text(side, style: TextStyle(color: lit ? Colors.white : kSub, fontWeight: FontWeight.w800, fontSize: 18)),
      );

  /// Picture of which earbud this person wears: the other person on the left, me on the right.
  Widget _earGuide(bool me, Color accent) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          _ear('L', !me, accent),
          const SizedBox(width: 10),
          Icon(me ? Icons.person : Icons.people_alt, color: accent, size: 28),
          const SizedBox(width: 10),
          _ear('R', me, accent),
        ]),
      );

  Widget _panel(bool me, {bool rotateOther = true}) {
    final lang = me ? _me : _other;
    final read = me ? _toMe : _toOther; // the big text this person reads
    final said = me ? _meHeard : _otherHeard;
    final rec = me ? _recMe : _recOther;
    final body = Container(
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: me ? kMint : kPeach, borderRadius: BorderRadius.circular(24), border: rec ? Border.all(color: kPrimary, width: 2.5) : null),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text(me ? 'You' : 'Other person', style: const TextStyle(color: kSub, fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(width: 10),
          Expanded(
            child: DropdownButton<String>(
              isExpanded: true,
              isDense: true,
              dropdownColor: Colors.white,
              underline: const SizedBox.shrink(),
              value: lang,
              style: const TextStyle(color: kPrimary, fontSize: 18, fontWeight: FontWeight.w700),
              items: [for (final e in kLangs.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => _set(() => me ? _me = v ?? _me : _other = v ?? _other),
            ),
          ),
        ]),
        if (_buds) _earGuide(me, kPrimary),
        Expanded(
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(read.isEmpty ? 'Tap and hold the button to speak' : read, style: TextStyle(color: read.isEmpty ? kSub : kInk, fontSize: read.isEmpty ? 18 : 28, fontWeight: FontWeight.w700, height: 1.25)),
              if (said.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(said, style: const TextStyle(color: kSub, fontSize: 15)),
                ),
            ]),
          ),
        ),
        const SizedBox(height: 8),
        // raw touches, not tap gestures: a long press would otherwise cancel the tap and stop the recording early
        Semantics(
          button: true,
          label: 'Hold to speak ${kLangs[lang] ?? ''}',
          child: Listener(
            onPointerDown: (_) => _down(me),
            onPointerUp: (_) => _up(me),
            onPointerCancel: (_) => _up(me),
            child: AnimatedContainer(
              duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150),
              height: 64,
              decoration: BoxDecoration(
                color: rec ? const Color(0xFF084A3F) : kPrimary,
                borderRadius: BorderRadius.circular(32),
              ),
              alignment: Alignment.center,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.mic, color: Colors.white),
                const SizedBox(width: 8),
                Text(rec ? 'Speak now...' : 'Hold to speak',
                    style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
              ]),
            ),
          ),
        ),
      ]),
    );
    return Expanded(child: me || !rotateOther ? body : Transform.rotate(angle: math.pi, child: body));
  }

  @override
  Widget build(BuildContext context) {
    final controls = Row(children: [
      IconButton(
        onPressed: () => Navigator.of(context).maybePop(),
        icon: const Icon(Icons.arrow_back),
        tooltip: 'Back',
      ),
      Expanded(
        child: Semantics(
          liveRegion: true,
          child: Text(
            _status.isEmpty ? 'Translate' : _status,
            textAlign: TextAlign.center,
            style: const TextStyle(color: kInk, fontWeight: FontWeight.w700),
          ),
        ),
      ),
      IconButton(
        isSelected: _buds,
        icon: const Icon(Icons.headphones_outlined),
        selectedIcon: const Icon(Icons.headphones, color: kPrimary),
        tooltip: _buds ? 'Turn off earphone mode' : 'Turn on earphone mode',
        onPressed: () => _set(() {
          _buds = !_buds;
          _status = '';
        }),
      ),
    ]);
    return Scaffold(
      body: TilayaBody(
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth >= 600) {
              return Column(children: [
                controls,
                Expanded(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    _panel(true),
                    _panel(false, rotateOther: false),
                  ]),
                ),
              ]);
            }
            return Column(children: [_panel(false), controls, _panel(true)]);
          },
        ),
      ),
    );
  }
}
