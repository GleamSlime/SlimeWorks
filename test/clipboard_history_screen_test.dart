import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/provider/screen_provider_impl.dart';
import 'package:slime_works/core/services/clipboard_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/pages/clipboard/clipboard_history_screen.dart';

class _StubNodes extends NodeSettingsService {}

/// 可控的剪切板服务替身：不发起网络，只验证页面行为与错误展示。
class _FakeClipboardService extends ClipboardService {
  _FakeClipboardService() : super(_StubNodes());

  List<ClipboardEntry> entries = <ClipboardEntry>[];
  ClipboardConfig config = const ClipboardConfig(
    maxItems: 100,
    retentionDays: 7,
  );
  ClipboardException? listError;
  ClipboardException? configError;
  final Set<String> failingPreviewIds = <String>{};
  final List<String> calls = <String>[];
  final List<ClipboardDecryptedContent> copied = <ClipboardDecryptedContent>[];
  ClipboardPushResult? syncResult;
  ClipboardException? syncError;

  @override
  Future<ClipboardListResult> listEntries({
    int pageLimit = ClipboardService.defaultPageLimit,
    bool includeDeleted = true,
  }) async {
    calls.add('list');
    final error = listError;
    if (error != null) throw error;
    return ClipboardListResult(
      entries: includeDeleted
          ? List<ClipboardEntry>.of(entries)
          : entries.where((entry) => !entry.deleted).toList(),
      cursor: 12,
      pagesLoaded: 1,
    );
  }

  @override
  Future<ClipboardConfig> fetchConfig() async {
    final error = configError;
    if (error != null) throw error;
    return config;
  }

  @override
  Future<ClipboardDecryptedContent> decryptEntry(ClipboardEntry entry) async {
    calls.add('decrypt:${entry.itemId}');
    if (entry.deleted) {
      throw const ClipboardException(
        '该条目已删除（仅保留同步墓碑），无法解密',
        kind: ClipboardErrorKind.deleted,
      );
    }
    if (failingPreviewIds.contains(entry.itemId)) {
      throw const ClipboardException(
        '剪切板条目解密失败：密钥不匹配或密文损坏',
        kind: ClipboardErrorKind.decryptFailed,
      );
    }
    if (entry.isImage) {
      return ClipboardDecryptedContent(
        kind: 'image',
        bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
      );
    }
    return ClipboardDecryptedContent(
      kind: 'text',
      text: '解密后的文本：${entry.itemId}',
    );
  }

  @override
  Future<void> writeDecryptedToSystemClipboard(
    ClipboardDecryptedContent content, {
    String mime = '',
  }) async {
    calls.add('copy:${content.kind}');
    copied.add(content);
  }

  @override
  Future<ClipboardPushResult> syncCurrentClipboard() async {
    calls.add('syncCurrent');
    final error = syncError;
    if (error != null) throw error;
    final result =
        syncResult ??
        const ClipboardPushResult(
          accepted: true,
          duplicate: false,
          cursor: 20,
          itemId: 'synced-item',
        );
    if (result.accepted) {
      entries = <ClipboardEntry>[
        ...entries,
        _entry(
          id: result.itemId,
          kind: 'text',
          mime: 'text/plain; charset=utf-8',
          size: 8,
          device: 'dev-local',
        ),
      ];
    }
    return result;
  }

  @override
  Future<bool> deleteEntry(String itemId) async {
    calls.add('delete:$itemId');
    entries = entries
        .map((entry) => entry.itemId == itemId ? _tombstone(entry) : entry)
        .toList();
    return true;
  }

  @override
  Future<int> clearAll() async {
    calls.add('clear');
    final cleared = entries.where((entry) => !entry.deleted).length;
    entries = entries.map(_tombstone).toList();
    return cleared;
  }

  static ClipboardEntry _tombstone(ClipboardEntry entry) => ClipboardEntry(
    itemId: entry.itemId,
    kind: entry.kind,
    mime: entry.mime,
    size: entry.size,
    sha256: entry.sha256,
    nonce: entry.nonce,
    createdAt: entry.createdAt,
    deviceId: entry.deviceId,
    deleted: true,
  );
}

