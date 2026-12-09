/// Smart corrections for dictation: "forget that"/"scratch that" mid-sentence, "change the
/// last line to X", and turning a spoken "1, 2, 3" into a numbered list. All three run on
/// each new transcribed chunk before it is appended to the note.
class VoiceCorrect {
  // shortcut: covers English plus the Hinglish phrases Gladson actually used ("forget that",
  // "no forget that"); doesn't cover every Indian-language rendering of "undo" yet.
  static final _trigger = RegExp(
    r'\b(forget (that|it|this)|scratch that|cancel that|undo that|never\s?mind|chhodo( do)?|bhool\s?(jao|ja))\b',
    caseSensitive: false,
  );

  static final _changeLast = RegExp(
    r'^(?:change|replace)\s+(?:the\s+)?last\s+(?:line|sentence)\s+(?:to|with)\s+(.+)$',
    caseSensitive: false,
  );

  /// Given what's been kept so far ([segs]) and the next transcribed chunk ([incoming]),
  /// returns the full spoken text and the updated segment list to replace them with.
  static ({String spoken, List<(int?, String)> segs}) process(
    List<(int?, String)> segs,
    int? speaker,
    String incoming,
  ) {
    final forget = _trigger.firstMatch(incoming);
    if (forget != null) {
      final keep = incoming.substring(forget.end).trim();
      var rest = segs.isEmpty ? segs : segs.sublist(0, segs.length - 1);
      if (keep.isEmpty) return (spoken: _join(rest), segs: rest);
      rest = _dropToRepeat(rest, keep);
      final kept = [...rest, (speaker, ListDetect.toList(keep) ?? keep)];
      return (spoken: _join(kept), segs: kept);
    }

    final change = _changeLast.firstMatch(incoming.trim());
    if (change != null && segs.isNotEmpty) {
      final edited = [...segs.sublist(0, segs.length - 1), (segs.last.$1, change.group(1)!.trim())];
      return (spoken: _join(edited), segs: edited);
    }

    final appended = [...segs, (speaker, ListDetect.toList(incoming) ?? incoming)];
    return (spoken: _join(appended), segs: appended);
  }

  static String _join(List<(int?, String)> segs) => segs.map((s) => s.$2).join(' ');

  /// If the correction repeats something said right before the mistake (e.g. both start with
  /// "add"), drop everything from that repeat onward too, not just the one broken piece.
  /// shortcut: only looks at the last 3 segments; a correction referring further back just
  /// drops the single most recent one instead.
  static List<(int?, String)> _dropToRepeat(List<(int?, String)> segs, String keep) {
    final anchor = keep.split(RegExp(r'\s+')).take(2).join(' ').toLowerCase();
    if (anchor.isEmpty) return segs;
    final start = segs.length > 3 ? segs.length - 3 : 0;
    for (var i = segs.length - 1; i >= start; i--) {
      if (segs[i].$2.toLowerCase().contains(anchor)) return segs.sublist(0, i);
    }
    return segs;
  }
}

class ListDetect {
  // A marker is a bare number 1-9 (or 10-19) at a word boundary, optionally followed by . or ).
  static final _marker = RegExp(r'(?:^|[\s,])([1-9][0-9]?)[.)]?\s+');

  /// If [text] contains spoken numbers 1, 2, 3, ... in order marking separate items (e.g. "1
  /// milk 2 eggs 3 bread"), returns it as a numbered list, one item per line. Otherwise null.
  /// shortcut: digits only ("1 2 3"), not spelled-out numbers ("one two three").
  static String? toList(String text) {
    final matches = _marker.allMatches(text).toList();
    if (matches.length < 2) return null;
    for (var i = 0; i < matches.length; i++) {
      if (int.parse(matches[i].group(1)!) != i + 1) return null;
    }
    final items = <String>[];
    for (var i = 0; i < matches.length; i++) {
      final start = matches[i].end;
      final end = i + 1 < matches.length ? matches[i + 1].start : text.length;
      final item = text.substring(start, end).trim().replaceAll(RegExp(r'[,.]$'), '');
      if (item.isEmpty) return null;
      items.add(item);
    }
    return List.generate(items.length, (i) => '${i + 1}. ${items[i]}').join('\n');
  }
}
