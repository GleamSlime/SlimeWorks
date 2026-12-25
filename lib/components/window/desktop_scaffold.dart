import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:window_manager/window_manager.dart';

import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/services/system_metrics_service.dart';
import 'package:slime_works/core/widgets/navigation_back_button.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_window_frame.dart';
import 'package:slime_works/components/window/live_frost.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/components/window/screen_top_bar.dart';
import 'package:slime_works/components/window/window_backdrop.dart';
import 'package:slime_works/components/window/window_drag_region.dart';

class DesktopScaffold extends StatefulWidget {
  final Widget child;

  const DesktopScaffold({super.key, required this.child});

  // 不再锁 16:9：用户应能自由拖出竖向窗口，窄到手机比例时切移动布局。
  static const double _minWidth = 360.0;
  static const double _minHeight = 480.0;

  /// 窗口位置、材质与首帧度量恢复完成后，才允许等待后续帧并显示窗口。
  static Future<void>? get placementReady => _placementReady;
  static Future<void>? _placementReady;

  static Future<void> initManager() async {
    if (Platform.isIOS || Platform.isAndroid) {
      return;
    }

    await windowManager.ensureInitialized();

    // 初始化窗口位置服务
    final positionService = await Get.putAsync(() async {
      final service = WindowPositionService();
      await service.init();
      return service;
    });

    DesktopScreenProvider desktopScreen = getIt.get<DesktopScreenProvider>();

    // 先探一次系统材质：窗口底色要不要留透明，取决于材质有没有真的挂上。
    // 必须在下面拼 WindowOptions 之前 await 完，否则首帧会先实心再闪成磨砂。
    // 申请压克力而非 Mica：压克力会对窗口背后的桌面做实时高斯模糊，才是磨砂质感；
    // Mica 只是壁纸的静态着色，看起来更像直接透过去。系统拒绝时原生回退为 none，
    // 界面按 WindowGlass 的判断退回实心底。
    await WindowsBackdrop.probe(requested: BackdropKind.acrylic);

    // 「实时半透明」是系统材质失效时的自绘兜底：偏好开着就把抓帧链路拉起来，
    // 它会把窗口底色切成透明；必须在拼 WindowOptions 前完成，首帧就是磨砂。
    await LiveFrost.restore();
    final bool liveFrostOn = LiveFrost.running.value;

    double initWidth = positionService.windowWidth.clamp(
      _minWidth,
      double.infinity,
    );
    double initHeight = positionService.windowHeight.clamp(
      _minHeight,
      double.infinity,
    );

    desktopScreen.setWidth(initWidth);
    desktopScreen.setHeight(initHeight);

    WindowOptions windowOptions = WindowOptions(
      size: Size(initWidth, initHeight),
      minimumSize: const Size(_minWidth, _minHeight),
      center: false,
      titleBarStyle: TitleBarStyle.hidden,
      // macOS 下原生窗口底色必须留透明，否则 MainFlutterWindow 挂的振动层
      // 会被这层不透明底色彻底盖住。Windows 开「实时半透明」时同理，磨砂帧
      // 要透过窗口底显示。
      backgroundColor: (WindowGlass.sidebar || liveFrostOn)
          ? Colors.transparent
          : AppSemantic.light.surface,
      // macOS 直接用系统原生红黄绿：伪装按钮在新系统的玻璃材质上怎么调都不像。
      // Windows 仍是自绘的 WindowsWindowButtons，这里保持隐藏。
      windowButtonVisibility: Platform.isMacOS,
      title: desktopScreen.title.value,
    );

    _placementReady = windowManager.waitUntilReadyToShow(windowOptions).then((
      _,
    ) async {
      await windowManager.setMinimumSize(const Size(_minWidth, _minHeight));
      // 恢复上次的窗口位置
      await positionService.restorePosition();
      // 启动即落在窄屏移动档时先切全出血，避免首帧暴露窗口外框透明留边。
      if (desktopScreen.isMobile.value) {
        await DesktopWindowFrame.sync(narrowMobile: true);
      }
      // 归位后强制补抓一帧：启动瞬间抓的那帧是在窗口还没挪到保存位置时抓的，
      // 位置是错的；而程序化移动不会产生 WM_EXITSIZEMOVE、onWindowMoved 不触发，
      // 不主动补抓磨砂就会一直停在错误区域（看起来像「拍了左上角、还放大了」）。
      // refresh 作废旧矩形逼心跳立即重抓，跟帧循环会一直跟到宽高比/最小尺寸
      // 约束的收敛结束。
      await LiveFrost.refresh();
      // 窗口归位后再实查一次最大化状态：自绘灯的图标不能停在默认值上
      ScreenTopBar.isMaximized.value = await windowManager.isMaximized();
      // 首帧后按真实视口重算度量；等待该帧结束，避免显示旧尺寸布局。
      final metricsReady = Completer<void>();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        AppTheme.resetMetrics();
        if (!metricsReady.isCompleted) metricsReady.complete();
      });
      WidgetsBinding.instance.scheduleFrame();
      await metricsReady.future;
    });

    // 窗口底色落地之后必须把材质重新挂一遍：window_manager 的透明底色走的是
    // 老 Accent 策略（SetWindowCompositionAttribute / TRANSPARENTGRADIENT），
    // 它会盖掉先挂上的 DWM 背景材质——症状就是窗口「穿透但不模糊」。
    // 顺序是 探材质 → 拼 WindowOptions → waitUntilReadyToShow 落 Accent → 重挂材质。
    await WindowsBackdrop.reapply();
  }

  @override
  State<DesktopScaffold> createState() => _DesktopScaffoldState();
}

