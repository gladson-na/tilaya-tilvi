import 'package:flutter/material.dart';

import 'live_stt.dart';
import 'personal_style.dart';
import 'widgets.dart';

/// How people in India call someone: "Hey Suresh", "Ae Suresh", "Oye Suresh", "Arre Suresh".
/// Tilda answers to any of these before her name. The person picks the ones they use, practises them,
/// and Tilda remembers how the phone's speech engine writes that person's voice saying them.
class CallWords {
  static const options = {
    'hey': 'Hey',
    'ae': 'Ae',
    'oye': 'Oye',
    'oi': 'Oi',
    'o': 'O',
    'arre': 'Arre',
    'suno': 'Suno',
    'ok': 'Ok',
  };

  // Speech engines write the name many ways: Tilda, Tilde, Telda, Hilda, टिल्डा, तिल्दा ...
  static const _name = r'(?:[td][iyeu]l+[dt]?[aeu]r?|hilda|hilder|[टत]िल्?[डद][ाेा]?)';
  static const _calls = r'(?:hey|hi|hello|ae|ay|aye|eh|a|oye|oi|o|oh|arre|are|suno|ok|okay|हे|हेलो|ए|ऐ|ओय|ओ|अरे|सुनो|ओके)';

  // Tamil, Telugu, Bengali, Odia and the other scripts write the name in their own letters: consonant + i/e sign + a few more letters.
  // Used only in practice (a few words said on purpose); the wake check keeps the strict pattern above.
  static const _indicName = r'[\u0900-\u0D7F][\u093F\u0947\u09BF\u09C7\u0A3F\u0A47\u0ABF\u0AC7\u0B3F\u0B47\u0BBF\u0BC6\u0BC7\u0C3F\u0C47\u0CBF\u0CC7\u0D3F\u0D47][\u0900-\u0D7F]{1,4}';

  static RegExp _re(PersonalStyle s) {
    final learned = s.callHeard.where((e) => e.trim().isNotEmpty).map((e) => RegExp.escape(e.trim().toLowerCase())).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final heard = learned.isEmpty ? '' : '(?:${learned.join('|')})|';
    return RegExp('^\\s*(?:\\S+\\s+)?(?:$heard(?:$_calls[\\s,.!?-]+)?$_name)(?=[\\s,.!?-]|\$)[\\s,.!?-]*', caseSensitive: false, unicode: true);
  }

  /// True when the sentence starts with a call-word and Tilda's name.
  static bool called(String text, PersonalStyle s) => _re(s).hasMatch(text.toLowerCase());

  /// The sentence without the call, so "Ae Tilda, capture this" becomes "capture this".
  static String strip(String text, PersonalStyle s) {
    final t = text.trim();
    final m = _re(s).firstMatch(t.toLowerCase());
    if (m == null) return t;
    final rest = t.substring(m.end <= t.length ? m.end : t.length).trim();
    return rest.isEmpty ? t : rest;
  }

  /// A practice try: remembers how the speech engine wrote it, if it really looks like a call to Tilda.
  static bool learn(String heard, PersonalStyle s) {
    final h = heard.trim().toLowerCase().replaceAll(RegExp(r'[,.!?]+$'), '');
    if (h.isEmpty || h.split(RegExp(r'\s+')).length > 4) return false;
    if (!RegExp(_name, caseSensitive: false, unicode: true).hasMatch(h) && !RegExp(_indicName, unicode: true).hasMatch(h)) return false;
    s.callHeard.add(h);
    return true;
  }

  /// The person confirmed "that was Tilda": keep exactly what the engine wrote, whatever the language or spelling.
  static bool learnConfirmed(String heard, PersonalStyle s) {
    final h = heard.trim().toLowerCase().replaceAll(RegExp(r'[,.!?]+$'), '');
    if (h.isEmpty || h.split(RegExp(r'\s+')).length > 4) return false;
    s.callHeard.add(h);
    return true;
  }

  static String label(String key) => options[key] ?? key;
}

/// Voice setup, one page: every call-word is a row with its own three-step bar. Tap a row, say it three times.
/// Reachable again from Settings.
class CallWordsScreen extends StatefulWidget {
  final PersonalStyle style;
  final VoidCallback onDone;
  final VoidCallback? onBack;
  const CallWordsScreen({super.key, required this.style, required this.onDone, this.onBack});

  @override
  State<CallWordsScreen> createState() => _CallWordsScreenState();
}

class _CallWordsScreenState extends State<CallWordsScreen> {
  static const _main = ['hey', 'ae', 'oye', 'oi', 'arre'];
  final _stt = LiveStt();
  final _cnt = <String, int>{}; // tries finished per phrase (3 = ready)
  String _active = ''; // the phrase being practised
  bool _listening = false;
  String _heard = '';
  String _note = '';
  int _misses = 0; // tries in a row that did not sound like Tilda
  bool _quiet = false; // the phone has not heard anything for a while

