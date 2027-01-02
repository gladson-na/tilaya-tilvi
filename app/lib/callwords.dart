import 'dart:async';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'l10n.dart';
import 'live_stt.dart';
import 'personal_style.dart';
import 'widgets.dart';

/// How people in India call someone: "Hey Suresh", "Ae Suresh", "Oye Suresh", "Arre Suresh".
/// Tilaya answers to any of these before her name. The person picks the ones they use, practises them,
/// and Tilaya remembers how the phone's speech engine writes that person's voice saying them.
class CallWords {
  /// True while the voice setup screen is open: every wake listener stays quiet so training never opens Talk.
  static bool training = false;
  /// Tries finished so far (1 of 3, 2 of 3), kept while the app runs so leaving the screen does not lose them.
  static final progress = <String, int>{};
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

  // Speech engines write the name many ways: Tilaya, Tilaiya, Tiliya, Telaya, टिलाया, तिलाया
  // (and still the old Tilda, Tilde, Hilda forms, so anyone already trained on those keeps working).
  static const _name = r'(?:t[iy]l[aeiuy]{1,2}y[aeiuy]|[tdh][iyeu]l+[dtl]?[aeiuy]{1,2}r?|hilda|hilder|[टत]िला?या|[टत]िल्?[डद][ाेा]?)';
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

  /// True when the sentence starts with a call-word and Tilaya's name.
  static bool called(String text, PersonalStyle s) => _re(s).hasMatch(text.toLowerCase());

  /// The sentence without the call, so "Ae Tilaya, capture this" becomes "capture this".
  static String strip(String text, PersonalStyle s) {
    final t = text.trim();
    final m = _re(s).firstMatch(t.toLowerCase());
    if (m == null) return t;
    final rest = t.substring(m.end <= t.length ? m.end : t.length).trim();
    return rest.isEmpty ? t : rest;
  }

  static int _lev(String a, String b) {
    var prev = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final cur = <int>[i];
      for (var j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        final v = [prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost].reduce((x, y) => x < y ? x : y);
        cur.add(v);
      }
      prev = cur;
    }
    return prev[b.length];
  }

  /// Practice is kind: the phone often writes "Hey Tilaya" as "Hey Tiliya", "A Dilaya", "Hey Telaya" and so on.
  /// It counts when the last word is close to "Tilaya" (or the old "Tilda"), or when it is a call-word
  /// followed by one short word.
  static bool _looksLikeCall(String h) {
    if (RegExp(_name, caseSensitive: false, unicode: true).hasMatch(h) || RegExp(_indicName, unicode: true).hasMatch(h)) return true;
    final words = h.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return false;
    // The engine often splits the name in two ("hey till the", "Airtel ya"): join the letters and look for it inside.
    final joined = h.replaceAll(RegExp(r'[^a-z]'), '');
    for (var len = 4; len <= 7; len++) {
      for (var i = 0; i + len <= joined.length; i++) {
        final w = joined.substring(i, i + len);
        if (_lev(w, 'tilda') <= (len == 5 ? 2 : 1) || _lev(w, 'tilde') <= (len == 5 ? 2 : 1) || _lev(w, 'tilaya') <= (len == 6 ? 2 : 1)) return true;
      }
    }
    if (words.length >= 2 && words.length <= 4 && RegExp('^$_calls\$', caseSensitive: false, unicode: true).hasMatch(words.first)) {
      final rest = words.skip(1).join('').replaceAll(RegExp(r'[^a-z]'), '');
      if (rest.length <= 9 && RegExp(r'^[tdh][aeiuy]l').hasMatch(rest)) return true;
    }
    final last = words.last.replaceAll(RegExp(r'[^a-zऀ-ൿ]'), '');
    if (last.length >= 3 && (_lev(last, 'tilda') <= 2 || _lev(last, 'tilde') <= 2 || _lev(last, 'dilda') <= 2 || _lev(last, 'tilaya') <= 2)) return true;
    if (words.length == 2 && RegExp('^$_calls\$', caseSensitive: false, unicode: true).hasMatch(words.first) && last.length >= 3 && last.length <= 8 && last.contains('l') && 'tdhzskjcg'.contains(last[0])) return true;
    return false;
  }

  /// A practice try: remembers how the speech engine wrote it, if it looks like a call to Tilaya.
  static bool learn(String heard, PersonalStyle s) {
    final h = heard.trim().toLowerCase().replaceAll(RegExp(r'[,.!?]+$'), '');
    if (h.isEmpty || h.split(RegExp(r'\s+')).length > 4) return false;
    if (RegExp('^$_calls\$', caseSensitive: false, unicode: true).hasMatch(h)) return true; // only "hey": a try, but not kept as a wake phrase
    if (!_looksLikeCall(h)) return false;
    s.callHeard.add(h);
    return true;
  }

  /// The person confirmed "that was Tilaya": keep exactly what the engine wrote, whatever the language or spelling.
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

