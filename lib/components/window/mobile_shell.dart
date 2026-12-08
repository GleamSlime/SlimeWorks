import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/platform/native_glass.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';

/// 移动端 / 桌面窄窗的唯一页面骨架。
///
/// AppBar、页面级状态条与全局底部导航在这里组合，页面只负责通过
/// [ScreenChromeData] 报标题和动作，不再各自决定底部结构。
class MobileChromeScaffold extends StatelessWidget {
  const MobileChromeScaffold({
    super.key,
    required this.location,
    required this.chrome,
    required this.onTabSelected,
    required this.child,
  });

  final String location;
  final ScreenChromeData chrome;
  final ValueChanged<int> onTabSelected;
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
            data.mobileAppBarColor ?? AppTheme.mobileChromeColor(semantic.isDark),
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

    final showGlobalNav = mobileBottomNavVisibleForLocation(location);
    final Widget? bottomNavigationBar;
    if (showGlobalNav) {
      bottomNavigationBar = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?pageBottomBar,
          ValueListenableBuilder<bool>(
            valueListenable: NativeGlass.enabled,
            builder: (context, _, _) => MobileBottomNav(
              location: location,
              onTap: onTabSelected,
            ),
          ),
        ],
      );
    } else {
      // 沉浸阅读页不挂全局 tab，但页面自己的播放 / 阅读控制条仍要保留。
      bottomNavigationBar = pageBottomBar;
    }

    return Scaffold(
      appBar: appBar,
      bottomNavigationBar: bottomNavigationBar,
      body: child,
    );
  }
}
