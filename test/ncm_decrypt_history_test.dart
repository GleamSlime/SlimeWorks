import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/ncm_decrypt_history.dart';
import 'package:slime_works/core/services/ncm_decrypt_service.dart';
import 'package:slime_works/pages/ncm_decrypt/components/ncm_history_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('历史存储序列化、截断上限与损坏数据容错', () async {
    final base = DateTime(2026, 12, 18, 10);
    final entries = <NcmDecryptHistoryEntry>[
      for (var i = 0; i < NcmDecryptHistoryStore.limit + 3; i++)
        NcmDecryptHistoryEntry(
          completedAt: base.add(Duration(minutes: i)),
          totalFiles: 10 + i,
          successCount: 9 + i,
          failedCount: 1,
          elapsedSeconds: 1.5 + i,
        ),
    ];
    await NcmDecryptHistoryStore.save(entries);
    final loaded = await NcmDecryptHistoryStore.load();
    expect(loaded.length, NcmDecryptHistoryStore.limit);
    expect(loaded.first.totalFiles, 10);
    expect(loaded.last.totalFiles, 10 + NcmDecryptHistoryStore.limit - 1);

    final prepended = NcmDecryptHistoryStore.prepend(
      loaded,
      NcmDecryptHistoryEntry(
        completedAt: base,
        totalFiles: 99,
        successCount: 99,
      ),
    );
    expect(prepended.length, NcmDecryptHistoryStore.limit);
    expect(prepended.first.totalFiles, 99);

    await NcmDecryptHistoryStore.clear();
    expect(await NcmDecryptHistoryStore.load(), isEmpty);
  });

  test('损坏的 JSON 返回空历史', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      NcmDecryptHistoryStore.prefsKey: 'not-json{',
    });
    expect(await NcmDecryptHistoryStore.load(), isEmpty);
  });

  test('服务加载、记录并清空历史', () async {
    final seeded = NcmDecryptHistoryEntry(
      completedAt: DateTime(2026, 12, 17, 9),
      totalFiles: 3,
      successCount: 2,
      failedCount: 1,
      elapsedSeconds: 4,
    );
    await NcmDecryptHistoryStore.save([seeded]);

    final service = NcmDecryptService();
    await service.historyReady;
    expect(service.history.length, 1);
    expect(service.history.first.totalFiles, 3);

    await service.recordHistory(
      const NcmDecryptResultInfo(
        success: true,
        totalFiles: 5,
        successCount: 5,
        elapsedSeconds: 2.5,
      ),
      completedAt: DateTime(2026, 12, 18, 11),
    );
    expect(service.history.length, 2);
    expect(service.history.first.totalFiles, 5);
    expect(service.history.first.completedAt, DateTime(2026, 12, 18, 11));

    final persisted = await NcmDecryptHistoryStore.load();
    expect(persisted.length, 2);
    expect(persisted.first.successCount, 5);

    await service.clearHistory();
    expect(service.history, isEmpty);
    expect(await NcmDecryptHistoryStore.load(), isEmpty);
  });

  testWidgets('历史卡片展示时间/数量/耗时并支持清空', (tester) async {
    var cleared = false;
    final entries = [
      NcmDecryptHistoryEntry(
        completedAt: DateTime(2026, 12, 18, 8, 5, 9),
        totalFiles: 4,
        successCount: 3,
        failedCount: 1,
        elapsedSeconds: 2.5,
      ),
      NcmDecryptHistoryEntry(
        completedAt: DateTime(2026, 12, 17, 20, 30),
        totalFiles: 2,
        successCount: 2,
        failedCount: 0,
        elapsedSeconds: 65,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NcmHistoryCard(
            entries: entries,
            formatDuration: (s) => '${s.toStringAsFixed(1)} 秒',
            onClear: () => cleared = true,
          ),
        ),
      ),
    );

    expect(find.text('解密历史'), findsOneWidget);
    expect(find.text('2026-12-18 08:05:09'), findsOneWidget);
    expect(find.text('共 4 个 · 成功 3 · 失败 1 · 耗时 2.5 秒'), findsOneWidget);
    expect(find.text('共 2 个 · 成功 2 · 失败 0 · 耗时 65.0 秒'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ncm_history_clear')));
    expect(cleared, isTrue);
  });
}
