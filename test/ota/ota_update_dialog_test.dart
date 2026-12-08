import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/services/ota_update_service.dart';
import 'package:slime_works/core/widgets/ota_update_dialog.dart';

Future<void> pumpDialog(WidgetTester tester, FakeOtaService service) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ScreenMetricsScope(
      designSize: const Size(390, 844),
      builder: (context, _) {
        AppTheme.resetMetrics();
        return MaterialApp(
          theme: AppTheme.buildCustomLight(AppTheme.kFollowThemeAccent, 1),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showOtaUpdateDialog(context, service),
              child: const Text('open'),
            ),
          ),
        );
      },
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('稍后关闭弹窗且不下载', (tester) async {
    final service = FakeOtaService();
    service.preparePatch();
    await pumpDialog(tester, service);

    expect(find.text('发现可热修复补丁'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();

    expect(service.applyCalls, 0);
    expect(find.text('发现可热修复补丁'), findsNothing);
  });

  testWidgets('确认后下载，成功提示下次冷启动', (tester) async {
    final service = FakeOtaService();
    service.preparePatch();
    await pumpDialog(tester, service);

    await tester.tap(find.text('下载并安装'));
    await tester.pumpAndSettle();

    expect(service.applyCalls, 1);
    expect(find.text('补丁已安装'), findsOneWidget);
    expect(find.textContaining('下次完全关闭并重新打开'), findsOneWidget);
  });

  testWidgets('失败后显示重试按钮', (tester) async {
    final service = FakeOtaService(fail: true);
    service.preparePatch();
    await pumpDialog(tester, service);
    await tester.tap(find.text('下载并安装'));
    await tester.pumpAndSettle();

    expect(find.text('下载失败，请检查网络后重试'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });
}

class FakeOtaService implements OtaUpdateService {
  FakeOtaService({this.fail = false});

  bool fail;
  int applyCalls = 0;
  @override
  final ValueNotifier<OtaPatchState> state = ValueNotifier(
    OtaPatchState.available,
  );
  @override
  final ValueNotifier<String?> errorMessage = ValueNotifier(null);
  @override
  final ValueNotifier<double?> downloadFraction = ValueNotifier(null);
  @override
  final ValueNotifier<String?> patchVersion = ValueNotifier('42');

  void preparePatch() {
    state.value = OtaPatchState.available;
  }

  @override
  Future<void> dismissUpdate() async {}

  @override
  Future<OtaApplyResult> downloadAndInstall() async {
    applyCalls++;
    if (fail) {
      errorMessage.value = '下载失败，请检查网络后重试';
      state.value = OtaPatchState.error;
      return const OtaApplyResult.failure(OtaFailure.network);
    }
    state.value = OtaPatchState.readyForRestart;
    return const OtaApplyResult.success();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
