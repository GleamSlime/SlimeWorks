import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/provider/screen_provider_impl.dart';
import 'package:slime_works/core/services/app_update_notes.dart';
import 'package:slime_works/core/services/app_update_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_update_dialog.dart';
import 'package:slime_works/core/widgets/app_update_notes.dart';
import 'package:slime_works/pages/about/about_page.dart';

AppUpdateInfo _release({
  required String version,
  required String buildNumber,
  int? buildCode,
  String body = '',
  String buildTime = '',
}) => AppUpdateInfo(
  version: version,
  buildNumber: buildNumber,
  title: 'SlimeWorks v$version',
  description: body,
  downloadUrl: 'https://example.com/slime.dmg',
  releaseUrl: 'https://example.com/release',
  remoteBuildCode: buildCode,
  hasDmg: true,
  hasWindowsInstaller: true,
  hasIpa: false,
  hasApk: false,
  buildTime: buildTime,
);

List<AppUpdateVersionNotes> _versions() {
  const body = '''
### 提交记录
- `1f3a745a` fix(library): 修复弹窗错位
- `2222222` feat: 新增版本聚合
- `3333333` remove: 删除旧入口
### 下载
- macOS: .dmg
''';
  return [
    AppUpdateVersionNotes(
      version: '1.2.0',
      buildNumber: '20261218.abc1234',
      buildTime: '2026-12-18 19:20 UTC+8',
      groups: groupUpdateChanges(parseUpdateChangeItems(body)),
    ),
    const AppUpdateVersionNotes(
      version: '1.1.0',
      buildNumber: '20261215.def5678',
      buildTime: '2026-12-15 08:00 UTC+8',
      groups: [],
    ),
  ];
}

List<String> _keysWithPrefix(WidgetTester tester, String prefix) {
  return tester
      .widgetList<Widget>(
        find.byWidgetPredicate((widget) {
          final key = widget.key;
          return key is ValueKey<String> && key.value.startsWith(prefix);
        }),
      )
      .map((widget) => (widget.key! as ValueKey<String>).value)
      .toList();
}

