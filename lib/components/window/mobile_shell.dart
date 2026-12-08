import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';

/// 移动端 / 桌面窄窗的唯一页面骨架。
///
/// AppBar 与页面级状态条在这里组合；全局主导航由 [MobileLayout] 固定在
/// 路由 Navigator 外，避免每次切页都随新 Scaffold 重建并参与转场。
class MobileChromeScaffold extends StatelessWidget {
  const MobileChromeScaffold({
    super.key,
    required this.location,
    required this.chrome,
    required this.child,
  });

  /// 当前路径，仅用于判断页面级底栏在该模块是否允许显示。
  final String location;
  final ScreenChromeData chrome;
  final Widget child;

  bool get _hasAppBar =>
      chrome.hasLeading ||
      chrome.hasBreadcrumb ||
      chrome.title != null ||
      chrome.titleWidget != null ||
      chrome.hasActions ||
      chrome.hasToolbar;

  @override
  Widget build(BuildContext context) {
    final data = chrome;
    final semantic = AppSemantic.of(context);

    // 移动端不铺整条面包屑：窄屏上"← 当前项"就够了，层级由返回手势承担。
    final title = data.hasBreadcrumb
        ? Text(data.breadcrumb!.last.label)
        : (data.titleWidget ?? (data.title != null ? Text(data.title!) : null));

    final canPop = Navigator.maybeOf(context)?.canPop() ?? false;
    final leading = data.hasLeading
        ? data.leading
        : canPop
        ? IconButton(
            key: const ValueKey('mobile-back-button'),
            tooltip: '返回',
            icon: DrawIcon(StrokeIcons.arrowBack),
            onPressed: () => Navigator.of(context).maybePop(),
          )
        : null;

    PreferredSizeWidget? appBar;
    if (_hasAppBar || leading != null) {
      appBar = AppBar(
        backgroundColor:
            data.mobileAppBarColor ??
            AppTheme.mobileChromeColor(semantic.isDark),
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        scrolledUnderElevation: 0,
        leading: leading,
        automaticallyImplyLeading: false,
        title: title,
        actions: data.hasActions ? data.actions : null,
        bottom: data.hasToolbar
            ? PreferredSize(
                preferredSize: Size.fromHeight(data.toolbarHeight ?? 48.0),
                child: data.toolbar!,
              )
            : null,
      );
    }

    // 页面状态条（如互传的本机地址）不是主导航：保留页面自传槽位，
    // 但同样给确定高度，避免无内在高度的 Row 被压成窄条。
    Widget? pageBottomBar;
    if (data.hasBottomBar && mobilePageBottomBarAllowedForLocation(location)) {
      final h = data.bottomBarHeight;
      pageBottomBar = Material(
        color: AppTheme.mobileChromeColor(semantic.isDark),
        elevation: 0,
        shadowColor: Colors.transparent,
        child: h != null && h > 0
            ? SizedBox(height: h, child: data.bottomBar)
            : data.bottomBar,
      );
    }

    return Scaffold(
      appBar: appBar,
      // 沉浸阅读页不挂全局 tab，但页面自己的播放 / 阅读控制条仍要保留。
      bottomNavigationBar: pageBottomBar,
      body: child,
    );
  }
}