class _DesktopScaffoldState extends State<DesktopScaffold> with WindowListener {
  WindowPositionService? _positionService;
  Worker? _windowFrameWorker;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _positionService = Get.find<WindowPositionService>();
    final provider = getIt<DesktopScreenProvider>();
    if (provider.isMobile.value) {
      unawaited(DesktopWindowFrame.sync(narrowMobile: true));
    }
    _windowFrameWorker = ever<bool>(
      provider.isMobile,
      (mobile) {
        unawaited(DesktopWindowFrame.sync(narrowMobile: mobile));
        // 窄窗移动模式要同步切换根壳底色（实心画布），触发重建让 build 重新取值。
        if (mounted) setState(() {});
      },
    );
  }

  @override
  void dispose() {
    _windowFrameWorker?.dispose();
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMoved() {
    // 窗口移动时保存位置。磨砂的重抓不再依赖这里——LiveFrost 心跳会自查矩形
    // 变化，本机 window_manager 的移动/缩放事件实测不可靠。
    _positionService?.savePosition();
  }

  @override
  void onWindowFocus() {
    // 失焦期间背后的桌面可能已经变了（别的窗口开关、移动、换内容），心跳只盯
    // 自身矩形发现不了这些；重新聚焦时强制补抓一帧，让磨砂和桌面保持同步。
    LiveFrost.refresh();
    // 托盘里点“显示主窗口”走的是 show + focus，不一定触发 restore
    getIt<SystemMetricsService>().setBackground(false);
  }

  @override
  void onWindowMinimize() {
    // 看不见的时候别闪帧，也停掉每秒一次的指标采集
    LiveFrost.setPaused(true);
    getIt<SystemMetricsService>().setBackground(true);
  }

  @override
  void onWindowRestore() {
    LiveFrost.setPaused(false);
    getIt<SystemMetricsService>().setBackground(false);
  }

  @override
  void onWindowMaximize() {
    ScreenTopBar.isMaximized.value = true;
  }

  @override
  void onWindowUnmaximize() {
    ScreenTopBar.isMaximized.value = false;
  }

  @override
  void onWindowResize() {
    AppTheme.resetMetrics();
    _syncScreenSize();
  }

  @override
  void onWindowResized() {
    // 窗口大小改变时保存；磨砂重抓由 LiveFrost 心跳自查矩形变化驱动。
    _positionService?.savePosition();
    _syncScreenSize();
  }

  /// 把当前窗口宽高同步给布局提供者：宽度落到手机档时桌面端也要切移动布局。
  Future<void> _syncScreenSize() async {
    try {
      final size = await windowManager.getSize();
      final provider = getIt<DesktopScreenProvider>();
      provider.setWidth(size.width);
      provider.setHeight(size.height);
    } catch (_) {
      // 窗口初始化早期或平台不支持时忽略
    }
  }

  @override
  void onWindowClose() async {
    // 关闭窗口时隐藏到系统托盘，而非退出应用
    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      getIt<SystemMetricsService>().setBackground(true);
      // 隐藏前落盘；存储失败不能挡住隐藏。
      try {
        await _positionService?.savePosition();
      } catch (_) {}
      await windowManager.hide();
    } else {
      await windowManager.destroy();
    }
  }

  @override
  Widget build(BuildContext context) {
    // macOS 桌面端不再由根层铺满不透明底色，否则侧栏永远透不出桌面内容。
    // 内容区的不透明改由 _DesktopShell 自己补——两侧职责分开：侧栏留透明，
    // 主区必须实心，否则文字会直接压在桌面上。
    // Windows「实时半透明」运行中同理：磨砂帧就是窗口底，根层必须透明。
    final bool liveFrost =
        LiveFrost.supported &&
        getIt<DesktopScreenProvider>().liveFrostActive.value;
    // 窄屏移动模式（含桌面端拖窄窗口）同样铺实心画布，避免系统缩略图截出透明留边。
    final bool narrowMobile = getIt<DesktopScreenProvider>().isMobile.value;
    final bool bleedThroughWindow =
        (WindowGlass.sidebar || liveFrost) && !isMobile && !narrowMobile;
    return Material(
      color: bleedThroughWindow
          ? Colors.transparent
          : AppSemantic.of(context).canvas,
      child: isMobile
          ? widget.child
          : Stack(
              children: [
                Positioned.fill(
                  child: Obx(() {
                    final String path = getIt<DesktopScreenProvider>()
                        .globalBackgroundPath
                        .value;
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        // 系统材质在这台 26200 上不渲染，磨砂由实时抓帧自绘。
                        if (liveFrost) const LiveFrostBackdrop(),
                        AnimatedSwitcher(
                          duration: AppMotion.base,
                          reverseDuration: AppMotion.fast,
                          child: path.isEmpty
                              ? const SizedBox.shrink()
                              : GlobalBlurBackground(
                                  key: ValueKey<String>(path),
                                  coverPath: path,
                                ),
                        ),
                      ],
                    );
                  }),
                ),
                // 拖拽条必须压在 widget.child **之下**：它是一条几乎通栏的透明
                // GestureDetector（拖窗口 / 双击最大化）。早先叠在 child 之上时，
                // 顶栏左侧的返回键等控件全被它盖住 —— 点返回变成拖窗口、双击返回
                // 变成最大化窗口。放到下面后，任何真正可点的控件天然优先命中，
                // 拖拽与双击只落在没被控件覆盖的空白区。
                const Positioned(left: 0, top: 0, child: ScreenTopBar()),
                widget.child,
              ],
            ),
    );
  }
}

