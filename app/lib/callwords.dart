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

/// Step two of setup, and reachable again from Settings: pick your call-words, then say each one three times.
class CallWordsScreen extends StatefulWidget {
  final PersonalStyle style;
  final VoidCallback onDone;
  final VoidCallback? onBack;
  const CallWordsScreen({super.key, required this.style, required this.onDone, this.onBack});

  @override
  State<CallWordsScreen> createState() => _CallWordsScreenState();
}

class _CallWordsScreenState extends State<CallWordsScreen> {
  final _picked = <String>{};
  final _stt = LiveStt();
  List<String> _queue = []; // every call to practise, each three times
  int _i = 0;
  bool _practising = false;
  bool _allDone = false; // all tries finished: show the saved screen with a Done button
  final _cnt = <String, int>{};
  bool _listening = false;
  String _heard = '';
  String _note = '';
  int _misses = 0; // tries in a row that did not sound like Tilda

  @override
  void initState() {
    super.initState();
    _picked.addAll(widget.style.callWords);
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

  /// Saves the choice and the practice, then shows the "all set" screen. Nothing is lost if the person leaves now.
  Future<void> _save() async {
    final s = widget.style;
    s.callWords
      ..clear()
      ..addAll(_picked.isEmpty ? {'hey'} : _picked);
    s.callDone = true;
    await s.save();
    if (mounted) setState(() => _allDone = true);
  }

  Future<void> _finish() async {
    final s = widget.style;
    s.callWords
      ..clear()
      ..addAll(_picked.isEmpty ? {'hey'} : _picked);
    s.callDone = true;
    await s.save();
    widget.onDone();
  }

  void _begin() {
    _queue = [for (final k in _picked) ...List.filled(3, k)];
    setState(() {
      _practising = true;
      _allDone = false;
      _listening = false;
      _misses = 0;
      _cnt.clear();
      _i = 0;
      _heard = '';
      _note = '';
    });
  }

  Future<void> _start() async {
    if (_listening) await _stt.stop();
    _begin();
    await _say();
  }

  void _back() {
    if (_listening) _stt.stop();
    if (_practising && !_allDone) {
      setState(() {
        _practising = false;
        _listening = false;
        _heard = '';
        _note = '';
        _misses = 0;
      });
    } else if (widget.onBack != null) {
      widget.onBack!();
    }
  }

  /// One finished try. [good]: it looked like a call to Tilda and was remembered.
  Future<void> _record(String t, bool good) async {
    if (!mounted) return;
    setState(() {
      _listening = false;
      _heard = t;
      if (good) {
        _misses = 0;
        final k = _queue[_i];
        final n = (_cnt[k] ?? 0) + 1;
        _cnt[k] = n;
        if (n >= 3) {
          widget.style.callTrained.add(k);
          _note = 'Got it. "${CallWords.label(k)} Tilda" is ready.';
        } else {
          _note = 'Got it.';
        }
        _i++;
      } else {
        _misses++;
        _note = _misses >= 2
            ? 'The phone wrote it differently. If that was you saying it, tap "That was me".'
            : 'I did not catch Tilda. Please say it again.';
      }
    });
    if (good) await widget.style.save();
    if (_i >= _queue.length) await _save();
  }

  /// "That was me": the person says what the phone wrote was their call, so it is kept as it is.
  Future<void> _useHeard() async {
    if (_listening || _i >= _queue.length) return;
    await _record(_heard, CallWords.learnConfirmed(_heard, widget.style));
  }

  Future<void> _say() async {
    if (_listening) return;
    setState(() {
      _listening = true;
      _heard = '';
      _note = '';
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
          if (_heard.isEmpty) _note = 'I did not hear anything. Tap and try again.';
        });
      },
    );
    if (!ok && mounted) setState(() {
      _listening = false;
      _note = 'Speech is not ready on this phone. You can skip this step.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final showBack = (_practising && !_allDone) || widget.onBack != null;
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 16, 0),
            child: Row(children: [
              if (showBack)
                IconButton(onPressed: _back, icon: const Icon(Icons.arrow_back, color: kInk, size: 28), tooltip: 'Back')
              else
                const SizedBox(width: 14, height: 48),
              const Text('Voice setup', style: TextStyle(color: kInk, fontSize: 22, fontWeight: FontWeight.w600)),
            ]),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Make Tilda recognise you',
                    style: TextStyle(color: kPrimary, fontSize: 30, fontWeight: FontWeight.w800, height: 1.15)),
                const SizedBox(height: 6),
                const Text('Pick the ways you call her, then say each one three times.',
                    style: TextStyle(color: kSub, fontSize: 17, height: 1.35)),
                const SizedBox(height: 14),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  for (final e in CallWords.options.entries)
                    FilterChip(
                      avatar: widget.style.callTrained.contains(e.key)
                          ? Icon(Icons.check_circle, color: _picked.contains(e.key) ? Colors.white : kPrimary, size: 22)
                          : null,
                      label: Text('${e.value} Tilda', style: TextStyle(fontSize: 19, color: _picked.contains(e.key) ? Colors.white : kInk)),
                      showCheckmark: false,
                      selectedColor: kPrimary,
                      selected: _picked.contains(e.key),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                      onSelected: (v) {
                        if (_practising) return; // the phrases are fixed while practising: use Start again to change them
                        setState(() => v ? _picked.add(e.key) : _picked.remove(e.key));
                      },
                    ),
                ]),
                const SizedBox(height: 18),
                _card(),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 4, 22, 8),
            child: Column(children: [
              SizedBox(
                width: double.infinity,
                height: 58,
                child: FilledButton(onPressed: _allDone ? widget.onDone : null, child: const Text('Done', style: TextStyle(fontSize: 20))),
              ),
              if (!_allDone) const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('Done unlocks after all the tries. You can skip any time.', style: TextStyle(color: kSub, fontSize: 14)),
              ),
              TextButton(onPressed: _finish, child: const Text('Skip for now', style: TextStyle(color: kPrimary, fontSize: 17, fontWeight: FontWeight.w600))),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _card() {
    Widget body;
    if (_allDone) {
      body = Column(children: [
        const Icon(Icons.check_circle, color: kPrimary, size: 56),
        const SizedBox(height: 8),
        const Text('All set. Saved.', style: TextStyle(color: kInk, fontSize: 26, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        const Text('You can call Tilda with these, any time:', textAlign: TextAlign.center, style: TextStyle(color: kSub, fontSize: 16)),
        const SizedBox(height: 10),
        for (final k in _picked)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(widget.style.callTrained.contains(k) ? Icons.check_circle : Icons.circle_outlined, color: kPrimary),
              const SizedBox(width: 10),
              Text('${CallWords.label(k)} Tilda', style: const TextStyle(color: kInk, fontSize: 21, fontWeight: FontWeight.w700)),
            ]),
          ),
      ]);
    } else if (!_practising) {
      body = Column(children: [
        const Text('Tap Start, then say each phrase three times.', textAlign: TextAlign.center, style: TextStyle(color: kInk, fontSize: 18, height: 1.3)),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          height: 54,
          child: FilledButton(
            onPressed: _picked.isEmpty ? null : _start,
            child: Text(_picked.isEmpty ? 'Pick at least one phrase' : 'Start (${_picked.length * 3} tries)', style: const TextStyle(fontSize: 19)),
          ),
        ),
      ]);
    } else {
      final key = _i < _queue.length ? _queue[_i] : '';
      final round = (_i % 3) + 1;
      body = Column(children: [
        Text('Say \u201c${CallWords.label(key)} Tilda\u201d', textAlign: TextAlign.center, style: const TextStyle(color: kInk, fontSize: 27, fontWeight: FontWeight.w800)),
        const SizedBox(height: 14),
        Semantics(
          button: true,
          label: _listening ? 'Listening' : 'Say it now',
          child: GestureDetector(
            onTap: _say,
            child: Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(shape: BoxShape.circle, color: _listening ? const Color(0xFFB3261E) : kPrimary),
              child: Icon(_listening ? Icons.graphic_eq : Icons.mic, color: Colors.white, size: 40),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(_listening ? 'Listening\u2026' : 'Tap the mic and say it', style: const TextStyle(color: kPrimary, fontSize: 19, fontWeight: FontWeight.w700)),
        if (_heard.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Phone heard: \u201c$_heard\u201d', textAlign: TextAlign.center, style: const TextStyle(color: kInk, fontSize: 18)),
          ),
        if (_note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(_note, textAlign: TextAlign.center, style: const TextStyle(color: kSub, fontSize: 16)),
          ),
        if (_misses >= 2 && _heard.isNotEmpty && !_listening)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: OutlinedButton(onPressed: _useHeard, child: const Text('That was me', style: TextStyle(fontSize: 18))),
          ),
        const SizedBox(height: 14),
        _segments(round),
        const SizedBox(height: 8),
        Text('Try $round of 3${_picked.length > 1 ? ' \u00b7 phrase ${(_i ~/ 3) + 1} of ${_picked.length}' : ''}',
            style: const TextStyle(color: kPrimary, fontSize: 17, fontWeight: FontWeight.w700)),
        TextButton(onPressed: _start, child: const Text('Start again', style: TextStyle(color: kPrimary, fontSize: 17, fontWeight: FontWeight.w600))),
      ]);
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
      decoration: BoxDecoration(color: kMint, borderRadius: BorderRadius.circular(24)),
      child: body,
    );
  }

  Widget _segments(int round) => Row(children: [
        for (var n = 1; n <= 3; n++)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(children: [
                Container(
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: n < round ? kPrimary : (n == round ? const Color(0xFF9FD9C5) : const Color(0xFFDADFDD)),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: n < round ? const Icon(Icons.check, color: Colors.white, size: 16) : null,
                ),
                const SizedBox(height: 4),
                Text(n < round ? '$n complete' : (n == round ? (_listening ? '$n listening' : '$n now') : '$n next'),
                    style: const TextStyle(color: kSub, fontSize: 14)),
              ]),
            ),
          ),
      ]);
}
