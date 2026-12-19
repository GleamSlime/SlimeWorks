part of 'collapsible_sidebar.dart';

/// 侧栏顶部的产品身份位（仅展开态构建，收起态整枚不画）
///
/// 展开态内部不重排：图标是同一个元素，字标只是宽度收放。
/// 点它等于回概览——侧栏是导航，产品名是它的根。
///
/// 标记不吃 SvgPicture：几何由生成器直接从那张 svg 资产裁成 [StrokeIcons.brandMark]，
/// 所以栏展开那一下能一笔一笔描出来，而不是整枚换透明度淡入。
class _SidebarLogo extends StatelessWidget {
  const _SidebarLogo();

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final controller = Get.find<SidebarController>();

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          // 收起态栏内没有别的展开入口（那枚把手已经让位给 logo），点 logo 先展开；
          // 已经展开时才回到它一贯的含义——回首页。
          if (!controller.isExpanded.value) {
            controller.openSidebar();
            return;
          }
          controller.selectItem(const DashboardRoute().location);
          goRouter.go(const DashboardRoute().location);
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 宽度族：图标条只有 75 设计像素，跟着字号长的图标会把它顶穿。
            // 笔宽 0.9（24 空间口径）：原资产是 40 空间里 0.5~1 的发丝线，换算过来
            // 只有 0.3~0.6，压到 22 像素上会被抗锯齿冲淡；但再粗过 1 就把四个
            // 空心节点填成实心饼，等于回到原来那团黑
            DrawIcon(
              StrokeIcons.brandMark,
              size: scaleW(22),
              weight: 0.9,
              color: s.textPrimary,
              // 45 条笔画按弧长顺序描，缺省的 AppMotion.slow 会糊成一团闪，
              // 按入场档给足时间。栏展开时它是新挂载的，appear 正好描这一下。
              trigger: StrokeTrigger.appear,
              duration: AppMotion.entrance,
              semanticLabel: AppInfoService.appName,
            ),
            AnimatedSize(
              duration: SidebarController.kWidthAnimation,
              curve: AppMotion.standard,
              alignment: Alignment.centerLeft,
              child: Obx(
                () => controller.isExpanded.value && controller.showExtends.value
                    ? Padding(
                        padding: EdgeInsets.only(left: m.kSpace8),
                        child: Text(
                          AppInfoService.appName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: m.fontSize14,
                            fontWeight: FontWeight.w600,
                            color: s.textPrimary,
                            letterSpacing: 0.2,
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 展开后的子项
///
/// 和顶层项差两件事：**不抬白卡、不出指示条**。一族里只允许一个抬升主体，
/// 否则连接线和白卡会打架——到底是这行被选中，还是这一族被选中，读不出来。
/// 子项的反馈只有水洗 + 文字升色，够用了。
class _SidebarChildItem extends StatefulWidget {
  const _SidebarChildItem({required this.item, required this.selected, required this.onTap});

  final SidebarMenuItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SidebarChildItem> createState() => _SidebarChildItemState();
}

class _SidebarChildItemState extends State<_SidebarChildItem> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final icon = widget.item.route.sidebarIcon;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: StrokeZone(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          child: AnimatedContainer(
            duration: AppMotion.fast,
            curve: AppMotion.standard,
            height: _kChildRowHeight,
            padding: EdgeInsets.symmetric(horizontal: m.kSpace6),
            decoration: BoxDecoration(
              color: _pressed
                  ? s.surfaceActive
                  : _hovered
                  ? s.surfaceHover
                  : Colors.transparent,
              borderRadius: m.radiusControl,
            ),
            child: Row(
              spacing: m.kSpace8,
              children: [
                if (icon != null)
                  DrawIcon(
                    icon,
                    // 宽度族：这一行不吃用户字号比例，理由和图标条一样
                    size: _kSidebarChildIconSize,
                    color: widget.selected ? s.accent : s.textSecondary,
                    trigger: StrokeTrigger.auto,
                    duration: _kRowStrokeDuration,
                  ),
                Expanded(
                  child: Text(
                    widget.item.route.sidebarLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: m.fontSize13,
                      fontWeight: widget.selected ? FontWeight.w500 : FontWeight.w400,
                      color: widget.selected ? s.textPrimary : s.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 侧边栏菜单项按钮（带选中指示条 + 悬停发光效果）
class _SidebarMenuItemButton extends StatefulWidget {
  final bool isSelected;
  final bool isExpanded;
  final VoidCallback onTap;
  final Widget child;

  const _SidebarMenuItemButton({
    required this.isSelected,
    required this.isExpanded,
    required this.onTap,
    required this.child,
  });

  @override
  State<_SidebarMenuItemButton> createState() => _SidebarMenuItemButtonState();
}

class _SidebarMenuItemButtonState extends State<_SidebarMenuItemButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      // 悬停到哪一行就描那一行的图标：事件源套在整行上，点在文字上也算这一行
      child: StrokeZone(
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedContainer(
            // 只有选中态抬升走单次过冲；hover 是高频反馈，仍走 fast，避免发黏。
            duration: widget.isSelected ? AppMotion.springSettle : AppMotion.fast,
            curve: widget.isSelected ? AppMotion.springCurve : AppMotion.standard,
            height: m.kSpace44,
            padding: EdgeInsets.symmetric(horizontal: m.kSpace4),
            decoration: BoxDecoration(
              // 选中项不再染一层品牌色，而是抬起成一张白卡：侧栏底就是画布色，
              // 白卡 + 1px 描边 + 一层极轻投影本身就是它的选中态。
              color: widget.isSelected
                  ? (s.isDark ? s.surfaceRaised : s.surface)
                  : _hovered
                  ? s.surfaceHover
                  : Colors.transparent,
              borderRadius: m.radiusControl,
              border: widget.isSelected
                  ? Border.all(
                      color: s.border.withValues(alpha: s.isDark ? 0.35 : 0.85),
                      width: scaleW(1),
                    )
                  : null,
              boxShadow: [
                if (widget.isSelected)
                  BoxShadow(
                    color: s.shadowKey,
                    blurRadius: scaleW(8),
                    offset: Offset(0, scaleW(2)),
                  ),
              ],
            ),
            child: Row(
              spacing: m.kSpace8,
              children: [
                if (widget.isExpanded)
                  AnimatedContainer(
                    duration: AppMotion.springSettle,
                    curve: AppMotion.springCurve,
                    width: scaleW(3),
                    height: widget.isSelected ? m.kSpace20 : 0,
                    decoration: BoxDecoration(
                      color: widget.isSelected ? s.accent : Colors.transparent,
                      borderRadius: BorderRadius.circular(scaleW(2)),
                    ),
                  ),
                Expanded(child: widget.child),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 侧边栏菜单项入场动画
class _SidebarEntranceAnimation extends StatefulWidget {
  final int index;
  final Widget child;

  const _SidebarEntranceAnimation({required this.index, required this.child});

  @override
  State<_SidebarEntranceAnimation> createState() => _SidebarEntranceAnimationState();
}

class _SidebarEntranceAnimationState extends State<_SidebarEntranceAnimation>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: AppMotion.emphasis);
    _animation = CurvedAnimation(parent: _controller, curve: AppMotion.decelerate);
    final delay = AppMotion.slow + AppMotion.entranceGap * widget.index;
    Future.delayed(delay, () {
      if (mounted) _controller.forward();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _animation,
      child: SlideTransition(
        position: Tween<Offset>(begin: const Offset(-0.2, 0), end: Offset.zero).animate(_animation),
        child: widget.child,
      ),
    );
  }
}

/// 移动端侧边栏组件（支持手势滑动）
class MobileSidebar extends StatefulWidget {
  final SidebarController controller;
  final double targetWidth;
  final Duration animationDuration;
  final bool isExpanded;
  final bool showExtends;
  final Widget Function(BuildContext) buildContent;
  final bool? isMobile;

  const MobileSidebar({
    super.key,
    required this.controller,
    required this.targetWidth,
    required this.animationDuration,
    required this.isExpanded,
    required this.showExtends,
    required this.buildContent,
    this.isMobile,
  });

  @override
  State<MobileSidebar> createState() => MobileSidebarState();
}

class MobileSidebarState extends State<MobileSidebar> {
  double _dragOffset = 0.0;
  bool _isDragging = false;

  DesktopScreenProvider get desktopScreen => getIt.get<DesktopScreenProvider>();

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    double sidebarLeft;
    double sidebarExpandScale = desktopScreen.sidebarExpandScale.value;
    if (_isDragging) {
      sidebarLeft = -widget.targetWidth + _dragOffset;
    } else if (widget.isExpanded) {
      sidebarLeft = 0;
    } else {
      sidebarLeft = -widget.targetWidth;
      sidebarExpandScale = 1;
    }

    double maskOpacity = 0.0;
    if (_isDragging) {
      maskOpacity = (_dragOffset / widget.targetWidth).clamp(0.0, 1.0);
      sidebarExpandScale = 1.0 - 0.1 * maskOpacity;
    } else if (widget.isExpanded) {
      maskOpacity = 1;
      sidebarExpandScale = 0.9;
    }

    if (sidebarExpandScale != desktopScreen.sidebarExpandScale.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        desktopScreen.sidebarExpandScale.value = sidebarExpandScale;
      });
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        return Stack(
          children: [
            if (!widget.isExpanded)
              Positioned(
                left: 0,
                top: 0,
                width: scaleW(12),
                height: scaleH(250),
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragStart: (details) {
                    if (Navigator.of(context).canPop()) return;
                    setState(() {
                      _isDragging = true;
                      _dragOffset = 0;
                    });
                  },
                  onHorizontalDragUpdate: (details) {
                    if (_isDragging) {
                      setState(() {
                        _dragOffset = (_dragOffset + details.delta.dx).clamp(
                          0.0,
                          widget.targetWidth,
                        );
                      });
                    }
                  },
                  onHorizontalDragEnd: (details) {
                    if (_isDragging) {
                      setState(() {
                        _isDragging = false;
                      });

                      final velocity = details.primaryVelocity ?? 0;
                      if (velocity > 300 || _dragOffset > widget.targetWidth * 0.3) {
                        widget.controller.openSidebar();
                      }

                      setState(() {
                        _dragOffset = 0;
                      });
                    }
                  },
                  child: Container(color: Colors.transparent),
                ),
              ),

            if (widget.isExpanded || _isDragging)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (widget.isExpanded && !_isDragging) {
                      widget.controller.closeSidebar();
                    }
                  },
                  child: AnimatedContainer(
                    duration: _isDragging ? Duration.zero : AppMotion.slow,
                    curve: AppMotion.standard,
                    color: s.scrim.withAlpha(((255 * maskOpacity) * 0.45).toInt()),
                  ),
                ),
              ),

            AnimatedPositioned(
              duration: _isDragging ? Duration.zero : widget.animationDuration,
              curve: AppMotion.standard,
              left: sidebarLeft,
              top: 0,
              bottom: 0,
              width: widget.targetWidth,
              child: GestureDetector(
                onHorizontalDragUpdate: (details) {
                  if (widget.isExpanded || _isDragging) {
                    setState(() {
                      if (!_isDragging) {
                        _isDragging = true;
                        _dragOffset = widget.targetWidth;
                      }
                      _dragOffset = (_dragOffset + details.delta.dx).clamp(0.0, widget.targetWidth);
                    });
                  }
                },
                onHorizontalDragEnd: (details) {
                  if (_isDragging) {
                    final velocity = details.primaryVelocity ?? 0;

                    setState(() {
                      _isDragging = false;
                    });

                    if (velocity < -300 || _dragOffset < widget.targetWidth * 0.5) {
                      widget.controller.closeSidebar();
                    } else if (velocity > 300 || _dragOffset > widget.targetWidth * 0.5) {
                      widget.controller.openSidebar();
                    }

                    setState(() {
                      _dragOffset = 0;
                    });
                  }
                },
                child: Container(
                  decoration: BoxDecoration(
                    // 这里不写 color：下一行的 gradient 会盖掉它，写了也不生效。
                    boxShadow: widget.isMobile != true
                        ? [
                            BoxShadow(
                              color: s.shadowKey.withAlpha(40),
                              blurRadius: AppTheme.metrics.kSpace24,
                              offset: Offset(AppTheme.metrics.kSpace2, 0),
                            ),
                            BoxShadow(
                              // 侧栏右缘那圈环境光：跟强调色同色相，不再是品牌紫
                              color: s.accent.withAlpha(12),
                              blurRadius: AppTheme.metrics.kSpace32,
                              offset: Offset(0, AppTheme.metrics.kSpace4),
                            ),
                          ]
                        : null,
                    gradient: AppTheme.sideBarTheme(
                      context,
                      // 有全局背景图时与桌面侧栏同档透出同一张图，其余场景保持浮层实心。
                      alpha:
                          getIt.isRegistered<DesktopScreenProvider>() &&
                              getIt<DesktopScreenProvider>()
                                  .globalBackgroundPath
                                  .value
                                  .isNotEmpty
                          ? WindowGlass.globalBackgroundAlpha
                          : 255,
                    ),
                    borderRadius: BorderRadius.only(
                      topRight: Radius.circular(scaleW(16)),
                      bottomRight: Radius.circular(scaleW(16)),
                    ),
                  ),
                  child: widget.buildContent(context),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
