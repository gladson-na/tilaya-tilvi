import 'package:flutter_test/flutter_test.dart';
import 'package:tilda_app/api.dart';

void main() {
  tearDown(() => Api.demoCode = '');

  test('a demo code goes out with every kind of call, and an odd one cannot break the request', () {
    expect(Api.jsonHeaders.containsKey('X-Tilda-Demo'), false);
    Api.demoCode = 'amber-owl-11';
    expect(Api.jsonHeaders['X-Tilda-Demo'], 'amber-owl-11');
    Api.demoCode = 'ünï-😀';
    expect(Api.headers['X-Tilda-Demo']!.codeUnits.every((c) => c < 128), true);
  });

  test('the daily limit is never reported as an internet problem', () {
    expect(Api.why(Exception('free_limit')), contains('free turns'));
    expect(Api.why(Exception('SocketException')), contains('internet'));
  });
}
