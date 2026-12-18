import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/pages/music_player/components/player_tool_sheets.dart';
import 'package:slime_works/view_models/music_player_viewmodel.dart';

class _FakeSleepViewModel extends MusicPlayerViewModel {
  int pauseCalls = 0;

  @override
  Future<void> pauseForSleepTimer() async {
    pauseCalls++;
    isPlaying.value = false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('睡眠定时器按秒倒计时，到点暂停并在关闭时停止', (tester) async {
    final vm = _FakeSleepViewModel();
    vm.isPlaying.value = true;
    vm.startSleepTimer(const Duration(seconds: 2));
    expect(vm.sleepTimerRemainingSeconds.value, 2);
    expect(vm.sleepTimerEndAt.value, isNotNull);

    await tester.pump(const Duration(seconds: 1));
    expect(vm.sleepTimerRemainingSeconds.value, 1);
    expect(vm.pauseCalls, 0);

    await tester.pump(const Duration(seconds: 1));
    expect(vm.pauseCalls, 1);
    expect(vm.sleepTimerRemainingSeconds.value, 0);
    expect(vm.sleepTimerEndAt.value, isNull);

    vm.startSleepTimer(const Duration(minutes: 15));
    expect(vm.sleepTimerRemainingSeconds.value, 900);
    vm.cancelSleepTimer();
    expect(vm.sleepTimerRemainingSeconds.value, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(vm.pauseCalls, 1);
  });

  testWidgets('睡眠定时器面板可设置与关闭预设时长', (tester) async {
    final vm = _FakeSleepViewModel();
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
                  onPressed: () => showSleepTimerSheet(ctx, vm),
                  child: const Text('打开定时'),
                ),
              ),
            ),
          );
        },
      ),
    );
    await tester.tap(find.text('打开定时'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('music_sleep_sheet')), findsOneWidget);
    for (final minutes in musicSleepTimerPresetMinutes) {
      expect(
        find.byKey(ValueKey('music_sleep_option_$minutes')),
        findsOneWidget,
      );
    }

    await tester.tap(find.byKey(const ValueKey('music_sleep_option_15')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(vm.sleepTimerRemainingSeconds.value, 900);
    vm.cancelSleepTimer();
  });
}
