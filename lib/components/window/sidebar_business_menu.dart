part of 'collapsible_sidebar.dart';

/// 侧栏内「主导航 / 业务内菜单」切换条（展开态）。
class _SidebarBusinessSwitch extends StatelessWidget {
  const _SidebarBusinessSwitch({
    required this.businessTitle,
    required this.businessIcon,
    required this.active,
    required this.onMain,
    required this.onBusiness,
  });

  final String businessTitle;
  final StrokeIcon businessIcon;
  final bool active;
  final VoidCallback onMain;
  final VoidCallback onBusiness;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.fromLTRB(m.kSpace12, 0, m.kSpace12, m.kSpace8),
      child: Container(
        height: m.kSpace32,
        padding: EdgeInsets.all(m.kSpace2),
        decoration: BoxDecoration(
          color: s.surfaceSunken,
          borderRadius: m.radiusControl,
          border: Border.all(color: s.hairline, width: m.strokeHairline),
        ),
        child: Row(
          children: [
            Expanded(
              child: _SidebarBusinessSwitchTab(
                key: const ValueKey('sidebar-mode-main'),
                icon: StrokeIcons.dashboard,
                label: '导航',
                selected: !active,
                onTap: onMain,
              ),
            ),
            SizedBox(width: m.kSpace2),
            Expanded(
              child: _SidebarBusinessSwitchTab(
                key: const ValueKey('sidebar-mode-business'),
                icon: businessIcon,
                label: businessTitle,
                selected: active,
                onTap: onBusiness,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 切换条中的单个胶囊标签。
class _SidebarBusinessSwitchTab extends StatelessWidget {
  const _SidebarBusinessSwitchTab({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final StrokeIcon icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.base,
          curve: AppMotion.standard,
          decoration: BoxDecoration(
            color: selected ? s.surface : Colors.transparent,
            borderRadius: m.radiusControl,
            border: selected
                ? Border.all(
                    color: s.border.withValues(alpha: s.isDark ? 0.35 : 0.85),
                    width: scaleW(1),
                  )
                : null,
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: s.shadowKey,
                      blurRadius: scaleW(6),
                      offset: Offset(0, scaleW(1)),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              DrawIcon(
                icon,
                size: m.iconSize14,
                color: selected ? s.accent : s.textTertiary,
                duration: AppMotion.emphasis,
              ),
              SizedBox(width: m.kSpace4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize11,
                    weight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? s.accentText : s.textSecondary,
                    height: 1.2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 收起图标条上的主导航 / 业务菜单切换按钮。
class _SidebarRailModeSwitch extends StatelessWidget {
  const _SidebarRailModeSwitch({
    required this.active,
    required this.businessTitle,
    required this.businessIcon,
    required this.onMain,
    required this.onBusiness,
  });

  final bool active;
  final String businessTitle;
  final StrokeIcon businessIcon;
  final VoidCallback onMain;
  final VoidCallback onBusiness;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _SidebarRailModeButton(
          key: const ValueKey('sidebar-rail-main'),
          icon: StrokeIcons.dashboard,
          tooltip: '主导航',
          selected: !active,
          onTap: onMain,
        ),
        _SidebarRailModeButton(
          key: const ValueKey('sidebar-rail-business'),
          icon: businessIcon,
          tooltip: businessTitle,
          selected: active,
          onTap: onBusiness,
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace16),
          child: Divider(
            height: AppTheme.metrics.kSpace12,
            thickness: AppTheme.metrics.strokeUltraThin,
            color: AppSemantic.of(context).hairline,
          ),
        ),
      ],
    );
  }
}

class _SidebarRailModeButton extends StatelessWidget {
  const _SidebarRailModeButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final StrokeIcon icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: m.kSpace2),
      child: Tooltip(
        message: tooltip,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: AnimatedContainer(
              duration: AppMotion.base,
              curve: AppMotion.standard,
              width: scaleW(40),
              height: scaleW(36),
              decoration: BoxDecoration(
                color: selected ? s.accentContainer : Colors.transparent,
                borderRadius: m.radiusCard,
                border: selected
                    ? Border.all(color: s.accentContainerBorder, width: m.strokeHairline)
                    : null,
              ),
              child: Center(
                child: DrawIcon(
                  icon,
                  size: _kSidebarIconSize,
                  color: selected ? s.accent : s.textTertiary,
                  duration: _kRowStrokeDuration,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 收起态业务菜单占位：点击展开整条侧栏查看完整业务菜单。
class _SidebarCollapsedBusinessPanel extends StatelessWidget {
  const _SidebarCollapsedBusinessPanel({
    required this.title,
    required this.icon,
    required this.onExpand,
  });

  final String title;
  final StrokeIcon icon;
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Center(
      child: Tooltip(
        message: '展开$title',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            key: const ValueKey('sidebar-business-expand'),
            behavior: HitTestBehavior.opaque,
            onTap: onExpand,
            child: AnimatedContainer(
              duration: AppMotion.base,
              curve: AppMotion.standard,
              width: scaleW(44),
              height: scaleW(44),
              decoration: BoxDecoration(
                color: s.accentContainer,
                borderRadius: m.radiusCard,
                border: Border.all(
                  color: s.accentContainerBorder,
                  width: m.strokeHairline,
                ),
              ),
              child: Center(
                child: DrawIcon(
                  icon,
                  size: m.iconSize20,
                  color: s.accent,
                  duration: _kRowStrokeDuration,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