  @override
  void initState() {
    super.initState();
    for (final k in widget.style.callTrained) {
      _cnt[k] = 3;
    }
  }

  @override
  void dispose() {
    _stt.stop();
    super.dispose();
  }

  String get _locale {
    final l = widget.style.myLangs.isNotEmpty ? widget.style.myLangs.first : 'en-IN';
    return l == 'od-IN' ? 'or-IN' : l;
  }

  /// The rows: the usual five, plus any other phrase this person already uses.
  List<String> get _rows => [
        ..._main,
        for (final k in CallWords.options.keys)
          if (!_main.contains(k) && (widget.style.callWords.contains(k) || widget.style.callTrained.contains(k))) k,
      ];

  bool get _ready => _cnt.values.any((n) => n >= 3);

  Future<void> _store() async {
    final s = widget.style;
    final ready = _cnt.entries.where((e) => e.value >= 3).map((e) => e.key).toSet();
    s.callWords
      ..clear()
      ..addAll(ready.isEmpty ? {'hey'} : ready);
    s.callTrained
      ..clear()
      ..addAll(ready);
    s.callDone = true;
    await s.save();
  }

  Future<void> _finish() async {
    if (_listening) await _stt.stop();
    await _store();
    widget.onDone();
  }

  void _back() {
    if (_listening) _stt.stop();
    if (widget.onBack != null) widget.onBack!();
  }

  /// Tap a row: start (or redo) that phrase from zero.
  Future<void> _pick(String k) async {
    if (_listening) await _stt.stop();
    setState(() {
      _active = k;
      _cnt[k] = 0;
      _heard = '';
      _note = '';
      _misses = 0;
      _quiet = false;
      _listening = false;
    });
    await _say();
  }

  Future<void> _again() async {
    if (_active.isEmpty) return;
    await _pick(_active);
  }

  /// One finished try. [good]: it looked like a call to Tilda and was remembered.
  Future<void> _record(String t, bool good) async {
    if (!mounted || _active.isEmpty) return;
    var more = false;
    setState(() {
      _listening = false;
      _heard = t;
      _quiet = false;
      if (good) {
        _misses = 0;
        final n = (_cnt[_active] ?? 0) + 1;
        _cnt[_active] = n;
        if (n >= 3) {
          _note = 'Got it. “${CallWords.label(_active)} Tilda” is ready.';
        } else {
          _note = 'Got it.';
          more = true;
        }
      } else {
        _misses++;
        _note = _misses >= 2
            ? 'The phone wrote it differently. If that was you saying it, tap “That was me”.'
            : 'I did not catch Tilda. Please say it again.';
        more = _misses < 2;
      }
    });
    if (good) {
      widget.style.callTrained.add(_active);
      await _store();
    }
    if (more) {
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (mounted && !_listening && (_cnt[_active] ?? 0) < 3) await _say();
    }
  }

  /// "That was me": what the phone wrote was the person's call, so it is kept as it is.
  Future<void> _useHeard() async {
    if (_listening || _active.isEmpty || (_cnt[_active] ?? 0) >= 3) return;
    await _record(_heard, CallWords.learnConfirmed(_heard, widget.style));
  }

