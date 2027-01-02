import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'l10n.dart';
import 'personal_style.dart';
import 'speaker_gender.dart';
import 'store.dart';
import 'widgets.dart';

/// Meeting mode (Windows, and any phone that opens it): press the meeting shortcut, pick audio or video,
/// choose how long (0 to 3 hours, 5 minutes by default), then Start. Pause, play, stop (saves) and cancel (discards).
/// It stops by itself when the time is up or after a minute of silence. Only recording time counts.
const _speakerColors = [kPrimary, Color(0xFFB3261E), Color(0xFF8E6A00), Color(0xFF1C6E4A), Color(0xFF4A3AA8), Color(0xFFAA3D7A)];
const _silenceLimit = Duration(seconds: 60);
const _loud = 0.02; // loudness above this counts as speech

bool _setupOpen = false;

/// Opens the setup pop-up. The meeting itself opens after Start.
Future<void> showMeetingSetup(BuildContext context, PersonalStyle style) async {
  if (_setupOpen) return; // the shortcut pressed twice must not stack two boxes
  _setupOpen = true;
  var video = true;
  var minutes = 5.0; // demo default; the slider goes up to 3 hours
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      return AlertDialog(
        scrollable: true, // a short window
        title: Text(tr('Start a meeting')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
            ChoiceChip(label: Text(tr('Audio (in person)')), selected: !video, onSelected: (_) => set(() => video = false)),
            ChoiceChip(label: Text(tr('Video (Zoom, YouTube)')), selected: video, onSelected: (_) => set(() => video = true)),
          ]),
          const SizedBox(height: 16),
          Text('Length: ${minutes.round()} min', style: const TextStyle(color: kSub)),
          Slider(value: minutes, min: 0, max: 180, divisions: 180, label: '${minutes.round()} min', onChanged: (v) => set(() => minutes = v < 1 ? 1 : v)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.of(context).push(MaterialPageRoute(
                fullscreenDialog: true,
                builder: (_) => MeetingScreen(style: style, video: video, capSeconds: (minutes * 60).round()),
              ));
            },
            child: Text(tr('Start')),
          ),
        ],
      );
    }),
  ).whenComplete(() => _setupOpen = false);
}

class MeetingScreen extends StatefulWidget {
  const MeetingScreen({super.key, required this.style, required this.video, required this.capSeconds});
  final PersonalStyle style;
  final bool video;
  final int capSeconds;

  @override
  State<MeetingScreen> createState() => _MeetingScreenState();
}

class _MeetingScreenState extends State<MeetingScreen> {
  final _mic = Mic(clean: false);
  final _segs = <(int?, String)>[];
  final _files = <String>[]; // the saved audio of each line, same order as _segs; played on tap, so no new voice is made
  final _player = AudioPlayer();
  final _recs = <TapGestureRecognizer>[];
  final _session = 'meeting-${DateTime.now().microsecondsSinceEpoch}';
  final _savedId = Store.newId();
  Timer? _tick;
  final _waiting = <(Uint8List, String)>[]; // pieces not yet written down: the sound and its file
  bool _recording = false;
  bool _done = false;
  bool _finishing = false;
  bool _cancelled = false;
  bool _working = false;
  Future<void>? _cutting;
  double _level = 0;
  int _recorded = 0; // seconds of actual recording
  DateTime _lastSpeech = DateTime.now();
  String _status = 'Starting…';

