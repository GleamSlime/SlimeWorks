import 'dart:ui' show ImageFilter;

import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/components/window/screen_top_bar.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';

/// 标记正文已延伸到 AppBar 背后，由页面自己通过 [mobileContentPadding] 处理顶部 Insets。
///
/// 页面里要在 [ScreenChrome] 的 child 子树内取 `BuildContext`（如包一层 `Builder`）
/// 才能读到这份标记与 AppBar 高度写入的 MediaQuery。
class _MobileBodyBehindAppBarScope extends InheritedWidget {
  const _MobileBodyBehindAppBarScope({required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_MobileBodyBehindAppBarScope>() != null;

  @override
  bool updateShouldNotify(_MobileBodyBehindAppBarScope oldWidget) => false;
}

/// 正文铺到 AppBar 背后时需要补的顶部高度（含状态栏与工具栏）。
///
/// 非局部顶栏页面（桌面宽屏）没有这层遮挡，返回 0。
double mobileTopInset(BuildContext context) {
  return _MobileBodyBehindAppBarScope.of(context) ? MediaQuery.paddingOf(context).top : 0;
}

/// 给页面自己的滚动 padding 补上 Shell 全局导航 / 安全区高度。
///
/// `ScrollView.padding` 一旦非空，Flutter 就不会再自动合并 MediaQuery 底部
/// 安全区；所有显式设置 padding 的纵向滚动视图都应经过这里，否则最后一项会
/// 被悬浮全局导航永久盖住。桌面宽屏没有这份 Shell inset，追加值为 0。
///
/// 当页面声明 [ScreenChromeData.mobileBodyHandlesInsets] 且正文铺到 AppBar 背后时，
/// 同时补上顶栏高度，让首屏内容避开顶栏、滚动时再从模糊顶栏下方经过。
EdgeInsets mobileContentPadding(BuildContext context, EdgeInsets padding) {
  final media = MediaQuery.paddingOf(context);
  return padding.copyWith(
    top: padding.top + mobileTopInset(context),
    bottom: padding.bottom + media.bottom,
  );
}

/// 页面返回：正常情况下回到上一级；从侧栏/深链直接进入、路由栈为空时，
/// 优先回路由元数据中的直接父模块，没有父级再回概览。
void goBackOrDashboard(BuildContext context, {String? location}) {
  final router = GoRouter.maybeOf(context);
  if (router != null && router.canPop()) {
    router.pop();
    return;
  }
  final navigator = Navigator.maybeOf(context);
  if (navigator != null && navigator.canPop()) {
    navigator.maybePop();
    return;
  }
  // 阅读器/预览可能由根 Navigator 手动 push，context 不在 RouteBase 子树，
  // 因此不能调用 GoRouterState.of(context)。优先使用当前路由实例；显式传入
  // 的 location 来自页面注册信息，也适用于测试夹具和无 GoRouterState 的页面。
  final currentLocation =
      location ?? router?.state.uri.path ?? AppRoutes.router?.state.uri.path ?? '';
  final parent = AppRoutes.parentLocationFor(currentLocation);
  final destination = parent != null && parent != currentLocation ? parent : '/dashboard';
  final targetRouter = router ?? AppRoutes.router;
  if (targetRouter != null) {
    targetRouter.go(destination);
  } else {
    context.go(destination);
  }
}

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
      chrome.centerWidget != null ||
      chrome.hasActions ||
      chrome.hasToolbar;

  @override
  Widget build(BuildContext context) {
    final data = chrome;
    final semantic = AppSemantic.of(context);
    final controller = Get.isRegistered<SidebarController>()
        ? Get.find<SidebarController>()
        : null;

    // 移动端不铺整条面包屑：窄屏上"← 当前项"就够了，层级由返回手势承担。
    final usesCenterWidget = data.centerWidget != null;
    final rawTitle = usesCenterWidget
        ? null
        : data.hasBreadcrumb
        ? Text(data.breadcrumb!.last.label)
        : (data.titleWidget ?? (data.title != null ? Text(data.title!) : null));
    // 标题统一使用 AppBar 的标题样式：页面传 titleWidget 也必须通过
    // DefaultTextStyle 拿到同一份字号/字重，不能自己去写 14/15。
    final titleStyle =
        Theme.of(context).appBarTheme.titleTextStyle ?? DefaultTextStyle.of(context).style;
    final title = rawTitle == null
        ? null
        : DefaultTextStyle(
            style: titleStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            child: GestureDetector(onTap: controller?.toggleSidebar, child: rawTitle),
          );

    final router = GoRouter.maybeOf(context) ?? AppRoutes.router;
    final canPop = (router?.canPop() ?? false) || (Navigator.maybeOf(context)?.canPop() ?? false);
    // 同 goBackOrDashboard：手动 push 的预览页没有 GoRouterState，
    // 侧栏来源只用于隐藏全局底栏，直接读取全局 state.extra。
    final extra = router?.state.extra;
    final isRootDestination = kMobileNavDestinations.any((d) => location == d.location);
    // 底部导航仍在时，主 tab 根页不需要返回；导航按二级页隐藏时则必须保留
    // 返回入口。可见性只使用 mobile_navigation.dart 这一份规则。
    final showFallbackBack =
        !isRootDestination || !mobileBottomNavVisibleForLocation(location, extra: extra);
    final parent = AppRoutes.parentLocationFor(location);
    final fallbackTooltip = parent != null && parent != location ? '返回上级模块' : '返回概览';
    final leading = data.hasLeading
        ? data.leading
        : (canPop || showFallbackBack)
        ? IconButton(
            key: const ValueKey('mobile-back-button'),
            tooltip: canPop ? '返回' : fallbackTooltip,
            icon: DrawIcon(StrokeIcons.arrowBack),
            onPressed: () => goBackOrDashboard(context, location: location),
          )
        : null;

    PreferredSizeWidget? appBar;
    // Windows 窄窗进入移动端模式时没有桌面顶栏承载窗口按钮，改挂在移动 AppBar
    // 操作区末尾；桌面宽屏仍由 DesktopTopBar 渲染，避免同一窗口出现两组按钮。
    final appBarActions = <Widget>[
      ...data.actions,
      if (WindowsWindowButtons.shouldShow)
        Padding(
          padding: EdgeInsets.only(right: AppTheme.metrics.kSpace8),
          child: const WindowsWindowButtons(),
        ),
    ];
    // 阅读器等沉浸页自己绘制可隐藏的顶栏，并自行处理安全区。即使当前
    // Navigator 可 pop，也不能再补一条外壳 AppBar，否则会出现双标题/双返回。
    if (!data.enableMobileImmersiveMode && (_hasAppBar || leading != null)) {
      final appBarColor = data.mobileAppBarColor ?? AppTheme.mobileChromeColor(semantic.isDark);
      final appBarTint = appBarColor.withValues(
        alpha: semantic.isDark ? AppGlass.panelTintDark : AppGlass.panelTintLight,
      );
      appBar = AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        scrolledUnderElevation: 0,
        // 顶栏内容滚到下方时透出高斯模糊，只保留半透明着色层。
        // flexibleSpace 拿到的是宽松约束，必须显式撑满，否则 ClipRect/ColoredBox
        // 会缩成 0 高度，看起来就像完全透明且没有任何模糊。
        flexibleSpace: SizedBox.expand(
          child: ClipRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: semantic.glassBlur, sigmaY: semantic.glassBlur),
              child: ColoredBox(color: appBarTint.withAlpha(70)),
            ),
          ),
        ),
        leading: leading,
        automaticallyImplyLeading: false,
        title: usesCenterWidget ? data.centerWidget : title,
        centerTitle: usesCenterWidget ? true : null,
        titleSpacing: usesCenterWidget ? 0 : null,
        actions: appBarActions.isEmpty ? null : appBarActions,
        bottom: data.hasToolbar
            ? PreferredSize(
                preferredSize: Size.fromHeight(data.toolbarHeight ?? scaleH(24.0)),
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
      pageBottomBar = Padding(
        // Shell 的全局 tab 悬浮在更下层；页面状态条先让出它的高度，避免两层
        // 底栏重叠。这里的 bottom 已由 Shell Scaffold 写成全局导航实测高度。
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        child: Material(
          color: AppTheme.mobileChromeColor(semantic.isDark),
          elevation: 0,
          shadowColor: Colors.transparent,
          child: h != null && h > 0 ? SizedBox(height: h, child: data.bottomBar) : data.bottomBar,
        ),
      );
    }

    // 页面声明自行处理顶部 Insets 时，正文铺到 AppBar 背后，滚动内容才能从
    // 半透明顶栏下方经过并被高斯模糊透出；未声明的页面保持旧布局，避免内容
    // 顶栏高度未知时被顶栏盖住。
    final behindAppBar = appBar != null && data.mobileBodyHandlesInsets;
    return Scaffold(
      appBar: appBar,
      // 始终保留 Shell 写入的底部 MediaQuery。否则即使本页没有 bottomNavigationBar，
      // 内层 Scaffold 也会消费并移除它，导致滚动视图无法给悬浮 tab 留末项空间。
      // 有页面底栏时，Scaffold 会把“页面底栏 + 全局 tab”的总高度继续传下去。
      extendBody: true,
      extendBodyBehindAppBar: behindAppBar,
      // 沉浸阅读页不挂全局 tab，但页面自己的播放 / 阅读控制条仍要保留。
      bottomNavigationBar: pageBottomBar,
      body: behindAppBar ? _MobileBodyBehindAppBarScope(child: child) : child,
    );
  }
}
