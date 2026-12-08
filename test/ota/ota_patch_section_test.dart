import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/services/ota_update_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/about/widgets/ota_patch_section.dart';

Future<void> pumpSection(
  WidgetTester tester,
  FakeSectionService service, {
  Brightness brightness = Brightness.light,
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ScreenMetricsScope(
      designSize: const Size(390, 844),
      builder: (context, _) {
        AppTheme.resetMetrics();
        return MaterialApp(
          theme: brightness == Brightness.dark
              ? AppTheme.buildCustomDark(AppTheme.kFollowThemeAccent, 1)
              : AppTheme.buildCustomLight(AppTheme.kFollowThemeAccent, 1),
          home: Scaffold(
            body: SingleChildScrollView(
              child: OtaPatchSection(service: service),
            ),
          ),
        );
      },
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('检查失败且无待安装补丁时不显示下载按钮', (tester) async {
    final service = FakeSectionService(OtaPatchState.error)
      ..errorMessage.value = '暂时无法检查补丁，请稍后重试';
    await pumpSection(tester, service);

    expect(find.text('下载并安装'), findsNothing);
    expect(find.text('检查补丁'), findsOneWidget);
    expect(find.textContaining('暂时无法检查'), findsOneWidget);
  });

  testWidgets('有明确待安装补丁时显示下载按钮', (tester) async {
    final service = FakeSectionService(OtaPatchState.available);
    await pumpSection(tester, service);

    expect(find.text('下载并安装'), findsOneWidget);
    expect(find.textContaining('发现补丁'), findsOneWidget);
  });

  testWidgets('ready 状态可二次确认恢复完整应用', (tester) async {
    final service = FakeSectionService(OtaPatchState.readyForRestart);
    await pumpSection(tester, service);

    await tester.tap(find.text('恢复完整应用'));
    await tester.pumpAndSettle();
    expect(find.text('确认恢复'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(service.rollbackCalls, 0);

    await tester.tap(find.text('恢复完整应用'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认恢复'));
    await tester.pumpAndSettle();
    expect(service.rollbackCalls, 1);
  });

  testWidgets('unavailable 不渲染；暗色窄屏不溢出', (tester) async {
    final unavailable = FakeSectionService(OtaPatchState.unavailable);
    await pumpSection(tester, unavailable);
    expect(find.text('热修复补丁'), findsNothing);

    final service = FakeSectionService(OtaPatchState.available);
    await pumpSection(
      tester,
      service,
      brightness: Brightness.dark,
      size: const Size(320, 700),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('下载并安装'), findsOneWidget);
    expect(find.text('检查补丁'), findsOneWidget);
  });
}

class FakeSectionService implements OtaUpdateService {
  FakeSectionService(this.initialState);

  final OtaPatchState initialState;
  int rollbackCalls = 0;

  @override
  late final ValueNotifier<OtaPatchState> state = ValueNotifier(initialState);
  @override
  final ValueNotifier<String?> patchVersion = ValueNotifier('7');
  @override
  final ValueNotifier<double?> downloadFraction = ValueNotifier(0.4);
  @override
  final ValueNotifier<String?> errorMessage = ValueNotifier(null);
  @override
  final ValueNotifier<OtaBootDiagnostic?> bootDiagnostic = ValueNotifier(
    const OtaBootDiagnostic(status: OtaBootStatus.patched, patchVersion: '6'),
  );

  @override
  bool get hasPendingPatch => state.value == OtaPatchState.available;

  @override
  String diagnosticLabel(OtaBootStatus status, {String? patchVersion}) =>
      '上次冷启动已加载补丁';

  @override
  Future<OtaCheckOutcome> checkForUpdate() async => OtaCheckOutcome.upToDate;

  @override
  Future<OtaApplyResult> downloadAndInstall() async =>
      const OtaApplyResult.success();

  @override
  Future<void> rollback() async {
    rollbackCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
