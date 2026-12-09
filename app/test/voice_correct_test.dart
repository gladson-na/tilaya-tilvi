import 'package:flutter_test/flutter_test.dart';
import 'package:tilda_app/voice_correct.dart';

void main() {
  test('forget that erases the last piece and keeps what follows', () {
    final segs = [(null as int?, 'add milk')];
    final r = VoiceCorrect.process(segs, null, 'no forget that add eggs');
    expect(r.spoken, 'add eggs');
    expect(r.segs.length, 1);
  });

  test('forget that with nothing after it just drops the last piece', () {
    final segs = [(null as int?, 'add milk'), (null as int?, 'add eggs')];
    final r = VoiceCorrect.process(segs, null, 'scratch that');
    expect(r.spoken, 'add milk');
    expect(r.segs.length, 1);
  });

  test('a repeated word erases back further, not just the last piece', () {
    final segs = [(null as int?, 'please add butter'), (null as int?, 'and some sugar')];
    final r = VoiceCorrect.process(segs, null, 'forget that add butter and jam');
    expect(r.spoken, 'add butter and jam');
    expect(r.segs.length, 1);
  });

  test('change last line to X edits in place instead of appending', () {
    final segs = [(null as int?, 'meet at 5pm')];
    final r = VoiceCorrect.process(segs, null, 'change the last line to meet at 6pm');
    expect(r.spoken, 'meet at 6pm');
    expect(r.segs.length, 1);
  });

  test('ordinary speech with no trigger just appends', () {
    final segs = [(null as int?, 'hello there')];
    final r = VoiceCorrect.process(segs, null, 'how are you');
    expect(r.spoken, 'hello there how are you');
    expect(r.segs.length, 2);
  });

  test('spoken numbers become a numbered list', () {
    final segs = <(int?, String)>[];
    final r = VoiceCorrect.process(segs, null, '1 milk 2 eggs 3 bread');
    expect(r.spoken, '1. milk\n2. eggs\n3. bread');
  });

  test('ListDetect ignores numbers that are not sequential', () {
    expect(ListDetect.toList('I have 2 cats and 5 dogs'), null);
  });

  test('ListDetect needs at least two markers', () {
    expect(ListDetect.toList('1 just one thing'), null);
  });
}