/// 全局模糊封面背景（铺满整个窗口，桌面外壳与移动/窄窗外壳共用）。
class GlobalBlurBackground extends StatelessWidget {
  const GlobalBlurBackground({super.key, required this.coverPath});

  final String coverPath;

  @override
  Widget build(BuildContext context) {
    final String value = coverPath.trim();
    Widget image;
    if (value.startsWith('http://') || value.startsWith('https://')) {
      image = CachedNetworkImage(
        imageUrl: value,
        fit: BoxFit.cover,
        alignment: Alignment.center,
        placeholder: (_, _) => const SizedBox.shrink(),
        errorWidget: (_, _, _) => const SizedBox.shrink(),
      );
    } else if (value.startsWith('data:image/')) {
      final comma = value.indexOf(',');
      if (comma <= 0) return const SizedBox.shrink();
      try {
        final bytes = base64Decode(value.substring(comma + 1));
        image = Image.memory(
          bytes,
          fit: BoxFit.cover,
          alignment: Alignment.center,
          gaplessPlayback: true,
        );
      } catch (_) {
        return const SizedBox.shrink();
      }
    } else {
      final File file = File(value);
      if (value.isNotEmpty && file.existsSync()) {
        image = Image.file(
          file,
          fit: BoxFit.cover,
          alignment: Alignment.center,
        );
      } else {
        return const SizedBox.shrink();
      }
    }

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        image,
        BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: AppGlass.blurMedium,
            sigmaY: AppGlass.blurMedium,
          ),
          child: ColoredBox(
            color: AppSemantic.of(context).canvas.withAlpha(120),
          ),
        ),
      ],
    );
  }
}

