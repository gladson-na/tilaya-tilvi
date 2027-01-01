import 'dart:io';

import 'package:flutter_tts/flutter_tts.dart';

/// The device's own voice. On Windows the plugin crashes the whole app when it is told to stop before it has ever
/// spoken (it answers a "speak" call that does not exist), so that first stop is skipped.
class Voice extends FlutterTts {
  static bool _spoke = false; // shared: the Windows plugin is one object for every page

  @override
  Future<dynamic> speak(String text, {bool focus = false}) {
    _spoke = true;
    return super.speak(text, focus: focus);
  }

  @override
  Future<dynamic> stop() async => Platform.isWindows && !_spoke ? 1 : await super.stop();
}
