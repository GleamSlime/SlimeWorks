import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/pages/music_player/components/player_tool_sheets.dart';
import 'package:slime_works/view_models/music_player_viewmodel.dart';

class _FakeSpeedViewModel extends MusicPlayerViewModel {
  final List<double> rateCalls = <double>[];

  @override
  Future<void> applyRateToPlayer(double rate) async {
    rateCalls.add(rate);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('播放倍速持久化并在初始化时恢复', () async {
    final vm = _FakeSpeedViewModel();
    expect(vm.playbackRate.value, 1.0);
    await vm.setPlaybackRate(1.5);
    expect(vm.playbackRate.value, 1.5);
    expect(vm.rateCalls.last, 1.5);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble('music_player_playback_rate'), 1.5);

    final reopened = _FakeSpeedViewModel();
    await reopened.initPlaybackRate();
    expect(reopened.playbackRate.value, 1.5);

    await vm.setPlaybackRate(99);
    expect(vm.playbackRate.value, 4.0);
  });

  testWidgets('倍速面板列出预设档位并应用到播放器', (tester) async {
    final vm = _FakeSpeedViewModel();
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
                  onPressed: () => showPlaybackSpeedSheet(ctx, vm),
                  child: const Text('打开倍速'),
                ),
              ),
            ),
          );
        },
      ),
    );
    await tester.tap(find.text('打开倍速'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('music_speed_sheet')), findsOneWidget);
    for (final rate in musicPlaybackRates) {
      expect(find.byKey(ValueKey('music_speed_option_$rate')), findsOneWidget);
    }
    expect(find.text('1.0x'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('music_speed_option_1.5')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(vm.playbackRate.value, 1.5);
    expect(vm.rateCalls.last, 1.5);
    expect(find.byKey(const ValueKey('music_speed_sheet')), findsNothing);
  });
}
