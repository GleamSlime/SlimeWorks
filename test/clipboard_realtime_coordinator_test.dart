import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/clipboard_platform_bridge.dart';
import 'package:slime_works/core/services/clipboard_realtime_coordinator.dart';
import 'package:slime_works/core/services/clipboard_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';

class _FakeBridge implements ClipboardPlatformBridge {
  _FakeBridge({this.available = true});

  bool available;
  int changeCount = 0;
  ClipboardPlatformChange? pending;
  final List<String> writtenTexts = <String>[];
  final List<Uint8List> writtenImages = <Uint8List>[];
  int probeCalls = 0;

  void publish(ClipboardPlatformChange change) {
    changeCount = change.changeCount;
    pending = change;
  }

  @override
  Future<bool> probe() async {
    probeCalls++;
    return available;
  }

  @override
  Future<ClipboardPlatformChange> readChange(int sinceChangeCount) async {
    final change = pending;
    if (change != null && change.changeCount > sinceChangeCount) {
      return change;
    }
    return ClipboardPlatformChange(changeCount: changeCount);
  }

  @override
  Future<int?> writeText(String text) async {
    writtenTexts.add(text);
    changeCount++;
    pending = null;
    return changeCount;
  }

  @override
  Future<int?> writeImage(Uint8List bytes, {String mime = 'image/png'}) async {
    writtenImages.add(Uint8List.fromList(bytes));
    changeCount++;
    pending = null;
    return changeCount;
  }

  @override
  Future<bool> writeRichText(String text, String html) async => false;
}

class _StubNodes extends NodeSettingsService {}

class _FakeClipboardService extends ClipboardService {
  _FakeClipboardService() : super(_StubNodes());

  List<ClipboardEntry> entries = <ClipboardEntry>[];
  final Map<String, ClipboardDecryptedContent> decrypted =
      <String, ClipboardDecryptedContent>{};
  final List<({String kind, List<int> bytes, String mime})> pushes =
      <({String kind, List<int> bytes, String mime})>[];
  bool failPushes = false;

  @override
  bool get hasKey => true;

  @override
  String? get currentAuthCode => 'test-secret';

  @override
  Future<String> currentDeviceId() async => 'dev-local';

  @override
  Future<ClipboardListResult> listEntries({
    int pageLimit = ClipboardService.defaultPageLimit,
    bool includeDeleted = true,
  }) async {
    return ClipboardListResult(
      entries: List<ClipboardEntry>.of(entries),
      cursor: 1,
      pagesLoaded: 1,
    );
  }

  @override
  Future<ClipboardPushResult> pushContent({
    required List<int> bytes,
    required String kind,
    required String mime,
  }) async {
    if (failPushes) {
      throw const ClipboardException(
        '节点不可达',
        kind: ClipboardErrorKind.unreachable,
      );
    }
    pushes.add((kind: kind, bytes: List<int>.of(bytes), mime: mime));
    return const ClipboardPushResult(
      accepted: true,
      duplicate: false,
      cursor: 1,
      itemId: 'local-item',
    );
  }

  @override
  Future<ClipboardDecryptedContent> decryptEntry(ClipboardEntry entry) async {
    final value = decrypted[entry.itemId];
    if (value == null) {
      throw const ClipboardException(
        '缺少测试解密内容',
        kind: ClipboardErrorKind.decryptFailed,
      );
    }
    return value;
  }
}

