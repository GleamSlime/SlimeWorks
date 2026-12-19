import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';

/// 顶栏胶囊页签的一项。
class AnimatedPillTabItem {
  const AnimatedPillTabItem({required this.label, required this.icon});

  final String label;
  final StrokeIcon icon;
}

/// 顶栏胶囊页签条：复用全局 [AppPillTabBar]，跟随 [TabController] 切换。
class AnimatedPillTabBar extends StatelessWidget {
  const AnimatedPillTabBar({
    super.key,
    required this.controller,
    required this.items,
  });

  final TabController controller;
  final List<AnimatedPillTabItem> items;

  /// 顶栏承载胶囊页签的推荐高度。
  static double preferredHeight(BuildContext context) =>
      AppPillTabBar.preferredHeight(context);

  @override
  Widget build(BuildContext context) {
    return AppPillTabBar(
      controller: controller,
      items: items
          .map(
            (AnimatedPillTabItem item) =>
                AppTabItem(label: item.label, icon: item.icon),
          )
          .toList(growable: false),
    );
  }
}

/// 让 TabBarView 的页签在切走后保留状态，避免来回切换重复拉取数据。
class KeepAliveTab extends StatefulWidget {
  const KeepAliveTab({super.key, required this.child});

  final Widget child;

  @override
  State<KeepAliveTab> createState() => _KeepAliveTabState();
}

class _KeepAliveTabState extends State<KeepAliveTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
