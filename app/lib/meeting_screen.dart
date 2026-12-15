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
import 'widgets.dart';

/// Meeting mode (Windows, and any phone that opens it): press the meeting shortcut, pick audio or video,
/// choose how long (0 to 3 hours, 5 minutes by default), then Start. Pause, play, stop (saves) and cancel (discards).
/// It stops by itself when the time is up or after a minute of silence. Only recording time counts.
const _speakerColors = [kPrimary, Color(0xFFB3261E), Color(0xFF8E6A00), Color(0xFF1C6E4A), Color(0xFF4A3AA8), Color(0xFFAA3D7A)];
const _silenceLimit = Duration(seconds: 60);
const _loud = 0.02; // loudness above this counts as speech

/// Opens the setup pop-up. The meeting itself opens after Start.
Future<void> showMeetingSetup(BuildContext context, PersonalStyle style) async {
  var video = true;
  var minutes = 5.0; // demo default; the slider goes up to 3 hours
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
      return AlertDialog(
        title: Text(tr('Start a meeting')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            ChoiceChip(label: Text(tr('Audio (in person)')), selected: !video, onSelected: (_) => set(() => video = false)),
            const SizedBox(width: 8),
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
  );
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
  Timer? _tick;
  bool _recording = false;
  bool _done = false;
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
    super.dispose();
  }

  int get _left => widget.capSeconds - _recorded;

  void _second() {
    if (!_recording || _done) return;
    setState(() => _recorded++);
    if (_left == 60) setState(() => _status = 'One minute left.');
    if (_left <= 0) unawaited(_finish('Time is up. Saved.'));
    if (DateTime.now().difference(_lastSpeech) >= _silenceLimit) unawaited(_finish('No speech for a minute. Saved.'));
  }

  void _onLevel(double v) {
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
    final wav = await _mic.stop();
    await _transcribe(wav);
  }

  Future<void> _transcribe(Uint8List wav) async {
    if (wav.isEmpty) return;
    try {
      // Keep this piece's audio (compressed, already Opus) so tapping a line plays the real voice again.
      final dir = await _meetingDir();
      final file = '${dir.path}/$_session-${DateTime.now().microsecondsSinceEpoch}.${_mic.ext}';
      await File(file).writeAsBytes(wav);
      final j = await Api.transcribe(wav, 'auto', widget.style.myLangs.toList(),
          fast: true, ext: _mic.ext, session: _session);
      final text = (j['text'] ?? '').toString().trim();
      final speaker = j['speaker'];
      noteSpeakerWords(speaker is int ? speaker : null, text);
      final lang = (j['language'] ?? '').toString();
      final fixed = await fixGrammar(text, lang, speaker is int ? speaker : null);
      if (text.isNotEmpty && mounted) {
        setState(() {
          _segs.add((speaker is int ? speaker : null, fixed));
          _files.add(file);
        });
      } else {
        await File(file).delete();
      }
    } catch (_) {
      if (mounted) setState(() => _status = 'Could not reach the server for that part.');
    }
  }

  /// Stop: keep what was recorded and save the transcript to this device.
  Future<void> _finish(String message) async {
    if (_done) return;
    if (_recording) await _pause();
    _done = true;
    _tick?.cancel();
    final folder = await _meetingDir();
    final file = File('${folder.path}/$_session.txt');
    await file.writeAsString(_plain());
    if (mounted) setState(() => _status = '$message ${file.path}');
  }

  Future<Directory> _meetingDir() async {
    final dir = await getApplicationDocumentsDirectory();
    return Directory('${dir.path}/meetings')..createSync(recursive: true);
  }

  /// Cancel: throw the whole meeting away, audio included.
  Future<void> _cancel() async {
    _done = true;
    _tick?.cancel();
    if (_recording) await _mic.stop();
    for (final f in _files) {
      await File(f).delete();
    }
    _files.clear();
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
    return Scaffold(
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
              Text(widget.video ? 'Video meeting' : 'In-person meeting', style: const TextStyle(color: kSub)),
              const SizedBox(height: 8),
              Text(_status, style: const TextStyle(color: kSub)),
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
                  if (!_done) ...[
                    IconButton(
                      tooltip: _recording ? 'Pause' : 'Play',
                      onPressed: _recording ? _pause : _resume,
                      icon: Icon(_recording ? Icons.pause : Icons.play_arrow),
                    ),
                    IconButton(tooltip: 'Stop and save', onPressed: () => _finish('Saved.'), icon: const Icon(Icons.stop)),
                    IconButton(tooltip: 'Cancel and discard', onPressed: _cancel, icon: const Icon(Icons.close)),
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
    );
  }
}
