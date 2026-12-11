import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/core/routes/app_routes.dart';

/// 全局顶栏的统一返回键。
///
/// 页面已经通过 `ScreenChromeData.leading` 提供返回或库内操作栏时，不应再
/// 插入本组件。路由栈为空（侧栏直达、桌面替换路由、外部深链）时回直接父级，
/// 没有父级才回概览，避免按钮看起来可点却没有任何反应。
class SharedNavigationBackButton extends StatelessWidget {
  const SharedNavigationBackButton({super.key, required this.location});

  final String location;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: const ValueKey('shared-back-button'),
      tooltip: '返回',
      icon: DrawIcon(StrokeIcons.arrowBack),
      onPressed: () {
        // 桌面顶栏由 MaterialApp.router.builder 构建，位置在 Router/Navigator
        // 之上，不能依赖 GoRouter.maybeOf(context)。全局实例是唯一路由源。
        final router = AppRoutes.router;
        if (router != null && router.canPop()) {
          router.pop();
          return;
        }
        final parent = AppRoutes.parentLocationFor(location);
        final destination =
            parent != null && parent != location ? parent : '/dashboard';
        if (router != null) {
          router.go(destination);
        } else {
          // 仅无路由的组件测试/嵌入式外壳会走到这里。
          Navigator.maybeOf(context)?.maybePop();
        }
      },
    );
  }
}

/// 二级路由是否需要共享返回。
///
/// 主 tab 根页保留无返回的外壳；其他路由只要声明了父级，或当前导航栈可返回，
/// 就必须有返回入口。页面内部下钻（文件夹、集合）由页面自己的 [leading]
/// 或 [ScreenChromeData.titleWidget] 状态负责，不能仅凭 location 猜测。
bool shouldShowSharedBackButton({
  required String location,
  required bool canPop,
  required bool fromSidebar,
}) {
  final isMainDestination = kMobileNavDestinations.any(
    (d) => d.location == location,
  );
  if (isMainDestination) return canPop;
  // 工具、账本等本身挂在侧栏的顶层模块不强制补返回；真正的子页即使空栈，
  // 也能沿 sidebarParent 找到退出目标。是否由概览卡片进入由调用方结合
  // 导航 extra / canPop 判断，不能仅凭路径给所有顶层模块加按钮。
  return canPop || AppRoutes.parentLocationFor(location) != null || !fromSidebar;
}