class DesktopTopBar extends StatelessWidget {
  const DesktopTopBar({super.key});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final chrome = getIt<DesktopScreenProvider>().screenChrome.value.data;
      final location = Get.find<SidebarController>().currentLocation.value;
      // 此 Widget 位于 MaterialApp.router.builder 中，不能用当前 context 查
      // GoRouterState；直接读全局路由状态，否则 canPop/extra 永远为空。
      final router = AppRoutes.router;
      final canPop = router?.canPop() ?? false;
      final fromSidebar = router?.state.extra == kSidebarNavigationExtra;
      final showSharedBack =
          !chrome.hasLeading &&
          shouldShowSharedBackButton(
            location: location,
            canPop: canPop,
            fromSidebar: fromSidebar,
          );
      // 面包屑和标题占同一格、互斥：叠成上下两行会把 60 高的顶栏挤爆，
      // 而且"标题 + 上面一行小标题"读起来像两个页面粘在一起。
      // 页面给了自定义标题位（带控件的标题）就不抢，它比路由名更有信息量。
      final trail = chrome.hasBreadcrumb
          ? chrome.breadcrumb!
          : (chrome.titleWidget != null
                ? null
                : AppRoutes.breadcrumbFor(
                    location,
                    navigate: (location) => goRouter.go(location),
                    leafLabel: chrome.title,
                  ));

      // 侧栏隐藏后栏顶那三颗灯没落脚点了，借顶栏左端这一格占位。
      // 原生灯常驻整窗左上角，这里只让出等大空白避免内容被压；跟手拖出途中
      // 栏比灯还窄，硬塞进顶栏 Row 就是那条 RenderFlex overflowed，故沿用同一判据。
      final sidebar = Get.find<SidebarController>();
      final lightsHere =
          Platform.isMacOS &&
          sidebar.isHidden.value &&
          !sidebar.following.value;

      // 标题字号跟着用户字体比例走，长标题只截断不换行：
      // 这一栏高度是定值，换行就是把整条顶破。页面传 titleWidget 时
      // 通过 DefaultTextStyle 继承同一份样式，避免各页自写字号。
      final titleStyle = AppTextStyles.role(
        context,
        fontSize: AppTheme.metrics.fontSize14,
        weight: FontWeight.w500,
        color: AppSemantic.of(context).textPrimary,
      );
      // 标题格的内容。页面给了自定义标题位（输入框、聊天标题这类真控件）时
      // 不包拖拽区：整格盖上去会把「在标题里拖字 / 拖选」误判成拖窗口。
      final Widget titleCell = Align(
        alignment: Alignment.centerLeft,
        child: DefaultTextStyle(
          style: titleStyle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          child: trail != null
              ? Breadcrumb(entries: trail)
              : (chrome.titleWidget ??
                    (chrome.title != null
                        ? Text(chrome.title!, maxLines: 1, overflow: TextOverflow.ellipsis, style: titleStyle)
                        : const SizedBox.shrink())),
        ),
      );

      // 标题格里的面包屑有没有可点的一级。有的话不能开双击最大化：双击识别器
      // 会把单击压到双击超时（约 300ms）之后才放行，点面包屑会明显慢半拍。
      final bool titleHasClickableCrumb =
          trail != null && trail.any((e) => e.navigable);

