import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/debug_log/debug_log_models.dart';

void main() {
  group('DebugLogRedactor', () {
    test('嵌套敏感键和中文标签全部打码，普通搜索词保留', () {
      final safe = DebugLogRedactor.jsonSafeMap(<String, Object?>{
        'keyword': '凡人修仙传',
        'password': 'plain-password',
        'authCode': '123456',
        'nested': <String, Object?>{
          'access_token': 'abc.def',
          'search': 'hello',
          'Authorization': 'Bearer secret-token',
        },
        'items': <Object?>[
          <String, Object?>{'cookie': 'SID=secret'},
          '普通文本',
        ],
      });
      final encoded = safe.toString();
      expect(encoded, contains('凡人修仙传'));
      expect(encoded, contains('hello'));
      expect(encoded, isNot(contains('plain-password')));
      expect(encoded, isNot(contains('123456')));
      expect(encoded, isNot(contains('abc.def')));
      expect(encoded, isNot(contains('secret-token')));
      expect(encoded, isNot(contains('SID=secret')));
      expect((safe['nested'] as Map)['access_token'], DebugLogRedactor.mask);
    });

    test('URL query 与 Bearer/Cookie 文本脱敏', () {
      final text = DebugLogRedactor.message(
        'GET /node?sw_auth=deadbeef&query=test '
        'Authorization: Bearer abc123 cookie: SID=secret; theme=dark',
      );
      expect(text, contains('query=test'));
      expect(text, isNot(contains('deadbeef')));
      expect(text, isNot(contains('abc123')));
      expect(text, isNot(contains('SID=secret')));
      expect(text, contains('***'));
    });

    test('带引号的 JSON 和键值形式凭据也会打码', () {
      final text = DebugLogRedactor.message(
        'password: hunter2, "token":"json-secret", {sw_auth: header-secret}',
      );
      expect(text, isNot(contains('hunter2')));
      expect(text, isNot(contains('json-secret')));
      expect(text, isNot(contains('header-secret')));
      expect(text, contains('"token":"***"'));
      final spaced = DebugLogRedactor.message(
        'password: "correct horse battery staple"',
      );
      expect(spaced, isNot(contains('correct horse')));
      final auth = DebugLogRedactor.message(
        '"Authorization":"Basic dXNlcjpwYXNz"',
      );
      expect(auth, isNot(contains('dXNlcjpwYXNz')));
      final basic = DebugLogRedactor.message(
        'Authorization: Basic dXNlcjpwYXNz',
      );
      expect(basic, isNot(contains('dXNlcjpwYXNz')));
      final escaped = DebugLogRedactor.message(
        r'config_json={\"password\":\"escaped-secret\",\"keyword\":\"保留\"}',
      );
      expect(escaped, isNot(contains('escaped-secret')));
      expect(escaped, contains('保留'));
    });

    test('超长值截断且保留原始长度', () {
      final value = 'x' * 5000;
      final result = DebugLogRedactor.text(value, maxLength: 100);
      expect(result.length, lessThan(160));
      expect(result, contains('原始 5000 字符'));
    });

    test('事件 JSON 不包含不可序列化对象', () {
      final event = DebugLogEvent(
        timestamp: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        level: DebugLogLevel.warn,
        category: 'test',
        message: 'hello',
        stack: 'stack',
        extra: <String, Object?>{
          'future': Object(),
          'date': DateTime.fromMillisecondsSinceEpoch(0),
        },
      );
      final json = event.toJson();
      expect(json['timestamp_ms'], 1700000000000);
      expect(json['level'], 'warn');
      final extra = json['extra'] as Map<String, Object?>;
      expect(extra['date'], isA<String>());
    });
  });
}