ClipboardEntry _entry({
  required String id,
  required String device,
  bool deleted = false,
}) {
  return ClipboardEntry(
    itemId: id,
    kind: 'text',
    mime: 'text/plain; charset=utf-8',
    size: 4,
    sha256: 'a' * 64,
    nonce: base64Encode(List<int>.filled(12, 1)),
    createdAt: 1700000000,
    deviceId: device,
    deleted: deleted,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('原生桥不可用时 start 不启动定时器并给出明确提示', () async {
    final service = _FakeClipboardService();
    await service.init();
    final bridge = _FakeBridge(available: false);
    final coordinator = ClipboardRealtimeCoordinator(
      service: service,
      bridge: bridge,
    );
    await coordinator.start();
    expect(bridge.probeCalls, 1);
    expect(coordinator.isRunning, isFalse);
    expect(service.realtimeBridgeAvailable.value, isFalse);
    expect(service.realtimeNotice.value, contains('原生桥'));
    coordinator.stop();
  });

  test('首轮只登记基线不写入历史，新远端条目解密后写入系统剪切板且不回环', () async {
    final service = _FakeClipboardService();
    await service.init();
    await service.setRealtimeEnabled(true);
    service.entries = <ClipboardEntry>[
      _entry(id: 'old-phone', device: 'dev-phone'),
    ];
    service.decrypted['old-phone'] = const ClipboardDecryptedContent(
      kind: 'text',
      text: '旧历史',
    );
    final bridge = _FakeBridge();
    final coordinator = ClipboardRealtimeCoordinator(
      service: service,
      bridge: bridge,
    );

    await coordinator.processOnce();
    expect(bridge.writtenTexts, isEmpty, reason: '启动前历史不得灌入系统剪切板');

    service.entries = <ClipboardEntry>[
      ...service.entries,
      _entry(id: 'new-phone', device: 'dev-phone'),
    ];
    service.decrypted['new-phone'] = const ClipboardDecryptedContent(
      kind: 'text',
      text: '来自手机的新文本',
    );
    await coordinator.processOnce();
    expect(bridge.writtenTexts, <String>['来自手机的新文本']);
    expect(service.pushes, isEmpty, reason: '写入系统剪切板产生的变化不得回传');

    // 再次轮询：同一 changeCount 不重复采集，也不重复写系统剪切板。
    await coordinator.processOnce();
    expect(bridge.writtenTexts, <String>['来自手机的新文本']);
    expect(service.pushes, isEmpty);
  });

  test('敏感标记与超限内容不采集，普通本地文本只上传一次', () async {
    final service = _FakeClipboardService();
    await service.init();
    await service.setRealtimeEnabled(true);
    final bridge = _FakeBridge();
    final coordinator = ClipboardRealtimeCoordinator(
      service: service,
      bridge: bridge,
    );
    await coordinator.processOnce(); // 基线

    bridge.publish(
      const ClipboardPlatformChange(changeCount: 5, concealed: true),
    );
    await coordinator.processOnce();
    expect(service.pushes, isEmpty);

    bridge.publish(
      const ClipboardPlatformChange(
        changeCount: 6,
        kind: 'text',
        text: '超出限制',
        tooLarge: true,
      ),
    );
    await coordinator.processOnce();
    expect(service.pushes, isEmpty);

    bridge.publish(
      const ClipboardPlatformChange(
        changeCount: 7,
        kind: 'text',
        text: '本地复制的文本',
        mime: 'text/plain; charset=utf-8',
      ),
    );
    await coordinator.processOnce();
    expect(service.pushes, hasLength(1));
    expect(service.pushes.first.kind, 'text');
    expect(utf8.decode(service.pushes.first.bytes), '本地复制的文本');

    await coordinator.processOnce();
    expect(service.pushes, hasLength(1), reason: '同一变化不重复上传');
  });

  test('节点离线时本地变化进入内存队列，恢复后按顺序补传', () async {
    final service = _FakeClipboardService();
    await service.init();
    await service.setRealtimeEnabled(true);
    final bridge = _FakeBridge();
    final coordinator = ClipboardRealtimeCoordinator(
      service: service,
      bridge: bridge,
    );
    await coordinator.processOnce(); // 基线

    service.failPushes = true;
    bridge.publish(
      const ClipboardPlatformChange(
        changeCount: 11,
        kind: 'text',
        text: '离线期间的文本',
        mime: 'text/plain; charset=utf-8',
      ),
    );
    await coordinator.processOnce();
    expect(service.pushes, isEmpty);
    expect(coordinator.pendingCount, 1);
    expect(service.realtimeNotice.value, contains('暂存'));

    service.failPushes = false;
    await coordinator.processOnce();
    expect(coordinator.pendingCount, 0);
    expect(service.pushes, hasLength(1));
    expect(utf8.decode(service.pushes.first.bytes), '离线期间的文本');
    expect(service.realtimeNotice.value, isNull);
  });

  test('离线期间多条变化按 FIFO 补传且队列有上限', () async {
    final service = _FakeClipboardService();
    await service.init();
    await service.setRealtimeEnabled(true);
    final bridge = _FakeBridge();
    final coordinator = ClipboardRealtimeCoordinator(
      service: service,
      bridge: bridge,
    );
    await coordinator.processOnce();
    service.failPushes = true;
    for (var i = 0; i < 25; i++) {
      bridge.publish(
        ClipboardPlatformChange(
          changeCount: 100 + i,
          kind: 'text',
          text: '文本$i',
          mime: 'text/plain; charset=utf-8',
        ),
      );
      await coordinator.processOnce();
    }
    expect(coordinator.pendingCount, 20);
    service.failPushes = false;
    await coordinator.processOnce();
    expect(coordinator.pendingCount, 0);
    expect(service.pushes, hasLength(20));
    expect(utf8.decode(service.pushes.first.bytes), '文本5');
    expect(utf8.decode(service.pushes.last.bytes), '文本24');
  });

  test('关闭实时开关或缺少密钥时不采集不上传', () async {
    final service = _FakeClipboardService();
    await service.init();
    final bridge = _FakeBridge();
    final coordinator = ClipboardRealtimeCoordinator(
      service: service,
      bridge: bridge,
    );
    bridge.publish(
      const ClipboardPlatformChange(changeCount: 3, kind: 'text', text: '不应上传'),
    );
    await coordinator.processOnce();
    expect(service.pushes, isEmpty);
  });
}