      // 页面需要顶栏居中控件（如书库根页签）时，左右两翼等宽分配剩余空间，
      // 保证居中槽位相对整条顶栏水平居中，同时不挤压右侧操作区。
      final centerWidget = chrome.centerWidget;
      if (centerWidget != null) {
        final Widget titleSlot = chrome.titleWidget != null
            ? titleCell
            : WindowDragRegion(
                doubleTapToMaximize: !titleHasClickableCrumb,
                child: titleCell,
              );
        return Container(
          height: scaleW(60),
          padding: EdgeInsets.only(top: AppTheme.metrics.kSpace4),
          child: Row(
            children: [
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(left: AppTheme.metrics.kSpace12),
                  child: Row(
                    spacing: appMetrics.kSpace12,
                    children: [
                      if (lightsHere)
                        const MacWindowButtonsReserve(withLeadingGap: true),
                      if (chrome.hasLeading)
                        chrome.leading!
                      else if (showSharedBack)
                        SharedNavigationBackButton(location: location),
                      Expanded(child: titleSlot),
                    ],
                  ),
                ),
              ),
              centerWidget,
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: AppTheme.metrics.kSpace16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    spacing: appMetrics.kSpace12,
                    children: [
                      if (chrome.hasActions)
                        Row(
                          spacing: AppTheme.metrics.kSpace12,
                          mainAxisSize: MainAxisSize.min,
                          // 反馈铃铛由全局顶栏统一渲染，页面自带的同类入口在这里剔除，避免出现两个
                          children: chrome.actions
                              .where((widget) => widget is! FeedbackBell)
                              .toList(growable: false),
                        ),
                      if (chrome.hasToolbar)
                        Flexible(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: SizedBox(
                              height: chrome.toolbarHeight,
                              child: chrome.toolbar!,
                            ),
                          ),
                        ),
                      const FeedbackBell(),
                      if (WindowsWindowButtons.shouldShow)
                        const WindowsWindowButtons(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      }

      return Container(
        padding: EdgeInsets.only(
          left: AppTheme.metrics.kSpace12,
          right: AppTheme.metrics.kSpace16,
          top: AppTheme.metrics.kSpace4,
        ),
        height: scaleW(60),
        child: Row(
          spacing: appMetrics.kSpace12,
          children: [
            if (lightsHere) const MacWindowButtonsReserve(withLeadingGap: true),
            if (chrome.hasLeading)
              chrome.leading!
            else if (showSharedBack)
              SharedNavigationBackButton(location: location),
            Expanded(
              // 纯文本标题 / 面包屑纳入窗口拖拽区。Windows 上没有系统标题栏
              // 兜底，而标题文字自己会吃掉命中（RenderParagraph 的 hitTestSelf
              // 返回 true），压在页面之下的 ScreenTopBar 根本接不到 —— 不显式
              // 挂这一层，Windows 上「抓住标题附近拖窗口」毫无反应，macOS 却因为
              // 系统标题栏透明地还在而照常能拖。这一层只把「按下后确实移动了」
              // 翻译成拖窗口，单击返回、点面包屑跳转照旧。
              child: chrome.titleWidget != null
                  ? titleCell
                  : WindowDragRegion(
                      // 双击标题栏最大化/还原只在"这一格里没有可点控件"时开：
                      // 有可跳转面包屑时开双击，单击会被压到双击超时后放行。
                      doubleTapToMaximize: !titleHasClickableCrumb,
                      child: titleCell,
                    ),
            ),
            if (chrome.hasActions)
              Row(
                spacing: AppTheme.metrics.kSpace12,
                mainAxisSize: MainAxisSize.min,
                // 同顶栏：全局铃铛已在下方追加，剔除页面重复入口
                children: chrome.actions
                    .where((widget) => widget is! FeedbackBell)
                    .toList(growable: false),
              ),
            if (chrome.hasToolbar)
              Flexible(
                flex: 2,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: SizedBox(
                    height: chrome.toolbarHeight,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      reverse: true,
                      child: Center(child: chrome.toolbar!),
                    ),
                  ),
                ),
              ),
            const FeedbackBell(),
            if (WindowsWindowButtons.shouldShow) const WindowsWindowButtons(),
          ],
        ),
      );
    });
  }
}
