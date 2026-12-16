import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/game_library/detail/game_detail_screen.dart';

void main() {
  test('游戏详情外链只接受带主机名的 http/https', () {
    expect(
      parseSafeGameDetailHttpUri('https://zh.moegirl.org.cn/测试')?.host,
      'zh.moegirl.org.cn',
    );
    expect(
      parseSafeGameDetailHttpUri(' http://example.com/a?b=1 ')?.toString(),
      'http://example.com/a?b=1',
    );
    expect(parseSafeGameDetailHttpUri('javascript:alert(1)'), isNull);
    expect(parseSafeGameDetailHttpUri('file:///etc/passwd'), isNull);
    expect(parseSafeGameDetailHttpUri('tel:123456'), isNull);
    expect(parseSafeGameDetailHttpUri('mailto:test@example.com'), isNull);
    expect(parseSafeGameDetailHttpUri('data:text/html,<h1>x</h1>'), isNull);
    expect(parseSafeGameDetailHttpUri('https://'), isNull);
    expect(parseSafeGameDetailHttpUri('/relative/path'), isNull);
    expect(parseSafeGameDetailHttpUri(''), isNull);
  });
}