  Future<void> _say() async {
    if (_listening || _active.isEmpty) return;
    setState(() {
      _listening = true;
      _quiet = false;
      _heard = '';
    });
    final ok = await _stt.start(
      locale: _locale,
      onPartial: (t) => setState(() => _heard = t),
      onPhrase: (t) async {
        await _stt.stop();
        await _record(t, CallWords.learn(t, widget.style));
      },
      onEnd: (why) {
        if (!mounted) return;
        setState(() {
          _listening = false;
          if (_heard.isEmpty) {
            _quiet = true;
            _note = 'I did not hear anything. Tap “Record again”.';
          }
        });
      },
    );
    if (!ok && mounted) {
      setState(() {
        _listening = false;
        _note = 'Speech is not ready on this phone. You can skip this step.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
            child: Row(children: [
              SizedBox(
                width: 64,
                child: widget.onBack != null
                    ? IconButton(onPressed: _back, icon: const Icon(Icons.arrow_back, color: kInk, size: 28), tooltip: 'Back')
                    : const SizedBox(height: 48),
              ),
              const Expanded(
                child: Text('Voice setup', textAlign: TextAlign.center, style: TextStyle(color: kInk, fontSize: 20, fontWeight: FontWeight.w600)),
              ),
              SizedBox(
                width: 64,
                child: TextButton(onPressed: _finish, child: const Text('Skip', style: TextStyle(color: kPrimary, fontSize: 18, fontWeight: FontWeight.w600))),
              ),
            ]),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 8),
              child: Column(children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(color: kMint, borderRadius: BorderRadius.circular(20)),
                  child: const Text('LET’S GET ACQUAINTED', style: TextStyle(color: kPrimary, fontSize: 14, fontWeight: FontWeight.w700, letterSpacing: 1)),
                ),
                const SizedBox(height: 12),
                const Text('Say hello to Tilda', textAlign: TextAlign.center, style: TextStyle(color: kPrimary, fontSize: 32, fontWeight: FontWeight.w800, height: 1.1)),
                const SizedBox(height: 6),
                const Text('Tap a phrase and say it three times.', textAlign: TextAlign.center, style: TextStyle(color: kSub, fontSize: 17)),
                const SizedBox(height: 16),
                for (final k in _rows) _row(k),
                const SizedBox(height: 10),
                _status(),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 10),
            child: Column(children: [
              SizedBox(
                width: double.infinity,
                height: 58,
                child: FilledButton(onPressed: _ready ? _finish : null, child: const Text('Done', style: TextStyle(fontSize: 20))),
              ),
              if (!_ready)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Text('Complete 3 recordings to continue', style: TextStyle(color: kSub, fontSize: 15)),
                ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _row(String k) {
    final n = _cnt[k] ?? 0;
    final on = k == _active;
    final done = n >= 3;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        button: true,
        label: '${CallWords.label(k)} Tilda, $n of 3',
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: () => _pick(k),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            decoration: BoxDecoration(
              color: on ? kMint : Colors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: on ? kPrimary : const Color(0xFFCBD3D0), width: on ? 1.6 : 1),
            ),
            child: Column(children: [
              Row(children: [
                if (on && _listening) const Padding(padding: EdgeInsets.only(right: 10), child: Icon(Icons.mic, color: kPrimary, size: 26)),
                if (done && !(on && _listening)) const Padding(padding: EdgeInsets.only(right: 10), child: Icon(Icons.check_circle, color: kPrimary, size: 26)),
                Expanded(
                  child: Text('${CallWords.label(k)} Tilda',
                      style: TextStyle(color: on ? kPrimary : kInk, fontSize: 22, fontWeight: FontWeight.w800)),
                ),
                Text('$n/3', style: TextStyle(color: on ? kPrimary : kSub, fontSize: 18, fontWeight: FontWeight.w600)),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                for (var i = 0; i < 3; i++)
                  Expanded(
                    child: Container(
                      height: 14,
                      margin: EdgeInsets.only(right: i < 2 ? 4 : 0),
                      decoration: BoxDecoration(
                        color: i < n ? kPrimary : (on && i == n ? const Color(0xFF9FD9C5) : const Color(0xFFDADFDD)),
                        borderRadius: BorderRadius.circular(7),
                      ),
                    ),
                  ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  /// Under the rows: what is happening right now for the phrase being practised.
  Widget _status() {
    if (_active.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Text('Tap “Hey Tilda” to begin.', style: TextStyle(color: kSub, fontSize: 17)),
      );
    }
    final n = _cnt[_active] ?? 0;
    final done = n >= 3;
    final label = '“${CallWords.label(_active)} Tilda”';
    return Column(children: [
      Icon(done ? Icons.check_circle : Icons.graphic_eq, color: _listening ? kPrimary : (done ? kPrimary : kSub), size: 48),
      const SizedBox(height: 4),
      Text(done ? 'All set' : (_listening ? 'Listening…' : (_quiet ? 'Nothing heard' : 'Ready')),
          style: const TextStyle(color: kPrimary, fontSize: 22, fontWeight: FontWeight.w800)),
      const SizedBox(height: 2),
      Text(done ? 'Tap another phrase, or press Done.' : (n == 0 ? 'Say $label' : 'Say $label once more'),
          textAlign: TextAlign.center, style: const TextStyle(color: kSub, fontSize: 17)),
      if (_heard.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('Phone heard: “$_heard”', textAlign: TextAlign.center, style: const TextStyle(color: kInk, fontSize: 17)),
        ),
      if (_note.isNotEmpty && !_listening)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(_note, textAlign: TextAlign.center, style: const TextStyle(color: kSub, fontSize: 15)),
        ),
      if (_misses >= 2 && _heard.isNotEmpty && !_listening && !done)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: OutlinedButton(onPressed: _useHeard, child: const Text('That was me', style: TextStyle(fontSize: 18))),
        ),
      TextButton(
        onPressed: _again,
        child: const Text('Record again', style: TextStyle(color: kPrimary, fontSize: 18, fontWeight: FontWeight.w600, decoration: TextDecoration.underline)),
      ),
    ]);
  }
}
