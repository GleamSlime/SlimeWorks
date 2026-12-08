import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/routes/app_routes.dart';

/// 页面 Chrome 管理器
///
/// - **桌面端宽屏**：将 [ScreenChromeData] 注册到 [DesktopScreenProvider]，
///   由全局顶部栏统一渲染，直接返回 [child]。
/// - **移动端**或**桌面端窄屏**：使用标准 [Scaffold] + [AppBar] 在页面内直接渲染
///   顶部栏与底部栏，彻底避免全局状态带来的页面切换时序问题。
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

  /// 是否使用本地 Scaffold 渲染（移动端 或 桌面端窄屏模式）
  bool get _useLocalChrome {
    if (Platform.isAndroid || Platform.isIOS) return true;
    if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
      return getIt<DesktopScreenProvider>().isMobile.value;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _schedulePublishChrome();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _schedulePublishChrome();
  }

  @override
  void didUpdateWidget(covariant ScreenChrome oldWidget) {
    super.didUpdateWidget(oldWidget);
    _schedulePublishChrome();
  }

  @override
  void dispose() {
    if (!_useLocalChrome) {
      final desktopScreen = _desktopScreen;
      final owner = _owner;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        desktopScreen.clearScreenChrome(owner: owner);
      });
    }
    super.dispose();
  }

  void _publishChrome() {
    if (!mounted) return;
    _desktopScreen.setScreenChrome(widget.data, owner: _owner);
  }

  void _schedulePublishChrome() {
    if (_useLocalChrome) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _publishChrome();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_useLocalChrome) {
      return _buildMobileWidget(context);
    }
    return widget.child;
  }

  /// 移动端：交给唯一的移动外壳组合 AppBar、页面状态条与全局底部导航。
  Widget _buildMobileWidget(BuildContext context) {
    final router = AppRoutes.router;
    return MobileChromeScaffold(
      // 测试夹具可能没有初始化 AppRoutes；此时退回空路径，只影响 tab 高亮。
      location: router?.state.uri.path ?? '',
      chrome: widget.data,
      onTabSelected: (index) => router?.go(
        kMobileNavDestinations[index].location,
      ),
      child: widget.child,
    );
  }
}