class _CallWordsScreenState extends State<CallWordsScreen> with SingleTickerProviderStateMixin {
  static const _main = ['hey', 'ae', 'oye', 'oi', 'arre'];
  static const _done = Color(0xFF8FD3BC); // a finished try: white turns green
  static const _red = Color(0xFFB3261E);
  final _stt = LiveStt();
  final _player = AudioPlayer();
  late final AnimationController _blink = AnimationController(vsync: this, duration: const Duration(milliseconds: 650))..repeat(reverse: true);
  final _cnt = <String, int>{}; // tries finished per phrase (3 = ready)
  String _active = ''; // the phrase being practised
  bool _listening = false; // the mic is open
  bool _proc = false; // the phone is checking what it heard
  bool _fail = false; // the last try did not count: the segment flashes red
  bool _playing = false; // the sample phrase is being fetched or played
  String _heard = '';
  String _note = '';
  bool _noteBad = false;
  Timer? _pause; // stops by itself shortly after the words stop coming
  Timer? _cap; // and never listens longer than this
  int _misses = 0; // tries in a row that did not sound like Tilaya

  @override
  void initState() {
    super.initState();
    _cnt.addAll(CallWords.progress);
    for (final k in widget.style.callTrained) {
      _cnt[k] = 3;
    }
    CallWords.training = true;
    const MethodChannel('tilda/native').invokeMethod('wakePause', true).catchError((_) {});
  }

  @override
  void dispose() {
    CallWords.training = false;
    _pause?.cancel();
    _cap?.cancel();
    _blink.dispose();
    _stt.stop();
    _player.stop();
    super.dispose();
  }

  /// Plays "Hey Tilaya" (or whichever phrase is active) so the person can hear it before repeating it.
  Future<void> _listen() async {
    if (_playing || _listening || _proc || _active.isEmpty) return;
    setState(() => _playing = true);
    final bytes = await Api.speak('${CallWords.label(_active)} Tilaya', _locale);
    if (!mounted) return;
    if (bytes == null) {
      setState(() {
        _playing = false;
        _note = 'Could not play the sample right now. Just read it and say it yourself.';
        _noteBad = true;
      });
      return;
    }
    await _player.play(BytesSource(bytes));
    await _player.onPlayerComplete.first;
    if (mounted) setState(() => _playing = false);
  }

  String get _locale {
    final l = widget.style.myLangs.isNotEmpty ? widget.style.myLangs.first : 'en-IN';
    return l == 'od-IN' ? 'or-IN' : l;
  }