void main() {
  testWidgets('公共组件渲染版本标题、构建时间、分组小标题与缩进列表项', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AppUpdateNotes(versions: _versions()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('v1.2.0'), findsOneWidget);
    expect(find.text('v1.1.0'), findsOneWidget);
    expect(find.text('最新'), findsOneWidget);
    expect(find.text('构建时间：2026-12-18 19:20 UTC+8'), findsOneWidget);
    expect(find.text('构建时间：2026-12-15 08:00 UTC+8'), findsOneWidget);
    expect(find.text('修复'), findsOneWidget);
    expect(find.text('新增'), findsOneWidget);
    expect(find.text('移除'), findsOneWidget);
    expect(find.text('修复弹窗错位'), findsOneWidget);
    expect(find.text('新增版本聚合'), findsOneWidget);
    expect(find.text('删除旧入口'), findsOneWidget);
    expect(find.text('该版本暂无详细更新说明'), findsOneWidget);

    final itemKeys = _keysWithPrefix(tester, 'app-update-item-');
    expect(itemKeys, hasLength(3));
    final groupKeys = _keysWithPrefix(tester, 'app-update-group-');
    expect(groupKeys, hasLength(3));
    expect(
      _keysWithPrefix(tester, 'app-update-version-'),
      hasLength(2),
    );
  });

  testWidgets('空分组隐藏，单版本与空列表均正常展示', (tester) async {
    final single = AppUpdateVersionNotes(
      version: '1.2.0',
      buildNumber: '20261218.abc1234',
      buildTime: '2026-12-18 19:20 UTC+8',
      groups: const [
        AppUpdateChangeGroup(
          category: AppUpdateChangeCategory.fix,
          items: [
            AppUpdateChangeItem(
              category: AppUpdateChangeCategory.fix,
              text: '修复弹窗错位',
            ),
          ],
        ),
        AppUpdateChangeGroup(
          category: AppUpdateChangeCategory.feature,
          items: [],
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AppUpdateNotes(versions: [single]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('修复'), findsOneWidget);
    expect(find.text('新增'), findsNothing);
    expect(find.text('修复弹窗错位'), findsOneWidget);
    expect(find.text('最新'), findsOneWidget);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: AppUpdateNotes(versions: [])),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('暂无可展示的更新内容'), findsOneWidget);
  });

  testWidgets('多版本聚合按最新在前展示版本标题与各自构建时间', (tester) async {
    final notes = buildUpdateVersionNotes(
      latest: _release(
        version: '1.2.0',
        buildNumber: '20261218.3333333',
        buildCode: 703,
        buildTime: '2026-12-18 19:20 UTC+8',
        body: '- `abcdef1` fix: 修复最新问题',
      ),
      releases: [
        _release(
          version: '1.1.0',
          buildNumber: '20261215.2222222',
          buildCode: 701,
          buildTime: '2026-12-15 08:00 UTC+8',
          body: '- 优化旧版性能',
        ),
        _release(
          version: '1.0.0',
          buildNumber: '20261201.1111111',
          buildCode: 600,
        ),
      ],
      currentVersion: '1.0.0',
      currentBuildCode: 600,
      currentBuildNumber: '20261201.1111111',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: AppUpdateNotes(versions: notes)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('v1.2.0'), findsOneWidget);
    expect(find.text('v1.1.0'), findsOneWidget);
    expect(find.text('v1.0.0'), findsNothing);
    expect(find.text('构建时间：2026-12-18 19:20 UTC+8'), findsOneWidget);
    expect(find.text('构建时间：2026-12-15 08:00 UTC+8'), findsOneWidget);
    expect(find.text('修复最新问题'), findsOneWidget);
    expect(find.text('优化旧版性能'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('v1.2.0')).dy,
      lessThan(tester.getTopLeft(find.text('v1.1.0')).dy),
    );
  });

  testWidgets('窄容器下自适应宽度且组件内部不自带滚动', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: AppUpdateNotes(versions: _versions()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(AppUpdateNotes),
        matching: find.byType(Scrollable),
      ),
      findsNothing,
    );
    expect(find.text('修复弹窗错位'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('弹窗与关于页使用同一组件渲染一致的条目、分组与列表项', (tester) async {
    final versions = _versions();
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // 弹窗渲染。
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppUpdateDialog(
            currentVersion: '1.0.0',
            versions: versions,
            supportsAutoInstall: false,
            actionLabel: '前往下载页面',
            busy: false,
            installing: false,
            onDismiss: () {},
            onUpdate: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final dialogItemKeys = _keysWithPrefix(tester, 'app-update-item-');
    final dialogGroupKeys = _keysWithPrefix(tester, 'app-update-group-');
    expect(dialogItemKeys, hasLength(3));
    expect(dialogGroupKeys, hasLength(3));
    expect(find.text('修复弹窗错位'), findsOneWidget);
    expect(find.text('新增版本聚合'), findsOneWidget);
    expect(find.text('删除旧入口'), findsOneWidget);
    expect(find.text('修复'), findsOneWidget);

    // 先卸载弹窗，避免不同主题的 MaterialApp 在旧树上做样式过渡。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    // 关于页渲染：通过 GetIt 注入服务并写入同一份聚合结果。
    dotenv.loadFromString(envString: 'APP_SIZE_WIDTH=900\nAPP_SIZE_HEIGHT=1400\n');
    AppTheme.resetMetrics();
    final getIt = GetIt.instance;
    await getIt.reset();
    getIt.registerSingleton<DesktopScreenProvider>(DesktopScreenProviderImpl());
    final service = AppUpdateService();
    service.updateInfo.value = _release(
      version: '1.2.0',
      buildNumber: '20261218.abc1234',
      buildCode: 703,
      buildTime: '2026-12-18 19:20 UTC+8',
      body: '',
    );
    service.updateVersionNotes.value = versions;
    getIt.registerSingleton<AppUpdateService>(service);
    addTearDown(getIt.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const AboutPage(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(AppUpdateNotes), findsOneWidget);
    expect(_keysWithPrefix(tester, 'app-update-item-'), dialogItemKeys);
    expect(_keysWithPrefix(tester, 'app-update-group-'), dialogGroupKeys);
    expect(find.text('修复弹窗错位'), findsOneWidget);
    expect(find.text('新增版本聚合'), findsOneWidget);
    expect(find.text('删除旧入口'), findsOneWidget);
    expect(find.text('修复'), findsOneWidget);
    expect(find.text('构建时间：2026-12-18 19:20 UTC+8'), findsOneWidget);
  });
}
