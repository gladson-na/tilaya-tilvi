import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'l10n.dart';
import 'personal_style.dart';
import 'screen_saved.dart';
import 'store.dart';
import 'voice_correct.dart';
import 'speaker_gender.dart';
import 'widgets.dart';

const _native = MethodChannel('tilda/native');

/// Video meeting mode: Zoom/Meet/YouTube audio, one speaker's words on screen.
/// Audio/in-person mode: the room's own mic, color-coded by who's talking (incl. a call on speakerphone).
enum NoteMode { video, audio }

const _speakerColors = [kPrimary, Color(0xFFB3261E), Color(0xFF8E6A00), Color(0xFF1C6E4A), Color(0xFF4A3AA8), Color(0xFFAA3D7A)];

/// Listens to a class or video and writes it down as spoken, with two optional extras.
class NotesScreen extends StatefulWidget {
  final PersonalStyle style;
  const NotesScreen({super.key, required this.style});

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

/// The buttons on the floating strip (over YouTube, Meet or Zoom) reach this screen through here.
class NotesCtl {
  static Future<void> Function(String)? handler;
}

class _NotesScreenState extends State<NotesScreen> {
  final _mic = Mic(clean: false);
  bool _internal = false; // recording the phone's own sound instead of the microphone
  DateTime _capT0 = DateTime.now();
  Timer? _lvlT;
  Timer? _cut;
  bool _on = false;
  bool _paused = false;
  DateTime _pausedAt = DateTime.now();
  int _epoch = 0; // bumped on Cancel so a piece that was still being sent is thrown away
  DateTime _startedAt = DateTime.now();
  bool _quiet = false;
  int _tab = 0;
  String _spoken = '', _lettersText = '', _meaningText = '', _summary = '';
  String _src = 'auto';
  String _status = 'Tap start, then play your class or video.';
  DateTime _lastLoud = DateTime.now();
  final _waiting = <Uint8List>[]; // recordings not yet turned into text (kept if the network drops)
  bool _working = false;
  bool _rotating = false;
  double _lvl = 0;
  bool _summarising = false;
  String _id = Store.newId(); // this note's place in the saved list
  NoteMode _mode = NoteMode.video;
  final _segs = <(int?, String)>[]; // audio/in-person mode only: each piece tagged with who said it

  String get _l2 => widget.style.copyLang; // second copy ('' = off)
  String get _l3 => widget.style.meaningLang; // translation ('' = off)
  String _name(String c) => kLangs[c] ?? c;

  void _set(VoidCallback f) {
    if (mounted) setState(f);
  }

  @override
  void initState() {
    super.initState();
    unawaited(Api.wake());
    NotesCtl.handler = _onCtl;
  }

  @override
  void dispose() {
    if (NotesCtl.handler == _onCtl) NotesCtl.handler = null;
    _cut?.cancel();
    _lvlT?.cancel();
    _mic.dispose();
    if (_on) _service(false);
    super.dispose();
  }

  Future<void> _onCtl(String what) async {
    if (!_on) return;
    if (what == 'pause') _setPaused(true, fromStrip: true);
    if (what == 'resume') _setPaused(false, fromStrip: true);
    if (what == 'stop') await _stop();
    if (what == 'cancel') await _cancel();
  }

  void _setPaused(bool p, {bool fromStrip = false}) {
    if (!_on || p == _paused) return;
    if (p) {
      _pausedAt = DateTime.now();
    } else {
      _startedAt = _startedAt.add(DateTime.now().difference(_pausedAt)); // paused time does not count towards the demo limit
      _lastLoud = DateTime.now();
    }
    _set(() {
      _paused = p;
      _quiet = false;
      _status = p ? 'Paused. Nothing is being written.' : 'Listening. Notes are being written.';
    });
    if (!fromStrip && Platform.isAndroid) {
      _native.invokeMethod('notesPaused', p).catchError((_) {});
    }
  }