  /// The usual five, plus any other phrase this person already uses.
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
    await _stt.stop();
    await _store();
    widget.onDone();
  }

  void _back() {
    _stt.stop();
    if (widget.onBack != null) widget.onBack!();
  }

  /// Tap a phrase: choose it. A phrase that was already finished starts again from zero.
  Future<void> _pick(String k) async {
    if (_proc) return;
    if (_listening) await _stopMic();
    setState(() {
      _active = k;
      if ((_cnt[k] ?? 0) >= 3) _cnt[k] = 0;
      _heard = '';
      _note = '';
      _noteBad = false;
      _misses = 0;
      _fail = false;
    });
  }

  /// The big mic: tap to start, tap again when you have said it.
  Future<void> _mic() async {
    if (_proc) return;
    if (_listening) {
      await _stopNow();
      return;
    }
    if (_active.isEmpty || (_cnt[_active] ?? 0) >= 3) {
      final next = _rows.firstWhere((k) => (_cnt[k] ?? 0) < 3, orElse: () => '');
      if (next.isEmpty) return;
      setState(() => _active = next);
    }
    await _start();
  }

  Future<void> _start() async {
    await _player.stop(); // never let the mic hear the sample we just played
    setState(() {
      _listening = true;
      _fail = false;
      _heard = '';
      _note = '';
      _noteBad = false;
    });
    _cap?.cancel();
    _cap = Timer(const Duration(seconds: 8), () {
      if (mounted && _listening) _stopNow();
    });
    final ok = await _stt.start(
      locale: _locale,
      onPartial: (t) {
        if (!mounted || !_listening) return;
        setState(() => _heard = t);
        _pause?.cancel();
        _pause = Timer(const Duration(milliseconds: 1300), () {
          if (mounted && _listening) _stopNow();
        });
      },
      onPhrase: (t) async {
        if (!_listening) return;
        await _stopMic();
        await _check(t);
      },
      onEnd: (why) async {
        if (!mounted || !_listening) return;
        await _stopMic();
        await _check(_heard);
      },
    );
    if (!ok && mounted) {
      setState(() {
        _listening = false;
        _note = 'Speech is not ready on this phone. You can skip this step.';
        _noteBad = true;
      });
    }
  }

  Future<void> _stopMic() async {
    _pause?.cancel();
    _cap?.cancel();
    if (mounted) setState(() => _listening = false);
    await _stt.stop();
  }

  /// The person tapped the mic to say "I am done".
  Future<void> _stopNow() async {
    final t = _heard;
    await _stopMic();
    await _check(t);
  }

  /// Checks one try. The bar runs for a moment so the person can see the phone is working.
  Future<void> _check(String t) async {
    if (!mounted || _active.isEmpty) return;
    setState(() {
      _proc = true;
      _heard = t;
    });
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted) return;
    // Said back to back ("hey tilaya hey tilaya hey tilaya"): split at each repeat of the first word and count every one.
    final ws = t.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final chunks = <String>[];
    if (ws.length > 4 && ws.where((w) => w.toLowerCase() == ws.first.toLowerCase()).length >= 2) {
      var cur = <String>[];
      for (final w in ws) {
        if (w.toLowerCase() == ws.first.toLowerCase() && cur.isNotEmpty) {
          chunks.add(cur.join(' '));
          cur = [];
        }
        cur.add(w);
      }
      if (cur.isNotEmpty) chunks.add(cur.join(' '));
    }
    var extra = 0;
    for (final c in chunks) {
      if (CallWords.learn(c, widget.style)) extra++;
    }
    var good = extra > 0 || (t.trim().isNotEmpty && CallWords.learn(t, widget.style));
    // Two misses in a row with real words: it is how this phone writes this voice, so keep it and move on.
    if (!good && _misses >= 1 && t.trim().isNotEmpty && CallWords.learnConfirmed(t, widget.style)) good = true;
    setState(() {
      _proc = false;
      if (good) {
        _misses = 0;
        final n = ((_cnt[_active] ?? 0) + (extra > 0 ? extra : 1)).clamp(1, 3).toInt();
        _cnt[_active] = n;
        CallWords.progress[_active] = n;
        _noteBad = false;
        _note = n >= 3
            ? '“${CallWords.label(_active)} Tilaya” is ready.'
            : 'Got it. Tap the mic for try ${n + 1} of 3.';
      } else {
        _misses++;
        _fail = true;
        _noteBad = true;
        _note = t.trim().isEmpty
            ? 'I did not hear anything. Tap the mic and try again.'
            : (_misses >= 1
                ? 'The phone wrote it differently. If that was you, tap “That was me”.'
                : 'That did not sound like Tilaya. Tap the mic and try again.');
      }
    });
    if (good) {
      widget.style.callTrained.add(_active);
      await _store();
    } else {
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      if (mounted) setState(() => _fail = false);
    }
  }

  /// "That was me": what the phone wrote was the person's call, so it is kept as it is.
  Future<void> _useHeard() async {
    if (_listening || _proc || _active.isEmpty || (_cnt[_active] ?? 0) >= 3) return;
    if (!CallWords.learnConfirmed(_heard, widget.style)) return;
    final n = (_cnt[_active] ?? 0) + 1;
    setState(() {
      _cnt[_active] = n;
      CallWords.progress[_active] = n;
      _misses = 0;
      _fail = false;
      _noteBad = false;
      _note = n >= 3 ? '“${CallWords.label(_active)} Tilaya” is ready.' : 'Got it. Tap the mic for try ${n + 1} of 3.';
    });
    widget.style.callTrained.add(_active);
    await _store();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: TilayaBody(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
            child: Row(children: [
              SizedBox(
                width: 64,
                child: widget.onBack != null
                    ? TapScale(child: IconButton(onPressed: _back, icon: const Icon(Icons.arrow_back, color: kInk, size: 28), tooltip: 'Back'))
                    : const SizedBox(height: 48),
              ),
              Expanded(
                child: Text(tr('Voice setup'), textAlign: TextAlign.center, style: TextStyle(color: kInk, fontSize: 20, fontWeight: FontWeight.w600)),
              ),
              SizedBox(
                width: 64,
                child: TapScale(child: TextButton(onPressed: _finish, child: Text(tr('Skip'), style: TextStyle(color: kPrimary, fontSize: 18, fontWeight: FontWeight.w600)))),
              ),
            ]),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 2, 18, 4),
              // everything on one screen: two phrases a row, and the microphone never below the edge
              child: Column(children: [
                Text(tr('Say hello to Tilaya'), textAlign: TextAlign.center, style: TextStyle(color: kPrimary, fontSize: 24, fontWeight: FontWeight.w800, height: 1.1)),
                const SizedBox(height: 4),
                Text(tr('Tap a phrase, then tap the mic and say it three times.'), textAlign: TextAlign.center, style: TextStyle(color: kSub, fontSize: 15)),
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (context, box) => Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
                    for (final k in _rows) SizedBox(width: (box.maxWidth.clamp(0, 560) - 8) / 2, child: _pill(k)),
                  ]),
                ),
                _listenButton(),
                _status(),
                const SizedBox(height: 4),
                _micButton(),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
            child: Column(children: [
              SizedBox(
                width: double.infinity,
                height: 54,
                child: TapScale(child: FilledButton(onPressed: _ready ? _finish : null, child: Text(tr('Done'), style: TextStyle(fontSize: 20)))),
              ),
              if (!_ready)
                Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text(tr('Complete 3 recordings to continue'), style: TextStyle(color: kSub, fontSize: 14)),
                ),
            ]),
          ),
        ]),
      ),
    );
  }

  /// One bubble per phrase, split by dotted lines into three parts. Each part turns white to green as a try counts.
  Widget _pill(String k) {
    final n = _cnt[k] ?? 0;
    final on = k == _active;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Semantics(
        button: true,
        label: '${CallWords.label(k)} Tilaya, $n of 3',
        child: TapScale(child: GestureDetector(
          onTap: () => _pick(k),
          child: AnimatedBuilder(
            animation: _blink,
            builder: (context, _) {
              Color seg(int i) {
                if (i < n) return _done;
                if (on && i == n) {
                  if (_fail) return const Color(0xFFF4C7C3);
                  if (_listening) return Color.lerp(Colors.white, const Color(0xFFB8E6D5), MediaQuery.disableAnimationsOf(context) ? 1 : _blink.value)!;
                  if (_proc) return const Color(0xFFB8E6D5);
                }
                return Colors.white;
              }

              return Container(
                height: 48,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(27),
                  border: Border.all(color: on ? kPrimary : const Color(0xFFB5C4BF), width: on ? 2.2 : 1.2),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(25),
                  child: Stack(alignment: Alignment.center, children: [
                    Row(children: [for (var i = 0; i < 3; i++) Expanded(child: ColoredBox(color: seg(i), child: const SizedBox.expand()))]),
                    Positioned.fill(child: CustomPaint(painter: _DotsPainter())),
                    Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: FittedBox(fit: BoxFit.scaleDown, child: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (n >= 3) const Padding(padding: EdgeInsets.only(right: 8), child: Icon(Icons.check_circle, color: kPrimary, size: 24)),
                      Text('${CallWords.label(k)} Tilaya', style: TextStyle(color: kInk, fontSize: 18, fontWeight: on ? FontWeight.w800 : FontWeight.w700)),
                    ]))),
                  ]),
                ),
              );
            },
          ),
        )),
      ),
    );
  }

  /// What the phone is doing now: listening, checking (a bar that fills), or the result of the last try.
  Widget _status() {
    Widget top;
    if (_proc) {
      top = Column(children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 40),
          child: ClipRRect(borderRadius: BorderRadius.all(Radius.circular(6)), child: LinearProgressIndicator(minHeight: 10, color: kPrimary, backgroundColor: Color(0xFFDADFDD))),
        ),
        const SizedBox(height: 8),
        Text(tr('Checking what I heard…'), style: TextStyle(color: kPrimary, fontSize: 19, fontWeight: FontWeight.w700)),
      ]);
    } else if (_listening) {
      top = Column(children: [
        AnimatedBuilder(
          animation: _blink,
          builder: (context, _) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < 7; i++)
              Container(
                width: 6,
                height: 10 + 22 * ((i.isEven ? _blink.value : 1 - _blink.value) * (1 - (i - 3).abs() / 5)),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                decoration: BoxDecoration(color: kPrimary, borderRadius: BorderRadius.circular(3)),
              ),
          ]),
        ),
        const SizedBox(height: 6),
        Text(_heard.isEmpty ? 'Listening… say “${CallWords.label(_active)} Tilaya”' : 'Heard: “$_heard”',
            textAlign: TextAlign.center, style: const TextStyle(color: kPrimary, fontSize: 18, fontWeight: FontWeight.w700)),
      ]);
    } else if (_note.isNotEmpty) {
      top = Column(children: [
        Icon(_noteBad ? Icons.refresh : Icons.check_circle, color: _noteBad ? _red : kPrimary, size: 30),
        const SizedBox(height: 2),
        Text(_note, textAlign: TextAlign.center, style: TextStyle(color: _noteBad ? _red : kPrimary, fontSize: 17, fontWeight: FontWeight.w700)),
        if (_heard.isNotEmpty && _noteBad) Text('Phone heard: “$_heard”', textAlign: TextAlign.center, style: const TextStyle(color: kSub, fontSize: 15)),
        if (_misses >= 1 && _heard.trim().isNotEmpty)
          TapScale(child: TextButton(onPressed: _useHeard, child: Text(tr('That was me'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)))),
      ]);
    } else {
      top = Text(tr('Pick a phrase, then tap the mic.'), textAlign: TextAlign.center, style: TextStyle(color: kSub, fontSize: 17));
    }
    return ConstrainedBox(constraints: const BoxConstraints(minHeight: 64), child: Center(child: top));
  }

  Widget _micButton() {
    final label = _proc ? 'Checking…' : (_listening ? 'Tap when you are done' : 'Tap to speak');
    return Column(children: [
      Semantics(
        button: true,
        label: _listening ? 'Stop and check' : 'Start speaking',
        child: TapScale(child: GestureDetector(
          onTap: _mic,
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(shape: BoxShape.circle, color: _proc ? const Color(0xFF9AA7A3) : (_listening ? _red : kPrimary)),
            child: _proc
                ? const Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator(strokeWidth: 4, color: Colors.white))
                : Icon(_listening ? Icons.stop_rounded : Icons.mic, color: Colors.white, size: 36),
          ),
        )),
      ),
      const SizedBox(height: 6),
      Text(label, style: const TextStyle(color: kInk, fontSize: 16)),
    ]);
  }

  /// Hear the active phrase said aloud before repeating it.
  Widget _listenButton() {
    if (_active.isEmpty) return const SizedBox.shrink();
    return TapScale(child: TextButton.icon(
      onPressed: (_playing || _listening || _proc) ? null : _listen,
      icon: _playing
          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4, color: kPrimary))
          : const Icon(Icons.volume_up, color: kPrimary),
      label: Text('Hear “${CallWords.label(_active)} Tilaya”', style: const TextStyle(color: kPrimary, fontSize: 16, fontWeight: FontWeight.w600)),
    ));
  }
}

/// The marks that split a phrase bubble into three parts.
class _DotsPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = const Color(0xFF7F918B)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    for (var k = 1; k <= 2; k++) {
      final x = size.width * k / 3;
      // short marks at the top and bottom edge only, so they never cut through the words
      canvas.drawLine(Offset(x, 3), Offset(x, 8), p);
      canvas.drawLine(Offset(x, size.height - 8), Offset(x, size.height - 3), p);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}
