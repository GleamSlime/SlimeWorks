// 全部正式页面的 Figma 渲染树导出器（flutter test 环境）。
//
// 每个页面在真实路由 + DesktopLayout 外壳中挂载，使用内置 MockMode 与空偏好；
// 不初始化 RustLib、不读取真实数据库。输出：
//   build/figma_export/pages/<slug>.json
//   build/figma_export/shots/<slug>.png
//   build/figma_export/pages.json（插件直接读取，含默认隐藏的截图参考层）
//
// 可通过 --dart-define=FIGMA_ONLY=/dashboard,/settings 只导出部分页面。

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
// 以下平台接口是传递依赖，仅用于在导出测试中提供无原生实现的替身。
// ignore: depend_on_referenced_packages
import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/components/window/desktop_layout.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/mock/mock_mode.dart';
import 'package:slime_works/mock/data/novel_mock_data.dart';
import 'package:slime_works/view_models/lan_transfer_viewmodel.dart';
import 'package:slime_works/view_models/media_library_viewmodel.dart';
import 'package:slime_works/view_models/music_player_viewmodel.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

import 'lib/figma_tree_exporter.dart';
import 'lib/figma_rust_mock.dart';
import 'routes.dart';
import 'mobile/routes.dart';
import '../../test/helpers/page_golden.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final only = const String.fromEnvironment('FIGMA_ONLY');
  final mode = const String.fromEnvironment(
    'FIGMA_MODE',
    defaultValue: 'desktop',
  );
  final isMobile = mode == 'mobile';
  final outputDir = isMobile ? 'build/figma_mobile' : 'build/figma_export';
  final designSize = isMobile ? const Size(390, 844) : const Size(1440, 900);
  final allRoutes = isMobile ? kMobileExportRoutes : kExportRoutes;
  final onlyPaths = only.isEmpty
      ? null
      : only.split(',').map((e) => e.trim()).toSet();
  final routes = allRoutes
      .where((route) => onlyPaths == null || onlyPaths.contains(route.path))
      .toList();
  if (onlyPaths != null && routes.length != onlyPaths.length) {
    final known = allRoutes.map((route) => route.path).toSet();
    throw ArgumentError.value(
      onlyPaths.where((path) => !known.contains(path)).join(', '),
      'only',
      '包含未登记的导出路由；可用路由见 tool/figma_export/routes.dart',
    );
  }
  if (routes.isEmpty) {
    throw ArgumentError.value(only, 'only', '没有匹配到任何导出路由');
  }

  setUpAll(() async {
    PathProviderPlatform.instance = _ExportPathProvider();
    ConnectivityPlatform.instance = _ExportConnectivity();
    await loadAppFonts();
    await _loadCompleteSystemFonts();
    installFigmaRustMock();
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues(const {'mock_mode_enabled': true});
    await MockMode.load();
    // 注册与正式 App 相同的完整懒加载服务表；lazy 本身不会访问数据库/Ffi。
    // 必须先 getItInit，再让 golden helper 补缺失项，否则会重复注册四个公共服务。
    getItInit();
    registerPageServices();
    final nodeSettings = getIt<NodeSettingsService>();
    nodeSettings.localNodeEnabled.value = false;
    await nodeSettings.init();
    nodeSettings.localNodeEnabled.value = false;
    DesktopLayout.debugForceDesktopShellForTest = true;
    getIt<DesktopScreenProvider>().setWidth(designSize.width);
    getIt<DesktopScreenProvider>().setHeight(designSize.height);
    AppRoutes.router = null;
  });

  tearDownAll(() {
    DesktopLayout.debugForceDesktopShellForTest = null;
  });

  for (var routeIndex = 0; routeIndex < routes.length; routeIndex++) {
    final route = routes[routeIndex];
    testWidgets('export ${route.path}', (tester) async {
      stdout.writeln('[export] start ${route.path}');
      // 单页重导或失败时不能沿用上一轮 JSON/截图，否则 merge 会把旧结果
      // 当成本轮成功产物。只清理当前路由的生成物，真实校对截图不受影响。
      await tester.runAsync(() async {
        for (final path in [
          '$outputDir/pages/${route.slug}.json',
          '$outputDir/shots/${route.slug}.png',
          '$outputDir/report/${route.slug}.json',
        ]) {
          final file = File(path);
          if (file.existsSync()) await file.delete();
        }
      });
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues(const {'mock_mode_enabled': true});
      await MockMode.load();
      // GetX 会在每个测试结束时重置；GetIt 服务表在 setUpAll 建一次并复用。
      registerPageServices();

      tester.view.physicalSize = designSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // 每页使用新的路由 delegate，避免上一页的 extra、异常和导航状态串入报告。
      AppRoutes.router = null;
      final router = AppRoutes.createRouter();
      await tester.pumpWidget(
        ScreenMetricsScope(
          designSize: designSize,
          builder: (context, _) => MaterialApp.router(
            debugShowCheckedModeBanner: false,
            theme: _exportTheme(),
            darkTheme: AppTheme.darkTheme,
            themeMode: ThemeMode.light,
            routerConfig: router,
            // 正式窗口根部有 Material；测试外壳若缺这层，侧栏 InkWell 会报错。
            builder: (context, child) => DefaultTextStyle(
              style: const TextStyle(fontFamily: 'PingFang SC'),
              child: Material(
                type: MaterialType.transparency,
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      stdout.writeln('[export] first pump ${route.path}');

      router.go(
        route.path,
        extra: route.extraKey == 'novel-mock'
            ? MockNovelData.instance.novels.first
            : null,
      );
      final screenProvider = getIt<DesktopScreenProvider>();
      screenProvider.setWidth(designSize.width);
      screenProvider.setHeight(designSize.height);
      // 阅读器、看图页会进入桌面沉浸模式。路由测试共用 GetIt 单例，换页时
      // 必须恢复外壳，否则后续页面截图和节点会缺少侧栏/顶栏。
      screenProvider.desktopImmersiveMode.value = false;
      if (route.extraKey == 'lan-chat-vm') {
        // 聊天页复用互传页的 GetX 实例；直达该路由时测试需补上同一依赖。
        Get.put(LanTransferViewModel());
      }
      if (route.extraKey == 'novel-mock' || route.extraKey == 'novel-ready') {
        // 阅读器返回/笔记操作会查询书库 ViewModel，正常由书库页保留。
        final vm = Get.put(NovelLibraryViewModel());
        if (route.extraKey == 'novel-ready') {
          // 在真实异步区完成首屏初始化，避免 BasePage 被测试 FakeAsync 的 IO 等待卡住。
          await tester.runAsync(() => vm.onInitAsync());
        }
      }
      if (route.extraKey == 'music-no-mpv') {
        // widget 自己会注册 permanent 实例；先放一个不创建 mpv 的空队列替身。
        Get.put<MusicPlayerViewModel>(_ExportMusicViewModel(), permanent: true);
      }
      // 页面初始化含真实 File/SharedPreferences IO；只 pump FakeAsync 时钟会让
      // BasePage 一直停在 loading。每轮让出真实事件循环，再重建并推进动画。
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await _advance(tester, route.waitMs);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      stdout.writeln('[export] advanced ${route.path}');

      final exceptions = <Object>[];
      // 页面内部异步异常不应中断其他页面；记录到报告并继续导出当前可见内容。
      final exception = tester.takeException();
      if (exception != null) exceptions.add(exception);

      final renderObject = tester.binding.renderViews.first;
      stdout.writeln('[export] traversing ${route.path}');
      final result = FigmaTreeExporter(
        maxNodes: 12000,
      ).export(renderObject, name: route.name);
      stdout.writeln(
        '[export] traversed ${route.path} nodes=${result.nodes.length}',
      );

      final pageDir = Directory('$outputDir/pages');
      final shotDir = Directory('$outputDir/shots');
      await tester.runAsync(() async {
        await pageDir.create(recursive: true);
        await shotDir.create(recursive: true);
      });
      // 截图与文件 IO 必须离开 testWidgets 的 FakeAsync 区域，否则 Future 不会完成。
      final png = await tester.runAsync<List<int>>(() async {
        try {
          final rootBoundary = _findRootRepaintBoundary(renderObject);
          if (rootBoundary == null) return <int>[];
          final image = await rootBoundary.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await _encodePatches(
            result.nodes.where((node) => node.kind == 'IMAGE'),
            image,
            exceptions,
          );
          image.dispose();
          return bytes?.buffer.asUint8List() ?? <int>[];
        } catch (error) {
          exceptions.add('screenshot: $error');
          return <int>[];
        }
      });
      final pageJson = result.toJson();
      if (png != null && png.isNotEmpty) {
        await tester.runAsync(() async {
          await File('${shotDir.path}/${route.slug}.png').writeAsBytes(png);
        });
        pageJson['screenshotBase64'] = base64Encode(png);
      }

      pageJson['path'] = route.path;
      pageJson['slug'] = route.slug;
      pageJson['exportWarnings'] = exceptions.map((e) => '$e').toList();
      final jsonText = const JsonEncoder.withIndent('  ').convert(pageJson);
      await tester.runAsync(() async {
        await File(
          '${pageDir.path}/${route.slug}.json',
        ).writeAsString(jsonText);
      });

      // 汇总供插件一次读取；每个测试独立写自己的片段，最后由 Python 合并。
      final reportFile = File('$outputDir/report/${route.slug}.json');
      final reportText = jsonEncode({
        'path': route.path,
        'name': route.name,
        'slug': route.slug,
        'ok': true,
        'nodes': result.nodes.length,
        'stats': result.stats,
        'warnings': exceptions.map((e) => '$e').toList(),
      });
      await tester.runAsync(() async {
        await reportFile.parent.create(recursive: true);
        await reportFile.writeAsString(reportText);
      });

      // 卸载整棵路由树，再推进足够长的虚拟时间，让页面周期定时器自行取消。
      await tester.pumpWidget(const SizedBox.shrink());
      // 媒体库是 permanent VM，正常切页不会 onClose；其缩略图队列会留下 60 秒
      // 缓存裁剪定时器。导出环境每页重建该实例，避免污染下一页和测试收尾。
      if (Get.isRegistered<MediaLibraryViewModel>()) {
        Get.delete<MediaLibraryViewModel>(force: true);
      }
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }, timeout: Timeout(Duration(milliseconds: route.waitMs + 90000)));
  }
}

/// 导出环境没有原生网络状态插件；固定为 WiFi 且不推送变化，
/// 避免 BasePage 的网络监听把 MissingPluginException 记成页面异常。
class _ExportConnectivity extends ConnectivityPlatform {
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async => const [
    ConnectivityResult.wifi,
  ];

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged =>
      const Stream<List<ConnectivityResult>>.empty();
}

/// flutter_map 的原生瓦片缓存会获取系统缓存目录；导出不加载真实瓦片，
/// 给一个稳定的临时目录即可，不读写用户真正的缓存。
class _ExportPathProvider extends PathProviderPlatform {
  @override
  Future<String?> getApplicationCachePath() async =>
      '${Directory.systemTemp.path}/slime_figma_export/map_cache';

  @override
  Future<String?> getTemporaryPath() async =>
      '${Directory.systemTemp.path}/slime_figma_export';

  @override
  Future<String?> getApplicationDocumentsPath() async =>
      '${Directory.systemTemp.path}/slime_figma_export/documents';

  @override
  Future<String?> getApplicationSupportPath() async =>
      '${Directory.systemTemp.path}/slime_figma_export/support';
}

/// 只用于静态外观导出：屏蔽原生 mpv 初始化和播放进度持久化。
/// 不模拟播放业务，页面保持空列表，所有按钮仍来自正式 MusicPlayerScreen。
class _ExportMusicViewModel extends MusicPlayerViewModel {
  @override
  // ignore: must_call_super
  void onInit() {
    // 故意不调用 super.onInit：避免 MediaKit.ensureInitialized 加载 Mpv.framework。
  }

  @override
  // ignore: must_call_super
  void onClose() {
    // 不调用 MusicPlayerViewModel.onClose：其中会释放从未创建的 Player。
  }
}

ThemeData _exportTheme() {
  final base = AppTheme.lightTheme;
  const family = 'PingFang SC';
  ButtonStyle? withFont(ButtonStyle? style) {
    final resolved = style?.textStyle?.resolve(<WidgetState>{
      WidgetState.focused,
    });
    return (style ?? const ButtonStyle()).copyWith(
      textStyle: WidgetStatePropertyAll(
        (resolved ?? const TextStyle()).copyWith(fontFamily: family),
      ),
    );
  }

  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: family),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: withFont(base.outlinedButtonTheme.style),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: withFont(base.filledButtonTheme.style),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: withFont(base.elevatedButtonTheme.style),
    ),
    textButtonTheme: TextButtonThemeData(
      style: withFont(base.textButtonTheme.style),
    ),
  );
}

Future<void> _advance(WidgetTester tester, int waitMs) async {
  // 先让路由切换和首帧布局完成，再用小步 pump 驱动动画/异步回调。
  await tester.pump(const Duration(milliseconds: 16));
  final steps = (waitMs / 50).clamp(4, 120).round();
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _loadCompleteSystemFonts() async {
  // golden helper 把 PingFang SC 钉成了项目字体子集，缺数字/部分汉字。
  // 导出时改为加载 macOS 完整冬青黑体，并同时覆盖主题常用的中文回退名。
  const fontPath = '/tmp/SlimeFigmaCJK.ttf';
  final file = File(fontPath);
  if (!file.existsSync()) return;
  final bytes = file.readAsBytesSync();
  final data = ByteData.view(Uint8List.fromList(bytes).buffer);
  for (final family in [
    'PingFang SC',
    'Hiragino Sans GB',
    'Microsoft YaHei',
    'Noto Sans SC',
    'FZLanTingYuanS-EB-GB',
    'FZLanTingYuanS-R-GB',
    // 未显式指定字族的数字/拉丁在 widget test 中默认落到 Ahem（方块字形）。
    'Ahem',
    'Roboto',
    'Menlo',
    'monospace',
  ]) {
    final loader = FontLoader(family)..addFont(Future.value(data));
    await loader.load();
  }
}

Future<void> _encodePatches(
  Iterable<FigmaExportNode> nodes,
  ui.Image screenshot,
  List<Object> exceptions,
) async {
  for (final node in nodes) {
    try {
      final left = node.x.clamp(0.0, screenshot.width.toDouble());
      final top = node.y.clamp(0.0, screenshot.height.toDouble());
      final right = (node.x + node.width).clamp(
        0.0,
        screenshot.width.toDouble(),
      );
      final bottom = (node.y + node.height).clamp(
        0.0,
        screenshot.height.toDouble(),
      );
      final source = Rect.fromLTRB(left, top, right, bottom);
      if (source.width < 1 || source.height < 1) {
        node.imageBase64 = null;
        continue;
      }
      final width = source.width.round();
      final height = source.height.round();
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImageRect(
        screenshot,
        source,
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        Paint()..filterQuality = FilterQuality.medium,
      );
      final picture = recorder.endRecording();
      final patch = await picture.toImage(width, height);
      final data = await patch.toByteData(format: ui.ImageByteFormat.png);
      picture.dispose();
      patch.dispose();
      if (data == null) {
        node.imageBase64 = null;
        exceptions.add('patch ${node.name}: PNG 编码返回空数据');
      } else {
        node.imageBase64 = base64Encode(data.buffer.asUint8List());
      }
    } catch (error) {
      node.imageBase64 = null;
      exceptions.add('patch ${node.name}: $error');
    }
  }
}

RenderRepaintBoundary? _findRootRepaintBoundary(RenderObject root) {
  RenderRepaintBoundary? found;
  void visit(RenderObject object) {
    if (found != null) return;
    if (object is RenderRepaintBoundary && object.size.width >= 300) {
      found = object;
      return;
    }
    object.visitChildren(visit);
  }

  visit(root);
  return found;
}