  /// Throws the recording away: nothing is summarised and nothing stays in Saved.
  Future<void> _cancel() async {
    _epoch++;
    _cut?.cancel();
    _lvlT?.cancel();
    try {
      if (_internal) {
        await _rotate();
      } else {
        await _mic.stop();
      }
    } catch (_) {}
    await _service(false);
    _waiting.clear();
    for (final it in List<SavedItem>.of(Store.items)) {
      if (it.id == _id) await Store.remove(it);
    }
    _id = Store.newId();
    _set(() {
      _on = false;
      _paused = false;
      _quiet = false;
      _summarising = false;
      _spoken = _lettersText = _meaningText = _summary = '';
      _segs.clear();
      _status = 'Recording cancelled. Nothing was kept.';
    });
  }

  Future<void> _service(bool on) async {
    if (!Platform.isAndroid) return;
    try {
      await _native.invokeMethod(on ? 'notesOn' : 'notesOff');
    } catch (_) {}
  }

  bool _tapped = false; // a second tap while the first is still working does nothing (no double "Start recording" question)
  Future<void> _once(Future<void> Function() f) async {
    if (_tapped) return;
    _tapped = true;
    try {
      await f();
    } finally {
      _tapped = false;
    }
  }

  Future<void> _start() async {
    if (!await _mic.permit()) {
      _set(() => _status = 'Please allow the microphone for Tilaya.');
      return;
    }
    if (_mode == NoteMode.audio && !await _consentToRecord()) return;
    // Video meeting mode: the phone's own sound (works with the volume down, on Bluetooth, anywhere).
    // Audio/in-person mode (room, or a call on speakerphone): the mic only, so it hears everyone in the room, not just this app.
    _internal = false;
    if (Platform.isAndroid && _mode == NoteMode.video) {
      try {
        _internal = (await _native.invokeMethod('captureStart')) == true;
      } catch (_) {}
    }
    if (_internal) {
      _capT0 = DateTime.now();
      _lvlT = Timer.periodic(const Duration(milliseconds: 250), (_) async {
        try {
          final v = await _native.invokeMethod('captureLevel');
          if (v is num) _onLevel(v.toDouble());
        } catch (_) {}
      });
    } else {
      // Fallback: the microphone, which only hears what the speaker plays.
      if (!await _mic.start(_onLevel)) {
        _set(() => _status = 'Please allow the microphone for Tilaya.');
        return;
      }
      await _service(true); // after the microphone is allowed: Android refuses a mic service before that
    }
    if (_spoken.isNotEmpty) {
      _id = Store.newId();
      _spoken = _lettersText = _meaningText = '';
      _segs.clear();
    }
    _paused = false;
    _lastLoud = DateTime.now();
    _startedAt = DateTime.now();
    _cut = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_on && !_paused && !Api.noLimit && DateTime.now().difference(_startedAt).inSeconds >= Api.demoMinutes * 60) {
        final m = ScaffoldMessenger.maybeOf(context);
        m?.showSnackBar(SnackBar(
          duration: const Duration(seconds: 12),
          content: Text(tr('The free version stops after 5 minutes. Your notes up to here are kept.')),
        ));
        _stop();
        return;
      }
      _slice();
    });
    _set(() {
      _on = true;
      _quiet = false;
      _summary = '';
      _tab = 0;
      _status = _internal ? 'Listening to the phone\'s sound. Notes are being written.' : 'Listening with the microphone. Notes are being written.';
    });
  }

  double get _secs => _internal ? DateTime.now().difference(_capT0).inMilliseconds / 1000 : _mic.seconds;

  Future<Uint8List> _rotate() async {
    if (!_internal) return _mic.rotate();
    _capT0 = DateTime.now();
    final p = await _native.invokeMethod<Uint8List>('captureTake');
    return p == null || p.length < 3200 ? Uint8List(0) : pcmToWav(p);
  }

  void _onLevel(double l) {
    _lvl = l;
    if (_paused) return;
    if (l > 0.006) _lastLoud = DateTime.now();
    final q = DateTime.now().difference(_lastLoud).inSeconds > 15;
    if (q != _quiet && mounted) {
      setState(() {
        _quiet = q;
        _status = q ? (_internal ? 'Nothing is playing. Start the video.' : 'I cannot hear anything. Is the video playing, and the volume up?') : 'Listening. Notes are being written.';
      });
    }
  }

  /// Every 10 to 20 seconds (waiting for a pause in the talking) the recording so far is sent off and a new one starts.
  Future<void> _slice() async {
    if (!(_internal || _mic.on) || _rotating) return;
    if (_paused) {
      // keep emptying the buffer, but throw the sound away
      _rotating = true;
      try {
        await _rotate();
      } finally {
        _rotating = false;
      }
      return;
    }
    final t = _secs;
    if (t < 10 || (t < 20 && _lvl > 0.03)) return;
    _rotating = true;
    try {
      final b = await _rotate();
      if (b.length > 600) {
        _waiting.add(b);
        unawaited(_work());
      }
    } finally {
      _rotating = false;
    }
  }

  Future<void> _work() async {
    if (_working) return;
    _working = true;
    try {
      while (_waiting.isNotEmpty && mounted) {
        final wav = _waiting.first;
        final ep = _epoch;
        try {
          final j = await Api.transcribe(wav, 'auto', widget.style.myLangs.toList(),
              fast: true, ext: (wav.length > 4 && wav[0] == 0x52 && wav[1] == 0x49) ? 'wav' : _mic.ext,
              session: _id);
          if (ep != _epoch) continue; // cancelled while this piece was on its way
          _waiting.removeAt(0);
          final text = ((j['text'] ?? '') as String).trim();
          final lang = (j['language'] ?? 'auto') as String;
          if (lang != 'unknown') _src = lang;
          if (text.isEmpty) continue;
          final r = VoiceCorrect.process(_segs, j['speaker'] as int?, text);
          noteSpeakerWords(j['speaker'] as int?, text);
          _set(() {
            _spoken = r.spoken;
            _segs
              ..clear()
              ..addAll(r.segs);
          });
          _keep();
          unawaited(_extras(text).then((_) => _keep()));
        } catch (e) {
          _set(() => _status = '$e'.contains('free_limit') ? Api.why(e) : 'Waiting for the network. I will keep trying while this screen is open.');
          if (_waiting.length > 40) _waiting.removeAt(0);
          break;
        }
      }
    } finally {
      _working = false;
    }
  }

  /// Saved after every new sentence, so leaving the screen never loses anything.
  void _keep() {
    if (_spoken.trim().isEmpty) return;
    final first = _spoken.trim().split(RegExp(r'\s+')).take(7).join(' ');
    Store.put(SavedItem(
      id: _id,
      kind: 'note',
      title: first,
      lang: _src,
      parts: {'spoken': _spoken, 'letters': _lettersText, 'meaning': _meaningText, 'summary': _summary},
    )).then((ok) {
      if (!ok) _set(() => _status = Store.lastError ?? 'Could not save.');
    });
  }

  Future<void> _extras(String text) async {
    if (_l2.isNotEmpty) {
      try {
        final t = await Api.translit(text, _src, _l2);
        _set(() => _lettersText = _lettersText.isEmpty ? t : '$_lettersText $t');
      } catch (_) {}
    }
    if (_l3.isNotEmpty) {
      try {
        final t = await Api.translate(text, _src == 'auto' ? 'auto' : _src, _l3);
        _set(() => _meaningText = _meaningText.isEmpty ? t : '$_meaningText $t');
      } catch (_) {}
    }
  }

  /// Picking a language for the second copy or the translation ('' switches it off). Everything said so far is redone.
  void _pick(bool copy, String v) {
    if (copy) {
      widget.style.copyLang = v;
    } else {
      widget.style.meaningLang = v;
    }
    unawaited(widget.style.save());
    _set(() {
      if (copy) {
        _lettersText = '';
      } else {
        _meaningText = '';
      }
    });
    if (v.isNotEmpty) unawaited(_catchUp(letters: copy));
  }

  Future<void> _catchUp({required bool letters}) async {
    if (_spoken.isEmpty) return;
    try {
      if (letters) {
        final t = await Api.translit(_spoken, _src, _l2);
        _set(() => _lettersText = t);
      } else {
        final t = await Api.translate(_spoken, _src, _l3);
        _set(() => _meaningText = t);
      }
    } catch (_) {}
  }

  /// After a dropped connection: send the kept speech again, then finish the notes.
  Future<void> _retry() async {
    _set(() {
      _summarising = true;
      _status = 'Making your notes...';
    });
    await _finishNotes();
  }

  /// Back while something is recording or not yet sent: ask first, so a slip of the finger never loses speech.
  Future<void> _confirmLeave() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Leave this page?')),
        content: Text(tr('The part that is not written down yet will be lost.')),
        actions: [
          TapScale(child: TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Leave')))),
          TapScale(child: TextButton(onPressed: () => Navigator.pop(c, false), child: Text(_on ? tr('Keep recording') : tr('Stay')))),
        ],
      ),
    );
    if (ok == true && mounted) Navigator.of(context).pop();
  }

  Future<void> _stop() async {
    _cut?.cancel();
    _lvlT?.cancel();
    var rest = _internal ? await _rotate() : await _mic.stop();
    if (_paused) rest = Uint8List(0);
    await _service(false);
    if (rest.length > 600) _waiting.add(rest);
    _set(() {
      _paused = false;
      _on = false;
      _quiet = false;
      _summarising = true;
      _status = 'Making your notes...';
    });
    await _finishNotes();
  }

  Future<void> _finishNotes() async {
    await _drain();
    if (_waiting.isNotEmpty) {
      // some speech never reached the server: keep it here until the internet is back
      _set(() {
        _summarising = false;
        _status = 'No internet. Your recording is kept while this page is open. Tap Try again when you are connected.';
      });
      return;
    }
    if (_spoken.trim().length < 20) {
      _set(() {
        _summarising = false;
        _status = 'Not enough was heard to make notes.';
      });
      return;
    }
    await _makeSummary();
  }

  /// Waits until every piece has been written, including one that was already being sent when Stop was pressed.
  Future<void> _drain() async {
    for (var i = 0; i < 180; i++) {
      await _work();
      if (!_working) return;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }

  Future<void> _makeSummary() async {
    _set(() {
      _summarising = true;
      _status = 'Making your notes...';
    });
    try {
      String? s;
      for (var i = 0; i < 3 && s == null; i++) {
        try {
          s = await Api.summary(_spoken, _l3.isNotEmpty ? _l3 : (_src == 'auto' ? 'en-IN' : _src));
        } catch (_) {
          await Future<void>.delayed(const Duration(seconds: 3));
        }
      }
      if (s == null || s.trim().isEmpty) throw Exception('no summary');
      _set(() {
        _summary = s!;
        _tab = 3;
        _status = 'Your notes are ready and saved.';
      });
      _keep();
    } catch (_) {
      _set(() => _status = 'Could not make the summary just now. Your full notes are saved. Tap Make summary to try again.');
    } finally {
      _set(() => _summarising = false);
    }
  }

  /// Shown once before each room/call recording starts, so everyone on the call or in the room has been told.
  Future<bool> _consentToRecord() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Starting to record')),
        content: Text(
          tr('We\'re recording this conversation to keep a record of it for future use. '
          'If this is a call, say that out loud now so everyone on the line has heard it.'),
        ),
        actions: [
          TapScale(child: TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Cancel')))),
          TapScale(child: TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Start recording')))),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _confirmCancel() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Delete this recording?')),
        content: Text(tr('Nothing will be kept.')),
        actions: [
          TapScale(child: TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Keep recording')))),
          TapScale(child: TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Delete')))),
        ],
      ),
    );
    if (ok == true) await _cancel();
  }

  Future<void> _toBackground() async {
    try {
      await _native.invokeMethod('toBack');
    } catch (_) {}
  }

  String get _shown => _tab == 0 ? _spoken : (_tab == 1 ? _lettersText : (_tab == 2 ? _meaningText : _summary));

  /// Only color-code once two or more voices have actually turned up; a single speaker looks the same as before.
  bool get _coloredSpeakers => _segs.map((s) => s.$1).whereType<int>().toSet().length > 1;

  /// Person 1, 2, 3 in the order they first spoke, each with its color. One speaker: no label, plain text.
  List<TextSpan> _labelledSpans() {
    final order = <int>[];
    for (final s in _segs) {
      if (s.$1 != null && !order.contains(s.$1!)) order.add(s.$1!);
    }
    final out = <TextSpan>[];
    int? last;
    for (final s in _segs) {
      final sp = s.$1;
      if (sp != null && sp != last) {
        out.add(TextSpan(
          text: '\nPerson ${order.indexOf(sp) + 1}\n',
          style: TextStyle(color: _speakerColors[sp % _speakerColors.length], fontSize: 14, fontWeight: FontWeight.w700),
        ));
      }
      last = sp;
      out.add(TextSpan(
        text: '${s.$2} ',
        style: TextStyle(color: sp == null ? kInk : _speakerColors[sp % _speakerColors.length], fontSize: 18, height: 1.6, fontWeight: sp == null ? FontWeight.w400 : FontWeight.w700),
      ));
    }
    return out;
  }

  List<(int, String)> get _tabs => [
        (0, 'As spoken'),
        if (_l2.isNotEmpty) (1, 'In ${_name(_l2)}'),
        if (_l3.isNotEmpty) (2, '${_name(_l3)} meaning'),
        if (_summary.isNotEmpty) (3, 'Summary'),
      ];

  Widget _toggle(String label, String sub, bool v, void Function(bool) f) => SwitchListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        activeColor: kPrimary,
        title: Text(label, style: const TextStyle(color: kInk)),
        subtitle: Text(sub, style: const TextStyle(color: kSub, fontSize: 13)),
        value: v,
        onChanged: f,
      );

  Widget _picker(String label, String value, void Function(String) f) => Row(children: [
        SizedBox(width: 140, child: Text(label, style: const TextStyle(color: kSub, fontSize: 15))),
        Expanded(
          child: DropdownButton<String>(
            isExpanded: true,
            isDense: true,
            dropdownColor: Colors.white,
            underline: const SizedBox.shrink(),
            value: value.isEmpty || !kLangs.containsKey(value) ? '' : value,
            style: const TextStyle(color: kPrimary, fontSize: 17, fontWeight: FontWeight.w700),
            items: [
              DropdownMenuItem(value: '', child: Text(tr('Off'), style: TextStyle(color: kSub))),
              for (final e in kLangs.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) => f(v ?? ''),
          ),
        ),
      ]);

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs;
    if (!tabs.any((t) => t.$1 == _tab)) _tab = 0;
    return PopScope(
      canPop: !_on && _waiting.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: Scaffold(
      backgroundColor: kNavy,
      appBar: AppBar(title: Text(tr('Notes')), actions: [TapScale(child: IconButton(icon: const Icon(Icons.bookmark_border), tooltip: 'Saved', onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SavedScreen()))))]),
      body: GlowFrame(
        on: _on,
        quiet: _quiet,
        child: TilayaBody(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            // a small phone with large text: the page scrolls instead of squashing the transcript to a line
            child: LayoutBuilder(builder: (context, box) => SingleChildScrollView(child: SizedBox(
              height: math.max(box.maxHeight, MediaQuery.textScalerOf(context).scale(600)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (!_on && _spoken.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Wrap(spacing: 8, children: [
                    ChoiceChip(label: Text(tr('Video meeting mode')), selected: _mode == NoteMode.video, onSelected: (_) => _set(() => _mode = NoteMode.video)),
                    ChoiceChip(label: Text(tr('Audio/in-person mode')), selected: _mode == NoteMode.audio, onSelected: (_) => _set(() => _mode = NoteMode.audio)),
                  ]),
                ),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: kMint, borderRadius: BorderRadius.circular(16)),
                child: Column(children: [
                  Row(children: [
                    Icon(Icons.fiber_manual_record, size: 14, color: _on ? (_quiet ? Colors.grey : Colors.redAccent) : kSub),
                    const SizedBox(width: 8),
                    Expanded(child: Text(tr(_on ? (_paused ? 'Recording paused' : 'Recording notes') : 'Transcript languages'), style: const TextStyle(color: kInk, fontWeight: FontWeight.w700, fontSize: 16))),
                  ]),
                  _picker(tr('2nd copy, written in'), _l2, (v) => _pick(true, v)),
                  _picker(tr('Translation in'), _l3, (v) => _pick(false, v)),
                ]),
              ),
              const SizedBox(height: 8),
              if (tabs.length > 1)
                Wrap(spacing: 8, children: [
                  for (final t in tabs) ChoiceChip(label: Text(t.$2), selected: _tab == t.$1, onSelected: (_) => _set(() => _tab = t.$1)),
                ]),
              const SizedBox(height: 6),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: Colors.white, border: Border.all(color: kLine), borderRadius: BorderRadius.circular(16)),
                  child: SingleChildScrollView(
                    reverse: _on,
                    child: _shown.isEmpty && !_coloredSpeakers
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(tr(_on ? 'Waiting for speech…' : 'Your transcript will appear here.'), style: const TextStyle(color: kSub)),
                          )
                        : _tab == 0 && _coloredSpeakers
                        ? SelectableText.rich(TextSpan(children: _labelledSpans()))
                        : SelectableText(
                            _shown,
                            style: const TextStyle(color: kInk, fontSize: 18, height: 1.45),
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TilayaStatus(text: tr(_status), icon: _summarising ? Icons.hourglass_top : Icons.notes),
              const SizedBox(height: 8),
              if (!_on && !_summarising && _waiting.isNotEmpty)
                TapScale(child: TextButton.icon(onPressed: _retry, icon: const Icon(Icons.refresh), label: Text(tr('Try again')))),
              if (!_on && !_summarising && _waiting.isEmpty && _spoken.trim().length >= 20 && _summary.isEmpty)
                TapScale(child: TextButton.icon(onPressed: _makeSummary, icon: const Icon(Icons.auto_awesome), label: Text(tr('Make summary')))),
              if (_on)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(children: [
                    Expanded(
                      child: TapScale(child: OutlinedButton.icon(
                        onPressed: () => _setPaused(!_paused),
                        icon: Icon(_paused ? Icons.play_arrow : Icons.pause),
                        label: Text(tr(_paused ? 'Resume' : 'Pause'), style: const TextStyle(fontSize: 17)),
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                      )),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TapScale(child: OutlinedButton.icon(
                        onPressed: _confirmCancel,
                        icon: const Icon(Icons.close),
                        label: Text(tr('Cancel'), style: TextStyle(fontSize: 17)),
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), foregroundColor: const Color(0xFFB3261E)),
                      )),
                    ),
                  ]),
                ),
              if (_on)
                TapScale(child: OutlinedButton.icon(
                  onPressed: _toBackground,
                  icon: const Icon(Icons.ondemand_video),
                  label: Text(tr('Go watch my video (notes keep running)')),
                )),
              const SizedBox(height: 8),
              Row(children: [
                if (_summary.isNotEmpty || _spoken.isNotEmpty)
                  TapScale(child: IconButton(
                    onPressed: () => Clipboard.setData(ClipboardData(text: _shown)),
                    icon: const Icon(Icons.copy, color: kPrimary),
                    tooltip: 'Copy',
                  )),
                Expanded(
                  child: SizedBox(
                    height: 56,
                    child: TapScale(child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: _on ? const Color(0xFFB3261E) : kPrimary, foregroundColor: Colors.white),
                      onPressed: _summarising ? null : () => _once(_on ? _stop : _start),
                      child: Text(tr(_on ? 'Stop and make notes' : (_spoken.isEmpty ? 'Start notes' : 'Start again')), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    )),
                  ),
                ),
              ]),
            ])))),
          ),
        ),
      ),
    ));
  }
}
