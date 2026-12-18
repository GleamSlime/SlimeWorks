import 'dart:convert';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_rust/rust/frb_generated.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/build_env.dart';
import 'package:slime_works/core/services/app_info_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/reader_window_launcher.dart';
import 'package:slime_works/core/services/reader_window_protocol.dart';
import 'package:slime_works/core/services/reader_window_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/macos_secure_store_config.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/pages/collection/library/components/remote_novel_reader_dialog.dart';
import 'package:slime_works/pages/novel_reader/novel_reader_page.dart';
import 'package:window_manager/window_manager.dart';

/// desktop_multi_window 的第二引擎入口。
///
/// 只初始化阅读和节点客户端所需服务，不启动托盘、自动更新、扫描、资源监控或
/// 本机节点服务。主引擎仍负责这些全局副作用。
@pragma('vm:entry-point')
Future<void> readerWindowMain(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = await WindowController.fromCurrentEngine();
  final payload = ReaderWindowPayload.decode(jsonDecode(controller.arguments));
  var closeRequested = false;
  var initializationComplete = false;
  ReaderWindowService? initializedWindows;
  // 处理器必须先于 Rust/节点等慢初始化注册，否则快速 LRU 淘汰时 IPC 会丢失。
  await controller.setWindowMethodHandler((call) async {
    if (call.method != 'reader-window-close') return null;
    closeRequested = true;
    if (initializationComplete) {
      await initializedWindows?.closeCurrentReader();
    }
    return null;
  });

  await configureMacOSSecureStorage();
  await AppInfoService.init();
  // 第二个引擎同样是正式构建产物：.env 不在资源里，构建参数只能走编译期桥接。
  await loadBuildEnv();
  await RustLib.init();
  final nodes = NodeSettingsService();
  await nodes.init(startLocalServer: false);
  GetIt.instance.registerSingleton<NodeSettingsService>(nodes);
  final windows = ReaderWindowService();
  initializedWindows = windows;
  windows.attachCurrentWindow(_CurrentReaderWindow(controller));
  GetIt.instance.registerSingleton<ReaderWindowService>(windows);
  await windowManager.ensureInitialized();
  windowManager.addListener(_ReaderWindowCloseListener(windows));
  if (closeRequested) {
    await windows.closeCurrentReader();
    return;
  }
  await windows.configureCurrentReader();
  if (closeRequested) {
    await windows.closeCurrentReader();
    return;
  }
  initializationComplete = true;

  runApp(_ReaderWindowApp(payload: payload, windows: windows));
}

class _ReaderWindowCloseListener with WindowListener {
  _ReaderWindowCloseListener(this.windows);

  final ReaderWindowService windows;

  @override
  void onWindowClose() {
    if (!windows.closeRequested) windows.hideCurrentReader();
  }
}

class _CurrentReaderWindow implements ReaderWindowHandle {
  _CurrentReaderWindow(this._controller);

  final WindowController _controller;

  @override
  String get id => _controller.windowId;

  @override
  String get arguments => _controller.arguments;

  @override
  Future<void> show() => _controller.show();

  @override
  Future<void> hide() => _controller.hide();

  @override
  Future<void> requestClose() =>
      _controller.invokeMethod<void>('reader-window-close');
}

class _ReaderWindowApp extends StatefulWidget {
  const _ReaderWindowApp({required this.payload, required this.windows});

  final ReaderWindowPayload payload;
  final ReaderWindowService windows;

  @override
  State<_ReaderWindowApp> createState() => _ReaderWindowAppState();
}

class _ReaderWindowAppState extends State<_ReaderWindowApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final brightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    // ScreenMetricsScope 位于 MaterialApp 之上，不能依赖 MediaQuery；直接读
    // FlutterView 的逻辑尺寸，首帧之前也能决定移动/桌面设计稿。
    final view = View.of(context);
    final logicalSize = view.physicalSize / view.devicePixelRatio;
    return ScreenMetricsScope(
      designSize: logicalSize.width < 600
          ? const Size(375, 815)
          : const Size(1920, 1080),
      builder: (context, _) => MaterialApp(
        // GetX 的对话框和提示依赖同一个 Navigator key；第二引擎没有主应用的
        // GetMaterialApp，因此在这里显式接上。
        navigatorKey: Get.key,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.buildCustomLight(1),
        darkTheme: AppTheme.buildCustomDark(1),
        themeMode: brightness == Brightness.dark
            ? ThemeMode.dark
            : ThemeMode.light,
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('zh', 'CN')],
        // 独立阅读窗口没有主应用的 FeedbackPortal，需在本引擎根部挂载，
        // 否则全局提示只会进入 FeedbackStore，窗口内不可见。
        builder: (context, child) =>
            FeedbackPortal(child: child ?? const SizedBox.shrink()),
        home: widget.payload.isRemote
            ? RemoteNovelReaderPage(
                metadata: widget.payload.novel,
                nodeId: widget.payload.nodeId!,
                nodeName: widget.payload.nodeName ?? '',
                floatingWindow: true,
                onCloseFloatingWindow: widget.windows.hideCurrentReader,
                onEscapeFloatingWindow: ReaderWindowLauncher.hideAllWindows,
              )
            : NovelReaderPage(
                novel: widget.payload.novel,
                floatingWindow: true,
                onCloseFloatingWindow: widget.windows.hideCurrentReader,
                onEscapeFloatingWindow: ReaderWindowLauncher.hideAllWindows,
              ),
      ),
    );
  }
}
