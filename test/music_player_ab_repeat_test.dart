import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/pages/music_player/components/player_tool_sheets.dart';
import 'package:slime_works/view_models/music_player_viewmodel.dart';

class _FakeABViewModel extends MusicPlayerViewModel {
  final List<int> seeks = <int>[];

  @override
  void seekToForABRepeat(int positionMs) {
    seeks.add(positionMs);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('A-B 目标计算仅在到达 B 且区间有效时返回 A', () {
    expect(
      abRepeatSeekTarget(startMs: 1000, endMs: 3000, positionMs: 2999),
      isNull,
    );
    expect(
      abRepeatSeekTarget(startMs: 1000, endMs: 3000, positionMs: 3000),
      1000,
    );
    expect(
      abRepeatSeekTarget(startMs: 3000, endMs: 1000, positionMs: 4000),
      isNull,
    );
    expect(abRepeatSeekTarget(startMs: null, endMs: 3000, positionMs: 4000), isNull);
  });

  test('设置 A/B 点并在位置到 B 时防抖跳回 A，清除后不再跳转', () {
    final vm = _FakeABViewModel();
    expect(vm.abRepeatActive, isFalse);
    expect(vm.setABRepeatEnd(2000), isFalse);

    expect(vm.setABRepeatStart(1000), isTrue);
    expect(vm.abRepeatActive, isFalse);
    expect(vm.setABRepeatEnd(500), isFalse);
    expect(vm.setABRepeatEnd(2000), isTrue);
    expect(vm.setABRepeatEnd(3000), isTrue);
    expect(vm.abRepeatActive, isTrue);

    vm.handlePlayerPosition(500);
    expect(vm.seeks, isEmpty);
    vm.currentPositionMs.value = 3100;
    vm.handlePlayerPosition(3100);
    expect(vm.seeks, [1000]);
    // 500ms 内重复位置事件被防抖丢弃
    vm.handlePlayerPosition(3200);
    expect(vm.seeks, [1000]);

    // 重新设置更早的 A 点会清除旧 B 点
    vm.setABRepeatStart(3500);
    expect(vm.abRepeatStartMs.value, 3500);
    expect(vm.abRepeatEndMs.value, isNull);
    expect(vm.abRepeatActive, isFalse);

    vm.setABRepeatStart(500);
    vm.setABRepeatEnd(1500);
    vm.clearABRepeat();
    expect(vm.abRepeatStartMs.value, isNull);
    expect(vm.abRepeatEndMs.value, isNull);
    expect(vm.abRepeatActive, isFalse);
  });

  testWidgets('A-B 面板可设 A/B 点并清除', (tester) async {
    final vm = _FakeABViewModel();
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(390, 844),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showABRepeatSheet(ctx, vm),
                  child: const Text('打开复读'),
                ),
              ),
            ),
          );
        },
      ),
    );
    await tester.tap(find.text('打开复读'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('music_ab_sheet')), findsOneWidget);

    vm.currentPositionMs.value = 1000;
    await tester.tap(find.byKey(const ValueKey('music_ab_set_start')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(vm.abRepeatStartMs.value, 1000);

    await tester.tap(find.text('打开复读'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    vm.currentPositionMs.value = 3000;
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('music_ab_set_end')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(vm.abRepeatEndMs.value, 3000);
    expect(vm.abRepeatActive, isTrue);

    await tester.tap(find.text('打开复读'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('music_ab_clear')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(vm.abRepeatActive, isFalse);
  });
}
