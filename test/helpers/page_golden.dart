import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:slime_works/components/window/desktop_scaffold.dart';
import 'package:slime_works/core/widgets/atmosphere_backdrop.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/provider/screen_provider_impl.dart';
import 'package:slime_works/core/services/clipboard_service.dart';
import 'package:slime_works/core/services/ime_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/services/system_metrics_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_service.dart';

// 真实页面离屏出图的公共铺垫
//
// 页面不像纯 Widget：它从 getIt 取服务、用 AppTheme 的 ThemeData、还要
// 度量已经按窗口尺寸算好系数。这三样少一样，第一帧就直接抛，
// 所以每个页面级 golden 都从这里起步。

/// 测试里当窗口用的一套尺寸，页面里的 scaleW/scaleS 都按它折算
const Size kTestWindowSize = Size(1440, 900);

// 字体全局只加载一次的守卫，由 flutter_test_config.dart 的 setUpAll 触发
bool _appFontsLoaded = false;

/// 载入应用真实用到的字体
///
/// 测试进程默认不带自定义字体，图标全渲染成方框、中文全fallback成系统字，
/// 排版跟真机差得没法验收。
Future<void> loadAppFonts() async {
  // 全局只加载一次（由 flutter_test_config.dart 的 setUpAll 触发）：每测试各加载
  // 一遍会反复触发系统字体变更通知，relayout 回调挂到各自销毁的树上被 3.50 判失败
  if (_appFontsLoaded) return;
  _appFontsLoaded = true;
  final flutterRoot =
      Platform.environment['FLUTTER_ROOT'] ??
      // 部分 shell 下 FLUTTER_ROOT 为空，从 dart-sdk 可执行路径回溯一层兜底
      File(
        Platform.resolvedExecutable,
      ).parent.parent.parent.parent.parent.absolute.path;

  final isFigmaExport = Platform.environment['SLIME_FIGMA_EXPORT'] == '1';
  final fonts = <(String, String)>[
    // Figma 导出随后会把这两个字族也改挂完整系统字库；若先加载项目子集，
    // 显式使用该字族的标题仍可能出现缺字黑块，因此导出模式整组跳过。
    if (!isFigmaExport)
      ('FZLanTingYuanS-EB-GB', 'assets/fonts/FZLanTingYuanS-EB-GB.ttf'),
    // 出图环境里没有系统中文字体，主题的回退链第一档就是 PingFang SC，
    // 不钉这一份中文会整页变豆腐块（真机由系统字提供，不需要）。
    // Figma 全页导出需要完整数字/汉字覆盖，会在导出器里改挂系统完整字库。
    if (!isFigmaExport)
      ('PingFang SC', 'assets/fonts/FZLanTingYuanS-EB-GB.ttf'),
    if (!isFigmaExport)
      ('FZLanTingYuanS-R-GB', 'assets/fonts/FZLanTingYuanS-R-GB.ttf'),
    (
      'MaterialIcons',
      '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ),
  ];

  for (final (family, path) in fonts) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final bytes = file.readAsBytesSync();
    final loader = FontLoader(family)
      ..addFont(Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)));
    await loader.load();
  }
}

/// 把页面要用的服务摆进 getIt：只注册这几个，且已注册就不重复注册
///
/// 走的是 lazySingleton，页面不取就什么都不跑；SystemMetricsService 不 start()，
/// 也就不会去碰 FFI，历史曲线由测试自己塞值。
bool _connectivityMockInstalled = false;

/// 页面基类会监听网络变化；只在页面测试铺垫里 mock 平台通道。
/// 不能放到全局 flutter_test_config：初始化 Binding 后真实 HTTP 会被
/// flutter_test 拦截，依赖本地 HttpServer 的服务测试将全部收到 400。
void _installConnectivityMock() {
  if (_connectivityMockInstalled) return;
  _connectivityMockInstalled = true;
  const method = MethodChannel('dev.fluttercommunity.plus/connectivity');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(method, (call) async {
        if (call.method == 'check') return <String>['wifi'];
        return null;
      });
  const events = EventChannel('dev.fluttercommunity.plus/connectivity_status');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockStreamHandler(
        events,
        MockStreamHandler.inline(
          // 初始状态走 check；这里不主动推事件，避免页面快速销毁/重订阅时
          // 向已关闭的 sink 添加事件。
          onListen: (arguments, sink) {},
        ),
      );
}

