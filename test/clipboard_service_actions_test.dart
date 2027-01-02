import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/clipboard_platform_bridge.dart';
import 'package:slime_works/core/services/clipboard_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';

class _FakeNodes extends NodeSettingsService {
  final List<({String action, Map<String, dynamic> params})> calls =
      <({String action, Map<String, dynamic> params})>[];
  Map<String, dynamic> Function(String action, Map<String, dynamic> params)?
  handler;

  @override
  Future<Map<String, dynamic>> callLocalNodeAction({
    required String action,
    Map<String, dynamic> params = const {},
    bool silent = true,
  }) async {
    calls.add((action: action, params: params));
    final data = handler?.call(action, params) ?? <String, dynamic>{};
    return <String, dynamic>{'success': true, 'data': data};
  }

  @override
  Future<Map<String, dynamic>> callNodeAction({
    required String nodeId,
    required String action,
    Map<String, dynamic> params = const {},
    bool silent = false,
  }) async => throw StateError('不应调用远程节点');
}

class _FakeBridge implements ClipboardPlatformBridge {
  _FakeBridge({this.available = true});

  bool available;
  ClipboardPlatformChange? current;
  int changeCount = 0;
  final List<Uint8List> writtenImages = <Uint8List>[];
  final List<String> writtenTexts = <String>[];

  @override
  Future<bool> probe() async => available;

  @override
  Future<ClipboardPlatformChange> readChange(int sinceChangeCount) async {
    return current ?? ClipboardPlatformChange(changeCount: changeCount);
  }

  @override
  Future<int?> writeText(String text) async {
    writtenTexts.add(text);
    return ++changeCount;
  }

  @override
  Future<int?> writeImage(Uint8List bytes, {String mime = 'image/png'}) async {
    writtenImages.add(Uint8List.fromList(bytes));
    return ++changeCount;
  }

  @override
  Future<bool> writeRichText(String text, String html) async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('保存保留策略后持久化本地快照需要的偏好，供 ime_config.json 使用', () async {
    final nodes = _FakeNodes()
      ..handler = (action, params) {
        if (action == 'clipboard_set_config') {
          return <String, dynamic>{
            'config': <String, dynamic>{
              'max_items': params['max_items'] ?? 100,
              'retention_days': params['retention_days'] ?? 7,
            },
          };
        }
        return <String, dynamic>{};
      };
    final service = ClipboardService(nodes);
    await service.init();
    final applied = await service.saveConfig(maxItems: 250, retentionDays: 14);
    expect(applied.maxItems, 250);
    expect(applied.retentionDays, 14);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(ClipboardService.prefsMaxItems), 250);
    expect(prefs.getInt(ClipboardService.prefsRetentionDays), 14);
    expect(prefs.getBool(ClipboardService.prefsClipboardEnabled), isTrue);

    await service.setRealtimeEnabled(true);
    expect(prefs.getBool(ClipboardService.prefsRealtimeEnabled), isTrue);
    expect(prefs.getBool(ClipboardService.prefsClipboardEnabled), isTrue);
  });

  test('桌面原生桥可用时优先读取系统剪切板（文本/图片/敏感/超限分支）', () async {
    final nodes = _FakeNodes()
      ..handler = (action, params) => <String, dynamic>{
        'accepted': true,
        'duplicate': false,
        'cursor': 3,
      };
    final bridge = _FakeBridge();
    final service = ClipboardService(
      nodes,
      platformBridge: bridge,
      systemTextReader: () async => '不应走到文本回退',
      realtimeSupportedOverride: true,
    );
    nodes.localNodeAuthCode.value = 'test-secret';
    await service.init();

    bridge.current = const ClipboardPlatformChange(
      changeCount: 5,
      kind: 'text',
      text: '桌面复制文本',
      mime: 'text/plain; charset=utf-8',
    );
    final textResult = await service.syncCurrentClipboard();
    expect(textResult.accepted, isTrue);
    final push = nodes.calls.last;
    expect(push.action, 'clipboard_push');
    final item = push.params['item'] as Map<String, dynamic>;
    expect(item['kind'], 'text');
    expect(item['size'], utf8.encode('桌面复制文本').length);

    bridge.current = ClipboardPlatformChange(
      changeCount: 6,
      kind: 'image',
      bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
      mime: 'image/png',
    );
    await service.syncCurrentClipboard();
    expect(
      (nodes.calls.last.params['item'] as Map<String, dynamic>)['kind'],
      'image',
    );

    bridge.current = const ClipboardPlatformChange(
      changeCount: 7,
      concealed: true,
    );
    await expectLater(
      service.syncCurrentClipboard(),
      throwsA(
        isA<ClipboardException>().having(
          (e) => e.kind,
          'kind',
          ClipboardErrorKind.invalidInput,
        ),
      ),
    );

    bridge.current = const ClipboardPlatformChange(
      changeCount: 8,
      kind: 'text',
      tooLarge: true,
    );
    await expectLater(
      service.syncCurrentClipboard(),
      throwsA(
        isA<ClipboardException>().having(
          (e) => e.kind,
          'kind',
          ClipboardErrorKind.tooLarge,
        ),
      ),
    );
  });

  test('原生桥不可用时回退读取系统文本，空剪切板给出明确错误', () async {
    final nodes = _FakeNodes()
      ..handler = (action, params) => <String, dynamic>{
        'accepted': true,
        'duplicate': false,
        'cursor': 1,
      };
    var text = '来自系统剪切板的文本';
    final service = ClipboardService(
      nodes,
      platformBridge: _FakeBridge(available: false),
      systemTextReader: () async => text,
      realtimeSupportedOverride: true,
    );
    nodes.localNodeAuthCode.value = 'test-secret';
    await service.init();

    await service.syncCurrentClipboard();
    expect(nodes.calls.last.action, 'clipboard_push');

    text = '';
    await expectLater(
      service.syncCurrentClipboard(),
      throwsA(
        isA<ClipboardException>().having(
          (e) => e.message,
          'message',
          contains('没有可同步的文本'),
        ),
      ),
    );
  });

  test('解密内容写入系统剪切板：文本走 Flutter Clipboard，图片走原生桥', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          calls.add(call);
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final bridge = _FakeBridge();
    final service = ClipboardService(
      _FakeNodes(),
      platformBridge: bridge,
      realtimeSupportedOverride: true,
    );
    await service.init();

    await service.writeDecryptedToSystemClipboard(
      const ClipboardDecryptedContent(kind: 'text', text: '复制明文'),
    );
    expect(
      calls.any(
        (call) =>
            call.method == 'Clipboard.setData' &&
            (call.arguments as Map)['text'] == '复制明文',
      ),
      isTrue,
    );

    await service.writeDecryptedToSystemClipboard(
      ClipboardDecryptedContent(
        kind: 'image',
        bytes: Uint8List.fromList(<int>[9, 8, 7]),
      ),
    );
    expect(bridge.writtenImages, hasLength(1));
    expect(bridge.writtenImages.single, <int>[9, 8, 7]);

    final unavailable = ClipboardService(
      _FakeNodes(),
      platformBridge: _FakeBridge(available: false),
      realtimeSupportedOverride: true,
    );
    await unavailable.init();
    await expectLater(
      unavailable.writeDecryptedToSystemClipboard(
        ClipboardDecryptedContent(
          kind: 'image',
          bytes: Uint8List.fromList(<int>[1]),
        ),
      ),
      throwsA(
        isA<ClipboardException>().having(
          (e) => e.kind,
          'kind',
          ClipboardErrorKind.unsupported,
        ),
      ),
    );
  });
}
