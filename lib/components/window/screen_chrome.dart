import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/routes/app_routes.dart';

/// 当前是否使用页面内本地顶栏（移动端 / 桌面窄窗）。
///
/// 桌面宽屏由全局顶栏统一渲染；自绘可隐藏顶栏的沉浸页也要按这一判据
/// 决定是否自己画顶栏，避免与全局顶栏叠成两层。
bool useLocalScreenChrome({bool fallback = false}) {
  if (Platform.isAndroid || Platform.isIOS) return true;
  if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
    // 应用/测试销毁时 GetIt 可能先于 widget tree 重置；此时沿用调用方
    // 提供的最后一次结果，不能在这里重新查找已注销的 provider。
    if (!getIt.isRegistered<DesktopScreenProvider>()) return fallback;
    return getIt<DesktopScreenProvider>().isMobile.value;
  }
  return false;
}

/// 页面 Chrome 管理器
///
/// - **桌面端宽屏**：将 [ScreenChromeData] 注册到 [DesktopScreenProvider]，
///   由全局顶部栏统一渲染，直接返回 [child]。
/// - **移动端**或**桌面端窄屏**：使用标准 [Scaffold] + [AppBar] 在页面内直接渲染
///   顶部栏与页面级底栏；全局主导航由 [MobileLayout] 固定在 Shell 中。
class ScreenChrome extends StatefulWidget {
  final ScreenChromeData data;
  final Widget child;

  const ScreenChrome({super.key, required this.data, required this.child});

  @override
  State<ScreenChrome> createState() => _ScreenChromeState();
}

class _ScreenChromeState extends State<ScreenChrome> {
  final Object _owner = Object();
  late final DesktopScreenProvider _desktopScreen =
      getIt<DesktopScreenProvider>();

  /// StatefulShellRoute 保活的分支仍在树上，但处于 Offstage + TickerMode(disabled)。
  /// 隐藏期间不能继续占用全局顶栏，否则上一页的标题和操作会残留到当前页。
  bool _routeVisible = true;
  int _chromeRevision = 0;
  bool _lastUseLocalChrome = false;
  bool _suppressed = false;

  /// 是否使用本地 Scaffold 渲染（移动端 或 桌面端窄屏模式）
  bool get _useLocalChrome {
    // 应用/测试销毁时 GetIt 可能先于 widget tree 重置；此时沿用最后一次
    // 渲染形态，不能在 dispose 里重新查找已经注销的 provider。
    _lastUseLocalChrome = useLocalScreenChrome(fallback: _lastUseLocalChrome);
    return _lastUseLocalChrome;
  }

  @override
  void initState() {
    super.initState();
    _schedulePublishChrome();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final suppressed = EmbeddedScreenChrome.isActive(context);
    if (suppressed != _suppressed) {
      _suppressed = suppressed;
      if (suppressed && !_useLocalChrome) {
        _clearChrome();
      }
    }
    if (_suppressed) return;
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible != _routeVisible) {
      _routeVisible = visible;
      if (!visible && !_useLocalChrome) {
        _clearChrome();
      }
    }
    _schedulePublishChrome();
  }

  @override
  void didUpdateWidget(covariant ScreenChrome oldWidget) {
    super.didUpdateWidget(oldWidget);
    _schedulePublishChrome();
  }

  @override
  void dispose() {
    _chromeRevision++;
    if (!_suppressed && !_useLocalChrome) {
      _clearChrome();
    }
    super.dispose();
  }

  void _clearChrome() {
    if (!getIt.isRegistered<DesktopScreenProvider>()) return;
    final revision = ++_chromeRevision;
    final desktopScreen = _desktopScreen;
    final owner = _owner;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 清理后页面可能已在同一帧重新可见并发布新配置，不能误清。
      if (revision != _chromeRevision) return;
      desktopScreen.clearScreenChrome(owner: owner);
    });
  }

  void _publishChrome() {
    if (_suppressed || !mounted || !_routeVisible || _useLocalChrome) return;
    _chromeRevision++;
    _desktopScreen.setScreenChrome(widget.data, owner: _owner);
  }

  void _schedulePublishChrome() {
    if (_suppressed || _useLocalChrome || !_routeVisible) return;
    final revision = _chromeRevision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || revision != _chromeRevision) return;
      _publishChrome();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_suppressed) return widget.child;
    if (_useLocalChrome) {
      return _buildMobileWidget(context);
    }
    return widget.child;
  }

  /// 移动端：交给唯一的页面骨架组合 AppBar 与页面级状态条。
  /// 全局主导航固定在 [MobileLayout]，不随路由页面一起转场。
  Widget _buildMobileWidget(BuildContext context) {
    return MobileChromeScaffold(
      // 测试夹具可能没有初始化 AppRoutes；此时退回空路径，只影响页面底栏白名单。
      location: AppRoutes.router?.state.uri.path ?? '',
      chrome: widget.data,
      child: widget.child,
    );
  }
}
