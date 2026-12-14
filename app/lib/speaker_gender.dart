import 'api.dart';

/// Works out a speaker's gender from their own words, for Hindi-style verb endings.
/// Kept out of sight: it is never shown on screen. Screens label speakers Person 1, 2, 3 only.
enum SpeakerGender { unknown, woman, man }

// Gendered verb forms that go with "main" (I). Only the speaker's own first-person sentences count.
final _womanForm = RegExp(r'(गई|गयी|रही|जाती|करती|खाती|जाऊंगी|खाऊंगी|करूंगी|बोली|आई|हूँ ?गई)');
final _manForm = RegExp(r'(गया|रहा|जाता|करता|खाता|जाऊंगा|खाऊंगा|करूंगा|बोला|आया)');

/// A sentence with "मैं" and one clear gendered form gives the gender. Anything else stays unknown.
SpeakerGender guessFromWords(String text) {
  if (!text.contains('मैं')) return SpeakerGender.unknown;
  final w = _womanForm.hasMatch(text);
  final m = _manForm.hasMatch(text);
  if (w == m) return SpeakerGender.unknown;
  return w ? SpeakerGender.woman : SpeakerGender.man;
}

/// Gender per speaker number, for the session on screen. Never displayed.
final Map<int, SpeakerGender> kSpeakerGender = {};

/// Remember what a line says about its speaker. A clear answer is kept; a later clear one replaces it.
void noteSpeakerWords(int? speaker, String text) {
  if (speaker == null) return;
  final g = guessFromWords(text);
  if (g != SpeakerGender.unknown) kSpeakerGender[speaker] = g;
}

/// Fixes one line's gendered verbs for its speaker, once that speaker's gender is known.
/// Returns the text as it was when nothing needs fixing (no call made).
Future<String> fixGrammar(String text, String lang, int? speaker) async {
  final g = speaker == null ? null : kSpeakerGender[speaker];
  if (g == null || g == SpeakerGender.unknown) return text;
  try {
    return await Api.grammar(text, lang, g == SpeakerGender.woman ? 'woman' : 'man');
  } catch (_) {
    return text;
  }
}