  @override
  void initState() {
    super.initState();
    _resume();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _second());
  }

  @override
  void dispose() {
    _tick?.cancel();
    for (final r in _recs) {
      r.dispose();
    }
    _player.dispose();
    unawaited(_mic.dispose());
    super.dispose();
  }

  int get _left => widget.capSeconds - _recorded;

  void _second() {
    if (!_recording || _done) return;
    setState(() => _recorded++);
    // every 10 to 20 seconds, in a pause if there is one: the text appears live and a long meeting is never one huge upload
    final s = _mic.seconds;
    if (_cutting == null && (s >= 20 || (s >= 10 && _level < 0.03))) {
      _cutting = _mic.rotate().then(_add).whenComplete(() => _cutting = null);
    }
    if (_left == 60) setState(() => _status = 'One minute left.');
    if (_left <= 0) unawaited(_finish('Time is up. Saved.'));
    if (DateTime.now().difference(_lastSpeech) >= _silenceLimit) unawaited(_finish('No speech for a minute. Saved.'));
  }

  void _onLevel(double v) {
    _level = v;
    if (v > _loud) _lastSpeech = DateTime.now();
  }

  Future<void> _resume() async {
    if (_done) return;
    if (!await _mic.start(_onLevel)) {
      setState(() => _status = 'Please allow the microphone for Tilaya.');
      return;
    }
    _lastSpeech = DateTime.now();
    setState(() {
      _recording = true;
      _status = 'Recording';
    });
  }

  /// Pause: the piece recorded so far is sent for text now; nothing records until play.
  Future<void> _pause() async {
    if (!_recording) return;
    setState(() {
      _recording = false;
      _status = 'Paused';
    });
    await _cutting; // a cut in progress would switch the microphone back on
    await _add(await _mic.stop());
  }

  /// The sound is on disk before anything is sent, so a lost connection never loses it (and a tap on a line replays it).
  Future<void> _add(Uint8List sound) async {
    if (sound.isEmpty || _cancelled) return;
    final dir = await _meetingDir();
    final file = '${dir.path}/$_session-${DateTime.now().microsecondsSinceEpoch}.${_mic.ext}';
    await File(file).writeAsBytes(sound);
    _waiting.add((sound, file));
    unawaited(_work());
  }

  /// Writes the waiting pieces down, in order. Stops at the first failure; the next piece, or Try again, starts it again.
  Future<void> _work() async {
    if (_working) return;
    _working = true;
    try {
      while (_waiting.isNotEmpty && !_cancelled) {
        final (sound, file) = _waiting.first;
        final j = await Api.transcribe(sound, 'auto', widget.style.myLangs.toList(), fast: true, ext: file.split('.').last, session: _session);
        final text = (j['text'] ?? '').toString().trim();
        final speaker = j['speaker'] is int ? j['speaker'] as int : null;
        final fixed = text.isEmpty ? '' : await fixGrammar(text, (j['language'] ?? '').toString(), speaker);
        if (_cancelled) return;
        _waiting.removeAt(0);
        if (text.isEmpty) {
          await File(file).delete();
          continue;
        }
        noteSpeakerWords(speaker, text);
        _segs.add((speaker, fixed));
        _files.add(file);
        if (mounted) setState(() => _status = _recording ? 'Recording' : _status);
        await _save();
      }
    } catch (e) {
      if (mounted) setState(() => _status = '$e'.contains('free_limit') ? Api.why(e) : 'No internet. The sound is kept and will be written down later.');
    } finally {
      _working = false;
    }
  }

  Future<String> _save() async {
    final file = File('${(await _meetingDir()).path}/$_session.txt');
    await file.writeAsString(_plain());
    return file.path;
  }

  /// Stop: keep what was recorded, write down what is still waiting, and save.
  Future<void> _finish(String message) async {
    if (_done || _finishing) return;
    setState(() => _finishing = true);
    await _pause();
    if (mounted) setState(() => _status = 'Making your notes...');
    while (_working && !_cancelled) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    await _work();
    if (_cancelled) return;
    _tick?.cancel();
    final path = await _save();
    if (_segs.isNotEmpty) {
      final words = _segs.map((s) => s.$2).join(' ');
      await Store.put(SavedItem(
          id: _savedId, kind: 'note', title: words.split(RegExp(r'\s+')).take(7).join(' '), parts: {'spoken': _plain()})); // also under Saved on Home
    }
    _done = true;
    _finishing = false;
    if (mounted) {
      setState(() => _status = _waiting.isNotEmpty
          ? 'No internet. The sound is kept. Tap Try again when you are connected.'
          : _segs.isEmpty
              ? 'Not enough was heard to make notes.'
              : '$message $path');
    }
  }

  void _retry() {
    setState(() => _done = false);
    unawaited(_finish('Saved.'));
  }

  Future<Directory> _meetingDir() async {
    final dir = await getApplicationDocumentsDirectory();
    return Directory('${dir.path}/meetings')..createSync(recursive: true);
  }

  /// Cancel or Back: ask first, one wrong click must not lose a meeting. Recording goes on while the question is open.
  Future<void> _askCancel() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Delete this recording?')),
        content: Text(tr('Nothing will be kept.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Delete'))),
          FilledButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Keep recording'))),
        ],
      ),
    );
    if (ok == true && mounted && !_done) await _cancel();
  }

  /// Throws the whole meeting away, audio included.
  Future<void> _cancel() async {
    _done = _cancelled = true;
    _tick?.cancel();
    await _cutting;
    if (_recording) await _mic.stop();
    for (final f in [..._files, for (final w in _waiting) w.$2, '${(await _meetingDir()).path}/$_session.txt']) {
      if (File(f).existsSync()) await File(f).delete();
    }
    _files.clear();
    _waiting.clear();
    _segs.clear();
    if (mounted) Navigator.of(context).pop();
  }

  String _plain() => _segs.map((s) => s.$1 == null ? s.$2 : 'Person ${_order().indexOf(s.$1!) + 1}: ${s.$2}').join('\n');

  List<int> _order() {
    final order = <int>[];
    for (final s in _segs) {
      if (s.$1 != null && !order.contains(s.$1!)) order.add(s.$1!);
    }
    return order;
  }

  /// Person 1, 2, 3 in the order they first spoke, each with its color. One speaker: plain text.
  List<TextSpan> _spans() {
    final order = _order();
    final out = <TextSpan>[];
    for (final r in _recs) {
      r.dispose();
    }
    _recs.clear();
    int? last;
    for (var i = 0; i < _segs.length; i++) {
      final s = _segs[i];
      final sp = s.$1;
      if (order.length > 1 && sp != null && sp != last) {
        out.add(TextSpan(
          text: '\nPerson ${order.indexOf(sp) + 1}\n',
          style: TextStyle(color: _speakerColors[sp % _speakerColors.length], fontSize: 14, fontWeight: FontWeight.w700),
        ));
      }
      last = sp;
      final colored = order.length > 1 && sp != null;
      final rec = TapGestureRecognizer()..onTap = () => _play(i);
      _recs.add(rec);
      out.add(TextSpan(
        recognizer: rec,
        text: '${s.$2} ',
        style: TextStyle(
          color: colored ? _speakerColors[sp! % _speakerColors.length] : kInk,
          fontSize: 18,
          height: 1.6,
          fontWeight: colored ? FontWeight.w700 : FontWeight.w400,
        ),
      ));
    }
    return out;
  }

  /// Tapping a line plays its saved audio; nothing is generated, so no credits are used.
  Future<void> _play(int i) async {
    if (i >= _files.length) return;
    await _player.stop();
    await _player.play(DeviceFileSource(_files[i]));
  }

  String _mmss(int s) => '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final left = _left.clamp(0, widget.capSeconds);
    return PopScope(
      canPop: _done,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _askCancel();
      },
      child: Scaffold(
      backgroundColor: kBg,
      body: Stack(children: [
        // The glow: a soft teal edge over the whole screen while recording.
        if (_recording)
          const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  radius: 1.05,
                  colors: [Color(0x00000000), Color(0x550B6B5A)],
                  stops: [0.6, 1],
                ),
              ),
              child: SizedBox.expand(),
            ),
          ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              Text(tr(widget.video ? 'Video meeting' : 'In-person meeting'), style: const TextStyle(color: kSub)),
              const SizedBox(height: 8),
              Text(tr(_status), textAlign: TextAlign.center, style: const TextStyle(color: kSub)),
              const SizedBox(height: 12),
              Expanded(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: Colors.white, border: Border.all(color: kLine), borderRadius: BorderRadius.circular(16)),
                  child: SingleChildScrollView(
                    reverse: true,
                    child: _segs.isEmpty
                        ?  Text(tr('Your transcript will appear here.'), style: TextStyle(color: kSub))
                        : SelectableText.rich(TextSpan(children: _spans())),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              // The floating bar: time recorded on the left, time left on the right.
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: kLine)),
                child: Row(children: [
                  Text(_mmss(_recorded), style: const TextStyle(fontWeight: FontWeight.w700)),
                  const Spacer(),
                  if (_finishing)
                    const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3))
                  else if (!_done) ...[
                    IconButton(
                      tooltip: _recording ? 'Pause' : 'Play',
                      onPressed: _recording ? _pause : _resume,
                      icon: Icon(_recording ? Icons.pause : Icons.play_arrow),
                    ),
                    IconButton(tooltip: 'Stop and save', onPressed: () => _finish('Saved.'), icon: const Icon(Icons.stop)),
                    IconButton(tooltip: 'Cancel and discard', onPressed: _askCancel, icon: const Icon(Icons.close)),
                  ] else if (_waiting.isNotEmpty) ...[
                    TextButton(onPressed: _retry, child: Text(tr('Try again'))),
                    FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Close'))),
                  ] else
                    FilledButton(onPressed: () => Navigator.of(context).pop(), child:  Text(tr('Close'))),
                  const Spacer(),
                  Text('${_mmss(left)} left', style: const TextStyle(color: kSub)),
                ]),
              ),
            ]),
          ),
        ),
      ]),
    ));
  }
}