void registerPageServices() {
  _installConnectivityMock();

  // 用写死的字符串而不是去读 .env：本机 .env 一改，所有出图就全变了，
  // golden 等于跟着每个人的配置漂
  dotenv.loadFromString(
    envString:
        'APP_SIZE_WIDTH=${kTestWindowSize.width.toInt()}\n'
        'APP_SIZE_HEIGHT=${kTestWindowSize.height.toInt()}',
  );

  if (!getIt.isRegistered<DesktopScreenProvider>()) {
    getIt.registerLazySingleton<DesktopScreenProvider>(
      () => DesktopScreenProviderImpl(),
    );
  }
  if (!getIt.isRegistered<NodeSettingsService>()) {
    getIt.registerLazySingleton<NodeSettingsService>(
      () => NodeSettingsService(),
    );
  }
  if (!getIt.isRegistered<ImeService>()) {
    getIt.registerLazySingleton<ImeService>(
      () => ImeService(getIt<NodeSettingsService>()),
    );
  }
  if (!getIt.isRegistered<ClipboardService>()) {
    getIt.registerLazySingleton<ClipboardService>(
      () => ClipboardService(getIt<NodeSettingsService>()),
    );
  }
  if (!getIt.isRegistered<SystemMetricsService>()) {
    getIt.registerLazySingleton<SystemMetricsService>(
      () => SystemMetricsService(),
    );
  }
  if (!getIt.isRegistered<DashboardLayoutService>()) {
    getIt.registerLazySingleton<DashboardLayoutService>(
      () => DashboardLayoutService(),
    );
  }
}

/// 拿到测试自己填数据的那个指标服务
SystemMetricsService pageMetrics() => getIt<SystemMetricsService>();

/// 用真实主题把页面装进窗口
///
/// [withTopBar] 复刻 _DesktopShell 的内容区：ScreenChrome 在桌面端只把配置
/// 发布给全局顶栏、自己不留痕迹，不补这一行就看不到页面标题和工具栏。
Future<void> pumpAppPage(
  WidgetTester tester,
  Widget page, {
  bool dark = false,
  Size size = kTestWindowSize,
  bool withTopBar = false,
  Size? designSize,
}) async {
  registerPageServices();

  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  // 给了 designSize 就是声明"这是一台真实窗口"：真机按 1920x1080(桌面)/375x815(手机)
  // 出设计稿，窗口比设计稿窄系数就 <1。此时必须重算 AppTheme.metrics——它是静态快照，
  // 不重算量到的是上一台窗口的数，报出来的溢出是铺垫造成的假案。
  final faithful = designSize != null;

  await tester.pumpWidget(
    ScreenMetricsScope(
      designSize: designSize ?? size,
      builder: (context, _) {
        if (faithful) AppTheme.resetMetrics();
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: dark ? ThemeMode.dark : ThemeMode.light,
          // 与正式 App 一样提供全局反馈宿主，否则 AppFeedback 只入队而不可见。
          builder: (context, child) =>
              FeedbackPortal(child: child ?? const SizedBox.shrink()),
          // 真实窗口里这层画布由 DesktopScaffold 的根 Material 铺，所以这里也用
          // Material 而不是 ColoredBox：少了它，页面里的 InkWell 一族（胶囊按钮、
          // 标签页）第一帧就报 No Material widget found，而报错兜底出来的
          // ErrorWidget 宽是 10 万，接着就是一眼看上去像布局炸了的天量溢出。
          // 必须用 Builder 里的 context 取语义色：ScreenMetricsScope 的 context 在
          // MaterialApp 之上，那儿还读不到主题，暗色版会拿成亮色画布。
          home: Builder(
            builder: (context) => Material(
              color: AppSemantic.of(context).canvas,
              // 真实窗口的这一层是 _ContentSurface 铺的柔彩氛围底，不是纯色 canvas。
              // 铺垫少了这一层，出图看到的是"页面摘掉背景"的样子，玻璃卡的半透明
              // 着色底下压的是实底，验收时根本判不出层次。
              child: AtmosphereBackdrop(
                // 真外壳的降级判据和这里一致：窄窗/移动端只留单层对角底
                // （`MobileLayout` 传 layered:false），四团色团在小窗上会挤成一团脏色
                layered: size.width > 600,
                child: withTopBar
                    ? Column(
                        children: [
                          const DesktopTopBar(),
                          Expanded(child: page),
                        ],
                      )
                    : page,
              ),
            ),
          ),
        );
      },
    ),
  );
}

/// 出图要框住的那一格：外壳的氛围底 + 顶栏 + 页面
///
/// 别再按 `find.byType(某Screen)` 出图：v2 起柔彩氛围底由外壳铺（`_ContentSurface`），
/// 顶栏也是外壳的，页面自己的 box 里两样都没有——那样玻璃卡压在一片实底上，
/// "玻璃透不透"根本判不出来，页面标题和工具栏也会从图里凭空消失。
Finder pageSurface() => find.byType(AtmosphereBackdrop);

/// 一小步一小步地推进时间
///
/// 一次 pump 到位只会渲染终态，途中那些窄宽度、半透明层根本没排过版，
/// 溢出这类问题就全藏住了。
Future<void> advance(WidgetTester tester, {int steps = 12, int ms = 30}) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(Duration(milliseconds: ms));
  }
}

/// 页面里挂 Timer.periodic 的话，测试结束前必须把它卸掉，
/// 否则 binding 会报"还有挂起的 Timer"。
Future<void> unmountPage(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}