ClipboardEntry _entry({
  required String id,
  required String kind,
  required String mime,
  required int size,
  required String device,
  bool deleted = false,
}) {
  final ts = DateTime(2026, 12, 31, 10, 30).millisecondsSinceEpoch ~/ 1000;
  return ClipboardEntry(
    itemId: id,
    kind: kind,
    mime: mime,
    size: size,
    sha256: 'ab' * 32,
    nonce: base64Encode(List<int>.generate(12, (i) => i)),
    createdAt: ts,
    deviceId: device,
    deleted: deleted,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    dotenv.loadFromString(
      envString: 'APP_SIZE_WIDTH=1440\nAPP_SIZE_HEIGHT=900',
    );
    if (!GetIt.instance.isRegistered<DesktopScreenProvider>()) {
      GetIt.instance.registerSingleton<DesktopScreenProvider>(
        DesktopScreenProviderImpl(),
      );
    }
  });

  tearDown(() async {
    Get.reset();
    await GetIt.instance.reset();
  });

  Future<void> pumpScreen(
    WidgetTester tester,
    _FakeClipboardService service, {
    Size size = const Size(900, 1000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(900, 1000),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.lightTheme,
            home: ClipboardHistoryScreen(service: service),
          );
        },
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapConfirm(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('app-dialog-confirm')));
    await tester.pumpAndSettle();
  }

  testWidgets('历史列表展示元数据与墓碑，内联解密预览只在内存展示并可收起', (tester) async {
    final service = _FakeClipboardService()
      ..entries = [
        _entry(
          id: 'item-text',
          kind: 'text',
          mime: 'text/plain; charset=utf-8',
          size: 18,
          device: 'dev-iphone',
        ),
        _entry(
          id: 'item-image',
          kind: 'image',
          mime: 'image/png',
          size: 2048,
          device: 'dev-windows',
        ),
        _entry(
          id: 'item-deleted',
          kind: 'text',
          mime: 'text/plain; charset=utf-8',
          size: 9,
          device: 'dev-old',
          deleted: true,
        ),
      ];
    await pumpScreen(tester, service);
    expect(tester.takeException(), isNull);

    // 页面标题与概览
    // 宽屏下标题与返回按钮由 ScreenChrome 登记到全局顶栏渲染。
    final chrome = GetIt.instance<DesktopScreenProvider>().screenChrome.value;
    expect(chrome.data.title, '剪切板历史');
    expect(chrome.data.leading, isNotNull);
    expect(find.text('同步概览'), findsOneWidget);
    expect(find.textContaining('可用 2 条'), findsOneWidget);
    expect(find.textContaining('已删除墓碑 1 条'), findsOneWidget);
    expect(find.textContaining('保留策略：最近 100 条 / 7 天'), findsOneWidget);

    // 三条元数据（含墓碑标记、来源设备、大小）
    expect(
      find.byKey(const ValueKey('clipboard-entry-item-text')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('clipboard-entry-item-image')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('clipboard-entry-item-deleted')),
      findsOneWidget,
    );
    expect(find.text('文本'), findsNWidgets(2));
    expect(find.text('图片'), findsOneWidget);
    expect(find.text('已删除（墓碑）'), findsOneWidget);
    expect(find.textContaining('来源设备：dev-iphone'), findsOneWidget);
    expect(find.textContaining('来源设备：dev-windows'), findsOneWidget);
    expect(find.textContaining('来源设备：dev-old'), findsOneWidget);
    expect(find.text('2.0 KB'), findsOneWidget);
    // 只有未删除条目有「解密预览」与「删除」操作；墓碑条目只展示说明文字
    expect(find.text('解密预览'), findsNWidgets(2));
    expect(find.textContaining('条目已删除，仅保留同步墓碑'), findsOneWidget);

    // 点击第一条的「解密预览」→ 内联展示明文
    await tester.tap(find.text('解密预览').first);
    await tester.pumpAndSettle();
    expect(service.calls, contains('decrypt:item-text'));
    expect(service.calls, isNot(contains('decrypt:item-deleted')));
    expect(
      find.byKey(const ValueKey('clipboard-preview-text-item-text')),
      findsOneWidget,
    );
    expect(find.text('解密后的文本：item-text'), findsOneWidget);
    expect(find.textContaining('仅内存展示'), findsOneWidget);
    expect(find.text('收起预览'), findsOneWidget);

    // 再次点击收起预览，内存明文被清掉
    await tester.tap(find.text('收起预览'));
    await tester.pumpAndSettle();
    expect(find.text('解密后的文本：item-text'), findsNothing);
    expect(find.text('解密预览'), findsNWidgets(2));
  });

  testWidgets('解密失败（密钥不匹配或密文损坏）在条目内联明确展示', (tester) async {
    final service = _FakeClipboardService()
      ..entries = [
        _entry(
          id: 'item-bad',
          kind: 'text',
          mime: 'text/plain; charset=utf-8',
          size: 18,
          device: 'dev-iphone',
        ),
      ]
      ..failingPreviewIds.add('item-bad');
    await pumpScreen(tester, service);

    await tester.tap(find.text('解密预览'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('clipboard-preview-error-item-bad')),
      findsOneWidget,
    );
    expect(find.textContaining('密钥不匹配或密文损坏'), findsOneWidget);
    // 失败后不显示明文预览，且仍可再次收起错误
    expect(
      find.byKey(const ValueKey('clipboard-preview-text-item-bad')),
      findsNothing,
    );
  });

  testWidgets('删除单条与清空历史都要确认弹窗，确认后刷新列表并保留墓碑', (tester) async {
    final service = _FakeClipboardService()
      ..entries = [
        _entry(
          id: 'item-text',
          kind: 'text',
          mime: 'text/plain; charset=utf-8',
          size: 18,
          device: 'dev-iphone',
        ),
        _entry(
          id: 'item-image',
          kind: 'image',
          mime: 'image/png',
          size: 2048,
          device: 'dev-windows',
        ),
      ];
    await pumpScreen(tester, service);
    expect(find.text('已删除（墓碑）'), findsNothing);

    // 删除单条：弹窗取消不生效
    await tester.tap(find.text('删除').first);
    await tester.pumpAndSettle();
    expect(find.text('删除剪切板条目'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(service.calls.where((c) => c.startsWith('delete:')), isEmpty);

    // 删除单条：确认后调用节点并保留墓碑
    await tester.tap(find.text('删除').first);
    await tester.pumpAndSettle();
    await tapConfirm(tester);
    expect(service.calls, contains('delete:item-text'));
    expect(find.text('已删除（墓碑）'), findsOneWidget);
    // 墓碑条目不再提供解密入口，剩余 1 条可解密
    expect(find.text('解密预览'), findsOneWidget);

    // 清空历史：确认后调用节点
    await tester.tap(find.text('清空历史'));
    await tester.pumpAndSettle();
    expect(find.text('清空剪切板历史'), findsOneWidget);
    await tapConfirm(tester);
    expect(service.calls, contains('clear'));
    expect(find.text('已删除（墓碑）'), findsNWidgets(2));
    expect(find.text('解密预览'), findsNothing);
  });

  testWidgets('节点不可达 / 旧节点不支持时显示明确错误与重试入口，可恢复列表', (tester) async {
    final service = _FakeClipboardService()
      ..listError = const ClipboardException(
        '节点不可达，请检查节点是否运行或网络连接',
        kind: ClipboardErrorKind.unreachable,
      );
    await pumpScreen(tester, service);

    expect(find.text('剪切板历史加载失败'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('clipboard-history-error')),
      findsOneWidget,
    );
    expect(find.textContaining('节点不可达'), findsOneWidget);

    // 网络恢复后点击「重试」拉取到列表
    service
      ..listError = null
      ..entries = [
        _entry(
          id: 'item-after-retry',
          kind: 'text',
          mime: 'text/plain; charset=utf-8',
          size: 10,
          device: 'dev-iphone',
        ),
      ];
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('剪切板历史加载失败'), findsNothing);
    expect(
      find.byKey(const ValueKey('clipboard-entry-item-after-retry')),
      findsOneWidget,
    );

    // 旧节点不支持：错误信息如实展示，不伪造数据
    service
      ..entries = []
      ..listError = const ClipboardException(
        '节点版本不支持剪切板同步，请升级节点',
        kind: ClipboardErrorKind.unsupported,
      );
    await tester.tap(find.text('刷新'));
    await tester.pumpAndSettle();
    expect(find.textContaining('节点版本不支持剪切板同步，请升级节点'), findsOneWidget);
  });

  testWidgets('移动端窄屏（375px）单列展示无布局溢出', (tester) async {
    final service = _FakeClipboardService()
      ..entries = [
        _entry(
          id: 'item-mobile',
          kind: 'text',
          mime: 'text/plain; charset=utf-8',
          size: 18,
          device: 'dev-iphone',
        ),
      ];
    await pumpScreen(tester, service, size: const Size(375, 815));
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('clipboard-entry-item-mobile')),
      findsOneWidget,
    );
    expect(find.text('解密预览'), findsOneWidget);
  });

  testWidgets('历史条目可复制到系统剪切板，预览解密后复用内存内容', (tester) async {
    final service = _FakeClipboardService()
      ..entries = [
        _entry(
          id: 'item-copy',
          kind: 'text',
          mime: 'text/plain; charset=utf-8',
          size: 8,
          device: 'dev-iphone',
        ),
      ];
    await pumpScreen(tester, service);
    await tester.ensureVisible(find.text('复制'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('复制'));
    await tester.pumpAndSettle();
    expect(service.calls.where((c) => c == 'copy:text'), hasLength(1));
    expect(service.copied.single.text, '解密后的文本：item-copy');
    expect(find.text('解密后的文本：item-copy'), findsOneWidget);
  });

  testWidgets('同步当前剪切板成功刷新列表，重复时提示去重，失败展示错误', (tester) async {
    final service = _FakeClipboardService();
    await pumpScreen(tester, service);
    await tester.ensureVisible(find.text('同步当前剪切板'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('同步当前剪切板'));
    await tester.pumpAndSettle();
    expect(service.calls, contains('syncCurrent'));
    expect(find.textContaining('可用 1 条'), findsOneWidget);

    service.syncResult = const ClipboardPushResult(
      accepted: false,
      duplicate: true,
      cursor: 21,
      itemId: 'same',
    );
    await tester.ensureVisible(find.text('同步当前剪切板'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('同步当前剪切板'));
    await tester.pumpAndSettle();
    expect(service.calls.where((c) => c == 'syncCurrent'), hasLength(2));
    expect(find.textContaining('可用 1 条'), findsOneWidget);

    service.syncError = const ClipboardException(
      '系统剪切板没有可同步的文本',
      kind: ClipboardErrorKind.invalidInput,
    );
    await tester.ensureVisible(find.text('同步当前剪切板'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('同步当前剪切板'));
    await tester.pumpAndSettle();
    expect(service.calls.where((c) => c == 'syncCurrent'), hasLength(3));
  });
}
