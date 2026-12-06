import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/node/node_json.dart';

void main() {
  group('NodeJson', () {
    test('列表只保留 Map 并转换为强类型 Map', () {
      final result = NodeJson.mapList([
        {'id': '1'},
        'invalid',
        <dynamic, dynamic>{'id': 2},
      ]);
      expect(result, hasLength(2));
      expect(result.first['id'], '1');
      expect(result.last['id'], 2);
      expect(NodeJson.mapList(null), isEmpty);
    });

    test('节点字符串数值可安全读取，异常值使用兜底', () {
      expect(NodeJson.intValue('12'), 12);
      expect(NodeJson.intValue(12.9), 12);
      expect(NodeJson.intValue('bad', fallback: 7), 7);
      expect(NodeJson.doubleValue('1.25'), 1.25);
      expect(NodeJson.doubleValue(false, fallback: 2), 2);
    });

    test('布尔值兼容节点可能返回的字符串和数字', () {
      expect(NodeJson.boolValue('true'), isTrue);
      expect(NodeJson.boolValue('1'), isTrue);
      expect(NodeJson.boolValue('0'), isFalse);
      expect(NodeJson.boolValue(1), isTrue);
      expect(NodeJson.boolValue('bad', fallback: true), isTrue);
    });

    test('非 Map 响应不会抛出类型转换异常', () {
      expect(NodeJson.asMap('bad'), isEmpty);
      expect(NodeJson.stringList(['/a', 2, null]), ['/a', '2', '']);
    });
  });
}
