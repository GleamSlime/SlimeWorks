import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/local_codec_tools.dart';
import 'package:slime_works/pages/local_tools/local_tools_screen.dart';
import 'package:slime_works/pages/tools/tools_screen.dart';

import 'helpers/page_golden.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('本地编解码纯函数', () {
    test('Base64 编解码支持中文与 URL-safe/缺失填充', () {
      const text = 'SlimeWorks 你好';
      final encoded = encodeBase64Text(text);
      expect(decodeBase64Text(encoded), text);
      expect(decodeBase64Text('5L2g5aW9'), '你好');
      expect(decodeBase64Text('5L2g5aW9\n'), '你好');
      expect(decodeBase64Text('5L2g5aW9'), '你好');
      expect(decodeBase64Text(base64Url.encode(utf8.encode('你好'))), '你好');
      expect(decodeBase64Text(''), '');
      expect(() => decodeBase64Text('!!!'), throwsFormatException);
      expect(() => decodeBase64Text('abcde'), throwsFormatException);
    });

    test('哈希算法输出标准摘要', () {
      const expectedMd5 = '900150983cd24fb0d6963f7d28e17f72'; // digest
      const expectedSha1 = 'a9993e364706816aba3e25717850c26c9cd0d89d'; // digest
      const expectedSha256 =
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'; // digest
      const expectedSha512 = // digest
          'ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a' // digest
          '2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f'; // digest
      expect(computeHashText('abc', LocalHashAlgorithm.md5), expectedMd5);
      expect(computeHashText('abc', LocalHashAlgorithm.sha1), expectedSha1);
      expect(computeHashText('abc', LocalHashAlgorithm.sha256), expectedSha256);
      expect(computeHashText('abc', LocalHashAlgorithm.sha512), expectedSha512);
    });

    test('JSON 格式化、压缩与非法输入', () {
      const input = '{"a":1,"b":{"c":2}}';
      expect(formatJsonText(input), '{\n  "a": 1,\n  "b": {\n    "c": 2\n  }\n}');
      expect(minifyJsonText('{\n  "a": 1,\n  "b": [1, 2]\n}'), '{"a":1,"b":[1,2]}');
      expect(() => formatJsonText('{bad'), throwsFormatException);
      expect(() => formatJsonText('   '), throwsFormatException);
    });
  });

  group('本地小工具页面', () {
    testWidgets('Base64、哈希与 JSON 操作可交互并显示结果', (tester) async {
      await pumpAppPage(
        tester,
        const LocalToolsScreen(),
        size: const Size(1280, 1000),
      );

      await tester.enterText(
        find.byKey(const ValueKey('local-tools-base64-input')),
        '你好',
      );
      await tester.tap(find.byKey(const ValueKey('local-tools-base64-encode')));
      await tester.pump();
      TextField outputField(String key) =>
          tester.widget<TextField>(find.byKey(ValueKey(key)));
      final encoded = encodeBase64Text('你好');
      expect(
        outputField('local-tools-base64-output').controller!.text,
        encoded,
      );
      await tester.enterText(
        find.byKey(const ValueKey('local-tools-base64-input')),
        encoded,
      );
      await tester.tap(find.byKey(const ValueKey('local-tools-base64-decode')));
      await tester.pump();
      expect(
        outputField('local-tools-base64-output').controller!.text,
        '你好',
      );

      await tester.enterText(
        find.byKey(const ValueKey('local-tools-base64-input')),
        'not-base64!',
      );
      await tester.tap(find.byKey(const ValueKey('local-tools-base64-decode')));
      await tester.pump();
      expect(outputField('local-tools-base64-output').controller!.text, isEmpty);
      expect(find.textContaining('Base64 解码失败'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('local-tools-hash-input')),
        'abc',
      );
      await tester.tap(find.byKey(const ValueKey('local-tools-hash-md5')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('local-tools-hash-run')));
      await tester.pump();
      expect(
        outputField('local-tools-hash-output').controller!.text,
        '900150983cd24fb0d6963f7d28e17f72', // md5 digest
      );

      await tester.enterText(
        find.byKey(const ValueKey('local-tools-json-input')),
        '{"a":1,"b":[1,2]}',
      );
      await tester.tap(find.byKey(const ValueKey('local-tools-json-format')));
      await tester.pump();
      expect(
        outputField('local-tools-json-output').controller!.text,
        '{\n  "a": 1,\n  "b": [\n    1,\n    2\n  ]\n}',
      );
      await tester.tap(find.byKey(const ValueKey('local-tools-json-minify')));
      await tester.pump();
      expect(
        outputField('local-tools-json-output').controller!.text,
        '{"a":1,"b":[1,2]}',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('工具页远程模式隐藏本地小工具卡片', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      registerPageServices();
      final nodes = getIt<NodeSettingsService>();
      nodes.remoteNodes.clear();
      nodes.remoteNodes.add(
        const NodeEndpoint(
          id: 'remote-a',
          name: '测试节点',
          apiBaseUrl: 'http://127.0.0.1:1',
        ),
      );
      nodes.activeNodeId.value = 'remote-a';

      await pumpAppPage(
        tester,
        const ToolsScreen(),
        size: const Size(1280, 1000),
      );
      await advance(tester, steps: 4);
      expect(find.text('本地小工具'), findsNothing);

      nodes.activeNodeId.value = '';
      await tester.pump();
      expect(find.text('本地小工具'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
