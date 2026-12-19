import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';

/// 顶栏胶囊页签的一项。
class AnimatedPillTabItem {
  const AnimatedPillTabItem({required this.label, required this.icon});

  final String label;
  final StrokeIcon icon;
}

/// 单页多 Tab 的胶囊页签条：横向可滚动，选中态切换带过渡动画。
class AnimatedPillTabBar extends StatelessWidget {
  const AnimatedPillTabBar({
    super.key,
    required this.controller,
    required this.items,
  });

  final TabController controller;
  final List<AnimatedPillTabItem> items;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace6),
        child: Row(
          children: <Widget>[
            for (var i = 0; i < items.length; i++)
              Padding(
                padding: EdgeInsets.only(right: m.kSpace6),
                child: _AnimatedPillTab(
                  item: items[i],
                  selected: controller.index == i,
                  onTap: () => controller.animateTo(
                    i,
                    duration: AppMotion.base,
                    curve: AppMotion.standard,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _AnimatedPillTab extends StatelessWidget {
  const _AnimatedPillTab({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final AnimatedPillTabItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return InkWell(
      onTap: onTap,
      borderRadius: m.radiusPill,
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.standard,
        padding: EdgeInsets.symmetric(horizontal: m.kSpace10, vertical: m.kSpace6),
        decoration: BoxDecoration(
          color: selected ? s.accentContainer : Colors.transparent,
          borderRadius: m.radiusPill,
          border: Border.all(
            color: selected ? s.accentContainerBorder : s.hairline,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            DrawIcon(
              item.icon,
              size: m.iconSize14,
              color: selected ? s.accentText : s.textSecondary,
            ),
            SizedBox(width: m.kSpace6),
            Text(
              item.label,
              style: AppTextStyles.body(context).copyWith(
                color: selected ? s.accentText : s.textSecondary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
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
