import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/core/widgets/breadcrumb.dart';

@immutable
class ScreenChromeData {
  final String? title;
  final Widget? titleWidget;

  /// 顶栏正中槽位（如书库根页签）：桌面顶栏与移动 AppBar 都按整条顶栏居中显示，
  /// 非空时移动 AppBar 不再显示页面标题。
  final Widget? centerWidget;

  /// 层级导航。多于一级时接管标题格——**和 title 互斥、占同一格**，
  /// 不叠成上下两行；只有一级（或 null）时退回 title 渲染。
  final List<BreadcrumbEntry>? breadcrumb;

  final Widget? leading;
  final List<Widget> actions;
  final Widget? toolbar;
  final double? toolbarHeight;
  final Widget? bottomBar;
  final double? bottomBarHeight;

  /// 业务内菜单：桌面端左侧导航进入该页时自动切换到它，并可与主导航互相切换。
  final Widget? businessSidebar;

  /// 业务内菜单的切换标签（如「播放列表」）。
  final String? businessSidebarTitle;

  /// 业务内菜单的切换图标（收起态与切换条使用）。
  final StrokeIcon? businessSidebarIcon;

  final bool enableMobileImmersiveMode;

  /// 移动端正文是否自行处理顶部 Insets。
  ///
  /// 为 true 时正文铺到 AppBar 背后，滚动内容经过顶栏下方并被高斯模糊透出；
  /// 页面需通过 [mobileContentPadding]（在 ScreenChrome 子树内取 context，如包一层
  /// `Builder`）为滚动内容补上顶栏高度，否则首屏内容会被顶栏盖住。
  final bool mobileBodyHandlesInsets;
  final EdgeInsets mobileImmersivePadding;

  /// 移动端顶部 AppBar 背景色（null 则使用主题 appBarTheme.backgroundColor）
  final Color? mobileAppBarColor;

  const ScreenChromeData({
    this.title,
    this.leading,
    this.actions = const <Widget>[],
    this.toolbar,
    this.toolbarHeight,
    this.titleWidget,
    this.centerWidget,
    this.breadcrumb,
    this.bottomBar,
    this.bottomBarHeight,
    this.businessSidebar,
    this.businessSidebarTitle,
    this.businessSidebarIcon,
    this.enableMobileImmersiveMode = false,
    this.mobileBodyHandlesInsets = false,
    this.mobileImmersivePadding = EdgeInsets.zero,
    this.mobileAppBarColor,
  });

  static const ScreenChromeData empty = ScreenChromeData();

  bool get hasLeading => leading != null;

  /// 只有一级的面包屑不叫层级导航，退回标题
  bool get hasBreadcrumb => breadcrumb != null && breadcrumb!.length > 1;

  bool get hasActions => actions.isNotEmpty;

  bool get hasToolbar => toolbar != null && (toolbarHeight ?? 0) > 0;

  bool get hasBottomBar => bottomBar != null && (bottomBarHeight ?? 0) > 0;

  /// 当前页面是否提供业务内菜单。
  bool get hasBusinessSidebar => businessSidebar != null;
}

/// 嵌入在单页 Tab 内的页面不再自绘顶栏，由外层页面统一提供。
class EmbeddedScreenChrome extends InheritedWidget {
  const EmbeddedScreenChrome({super.key, required super.child});

  /// 当前子树是否处于嵌入模式。
  static bool isActive(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<EmbeddedScreenChrome>() != null;

  @override
  bool updateShouldNotify(EmbeddedScreenChrome oldWidget) => false;
}

@immutable
class ScreenChromeEntry {
  final Object? owner;
  final ScreenChromeData data;

  const ScreenChromeEntry({this.owner, this.data = ScreenChromeData.empty});

  const ScreenChromeEntry.empty() : owner = null, data = ScreenChromeData.empty;
}
