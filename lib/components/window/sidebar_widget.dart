part of 'collapsible_sidebar.dart';

/// 可收起的侧边栏组件
class CollapsibleSidebar extends StatefulWidget {
  final List<SidebarGroup> groups;
  // 展开态宽度不在此处：它是用户可改的持久状态，归 SidebarController 管
  final double collapsedWidth;
  final Duration animationDuration;

  /// 业务内菜单内容；非空且页面启用时，左侧导航可切换显示它（如播放器播放列表）。
  final Widget? businessMenu;

  /// 业务内菜单切换标签。
  final String businessMenuTitle;

  /// 业务内菜单切换图标。
  final StrokeIcon businessMenuIcon;

  const CollapsibleSidebar({
    super.key,
    required this.groups,
    this.collapsedWidth = SidebarController.kCollapsedWidth,
    this.animationDuration = SidebarController.kWidthAnimation,
    this.businessMenu,
    this.businessMenuTitle = '菜单',
    this.businessMenuIcon = StrokeIcons.queueMusic,
  });

  @override
  State<CollapsibleSidebar> createState() => _CollapsibleSidebarState();
}

class _CollapsibleSidebarState extends State<CollapsibleSidebar>
    with SingleTickerProviderStateMixin {
  DesktopScreenProvider get desktopScreen => getIt.get<DesktopScreenProvider>();

  late final AnimationController _entranceController;
  late final Animation<double> _entranceAnimation;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(vsync: this, duration: AppMotion.entrance);
    _entranceAnimation = CurvedAnimation(parent: _entranceController, curve: AppMotion.decelerate);
    Future.delayed(AppMotion.base, () {
      if (mounted) {
        _entranceController.forward();
      }
    });
  }

  @override
  void dispose() {
    _entranceController.dispose();
    super.dispose();
  }

  void _navigateAndMaybeClose(SidebarController controller, String route) {
    controller.selectItem(route);
    goRouter.go(route, extra: kSidebarNavigationExtra);
    if (desktopScreen.isMobile.value) {
      controller.closeSidebar();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = Get.put(SidebarController());
    final s = AppSemantic.of(context);

    return Obx(() {
      final isExpanded = controller.isExpanded.value;
      final showExtends = controller.showExtends.value;
      final resizing = controller.resizing.value;
      final isHidden = controller.isHidden.value;
      // 侧栏不该吃掉整个窗口：窄窗时按窗口宽度设上限
      final maxWidth = math.min(
        scaleW(SidebarController.kMaxExpandedWidth),
        MediaQuery.sizeOf(context).width * 0.45,
      );
      final expandedPx = math.min(scaleW(controller.expandedWidth.value), maxWidth);
      // 跟手展开中：宽度就是指针拖出来的那个数，不掺动画
      final following = controller.following.value;
      final targetWidth = following
          ? math.min(scaleW(controller.followWidth.value), maxWidth)
          : isHidden
          ? 0.0
          : (isExpanded ? expandedPx : scaleW(widget.collapsedWidth));
      // 隐藏态必须清 padding/边框/子内容：0 宽里塞 6 的 padding 和 1 的描边
      // 会留一条幽灵发丝线。跟手拉出来之后这些又要回来，所以分开判。
      final chromeHidden = isHidden && !following;
      // 拖过最小展开宽（也就是往回拖会自动收起的那条线）：栏里的文字当场就该
      // 出来，而不是等松手才补齐
      final followExpanded =
          following &&
          !isExpanded &&
          controller.followWidth.value >= SidebarController.kMinExpandedWidth;
      // 在移动端分支前订阅，确保推进/退出带背景的详情页时浮层侧栏同步重建。
      final String globalBackgroundPath =
          getIt<DesktopScreenProvider>().globalBackgroundPath.value;

      if (desktopScreen.isMobile.value) {
        if (!controller._initializedMobile) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            controller.initMobileMode();
          });
        }

        final targetWidth = MediaQuery.of(context).size.width / 2;

        return MobileSidebar(
          controller: controller,
          targetWidth: targetWidth,
          animationDuration: widget.animationDuration,
          isExpanded: isExpanded,
          showExtends: showExtends,
          isMobile: desktopScreen.isMobile.value,
          buildContent: (context) => SafeArea(
            bottom: false,
            child: _buildSidebarContent(context, controller, isExpanded, showExtends),
          ),
        );
      }

      final isDark = s.isDark;

      return FadeTransition(
        opacity: _entranceAnimation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(-0.15, 0),
            end: Offset.zero,
          ).animate(_entranceAnimation),
          child: AnimatedContainer(
            // 跟手期间动画必须关掉，否则容器慢半拍、缝追不上手指
            duration: resizing || following ? Duration.zero : widget.animationDuration,
            curve: AppMotion.standard,
            width: targetWidth,
            // 侧栏贴住窗口左/上/下边缘，圆角交给 macOS 的窗口蒙版去裁（实测内容
            // 层确实会被裁），这样两个圆角天然一致。原来的 margin+radius12 浮卡
            // 比窗口角（实测半径约 19pt）更方，两条弧在角上会分叉露出底下的振动层。
            padding: chromeHidden
                ? EdgeInsets.zero
                : EdgeInsets.only(
                    left: AppTheme.metrics.kSpace6,
                    top: AppTheme.metrics.kSpace6,
                    bottom: AppTheme.metrics.kSpace6,
                  ),
            decoration: BoxDecoration(
              // 这里原来还写了 color: colorScheme.surface，但 BoxDecoration 里
              // gradient 会盖掉 color，那行是不生效的，删掉免得误以为侧栏必须是不透明。
              // 原来还有一圈 boxShadow：贴边之后阴影左侧被窗口裁掉、右侧被同一行
              // 里后画的内容区盖住，已经完全不可见，所以删掉。
              gradient: AppTheme.sideBarTheme(
                context,
                // macOS 下留透明度，让原生 behindWindow 振动层透出来形成磨砂；
                // 其它平台没有这一层，保持实心否则直接透出桌面。
                // 165 实测会把振动层的背景细节压平（侧栏 sd 0.36，且完全不跟壁纸
                // 变色），降到 120 后侧栏底色会随壁纸走暖，透出感才成立。
                // 深浅色不对称：浅色玻璃压在亮壁纸上对比余量大，深色玻璃压在亮
                // 壁纸上会被提亮到中灰、浅色字只剩 2.8:1，所以深色主题取值更高。
                alpha: globalBackgroundPath.isNotEmpty
                    ? WindowGlass.globalBackgroundAlpha
                    : (WindowGlass.sidebar ? (isDark ? 175 : 120) : 255),
              ),
              // 只剩右侧一条发丝分隔线：四周描边在贴边布局下会被窗口蒙版裁掉半截
              // 线宽固定 1，不吃窗口缩放——缩放后不足 1 物理像素会被抗锯齿冲淡。
              border: chromeHidden ? null : Border(right: BorderSide(color: s.glassBorder)),
            ),
            child: chromeHidden
                ? const SizedBox.shrink()
                : _buildFittedContent(
                    context,
                    controller,
                    isExpanded: isExpanded || followExpanded,
                    showExtends: showExtends || followExpanded,
                    transient: following || isHidden,
                  ),
          ),
        ),
      );
    });
  }

  /// 侧栏内容的排版宽度下限：不足就按下限排版再用 ClipRect 裁出可见的一截。
  /// 拖拽拉出和宽度动画的中间帧都会路过"比内容固有宽更窄"的宽度，直接按
  /// 真实宽排版就是满屏 RenderFlex overflowed；窄时只露左半截、拖宽自然全
  /// 露出来。静止态不掺和：收起态图标条按自身宽度自然排版，中轴才不会挪。
  Widget _buildFittedContent(
    BuildContext context,
    SidebarController controller, {
    required bool isExpanded,
    required bool showExtends,
    required bool transient,
  }) {
    // 6 的左 padding 要一并扣掉：容器给内容的真实宽就是栏宽减它，
    // 下限按"栏宽"算会在刚好贴合的那一刻误判成窄、白白裁一刀。
    final floorPx = isExpanded
        ? scaleW(SidebarController.kMinExpandedWidth) - AppTheme.metrics.kSpace6
        : transient
        ? scaleW(widget.collapsedWidth) - AppTheme.metrics.kSpace6
        : null;
    final content = _buildSidebarContent(context, controller, isExpanded, showExtends);
    if (floorPx == null) {
      return content;
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= floorPx) {
          return content;
        }
        final height = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : MediaQuery.sizeOf(context).height;
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: floorPx,
            maxWidth: floorPx,
            minHeight: height,
            maxHeight: height,
            child: content,
          ),
        );
      },
    );
  }

  /// 构建侧边栏内容
  Widget _buildSidebarContent(
    BuildContext context,
    SidebarController controller,
    bool isExpanded,
    bool showExtends,
  ) {
    if (desktopScreen.isMobile.value) {
      isExpanded = true;
      showExtends = true;
    }

    final hasBusiness = widget.businessMenu != null && controller.businessMenuAvailable.value;
    final showBusiness = hasBusiness && controller.businessMenuActive.value;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // 原生红黄绿常驻窗口左上角，这里留等大空白，保证撤销自绘后头部不位移。
        // 窄窗也照留：原生灯不会因为窗口变窄就消失，丢掉占位只会让它压住头部。
        if (Platform.isMacOS)
          Padding(
            padding: EdgeInsets.only(
              top: AppTheme.metrics.kSpace8,
              left: isExpanded ? AppTheme.metrics.kSpace8 : 0,
            ),
            child: const MacWindowButtonsReserve(),
          ),

        _buildHeader(context, controller, isExpanded),

        if (hasBusiness && isExpanded)
          _SidebarBusinessSwitch(
            businessTitle: widget.businessMenuTitle,
            businessIcon: widget.businessMenuIcon,
            active: showBusiness,
            onMain: () => controller.setBusinessMenuActive(false),
            onBusiness: () => controller.setBusinessMenuActive(true),
          ),

        if (hasBusiness && !isExpanded)
          _SidebarRailModeSwitch(
            active: showBusiness,
            businessTitle: widget.businessMenuTitle,
            businessIcon: widget.businessMenuIcon,
            onMain: () => controller.setBusinessMenuActive(false),
            onBusiness: () => controller.setBusinessMenuActive(true),
          ),

        Expanded(
          child: AnimatedSwitcher(
            duration: AppMotion.slow,
            reverseDuration: AppMotion.base,
            switchInCurve: AppMotion.decelerate,
            switchOutCurve: AppMotion.accelerate,
            layoutBuilder: (current, previous) => Stack(
              fit: StackFit.expand,
              alignment: Alignment.topLeft,
              children: [...previous, ?current],
            ),
            transitionBuilder: (child, animation) {
              final business = child.key == const ValueKey('sidebar-business-menu');
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: Offset(business ? 0.08 : -0.08, 0),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              );
            },
            child: _buildSidebarPanel(
              context,
              controller,
              isExpanded,
              showExtends,
              showBusiness: showBusiness,
            ),
          ),
        ),
      ],
    );
  }

  /// 构建当前菜单面板：主导航或业务内菜单，由外层 AnimatedSwitcher 做切换过渡。
  Widget _buildSidebarPanel(
    BuildContext context,
    SidebarController controller,
    bool isExpanded,
    bool showExtends, {
    required bool showBusiness,
  }) {
    if (showBusiness && isExpanded && widget.businessMenu != null) {
      return KeyedSubtree(
        key: const ValueKey('sidebar-business-menu'),
        child: widget.businessMenu!,
      );
    }
    if (showBusiness) {
      return KeyedSubtree(
        key: const ValueKey('sidebar-business-rail'),
        child: _SidebarCollapsedBusinessPanel(
          title: widget.businessMenuTitle,
          icon: widget.businessMenuIcon,
          onExpand: controller.openSidebar,
        ),
      );
    }
    return KeyedSubtree(
      key: const ValueKey('sidebar-main-menu'),
      child: Column(
        children: [
          Expanded(child: _buildScrollableMenuList(context, controller, isExpanded, showExtends)),
          _buildBottomMenu(context, controller, isExpanded, showExtends),
        ],
      ),
    );
  }

  /// 构建侧边栏头部：产品身份位 + 折叠开关
  ///
  /// 展开态是一条 Row（字标在左、把手在右）；收起态只留 logo 一枚，居中放，
  /// 和上面的窗口灯、下面的图标条对齐到同一条中轴。
  /// 收起态不再画展开把手：那一格交给 logo 当身份位，展开改用左缘指示条
  /// （[SidebarController.cycleVisibility] 的 展开→收起→隐藏 三态循环）。
  /// 展开↔收起之间不换 Column/Row 结构，整条头部才不会重排。
  Widget _buildHeader(BuildContext context, SidebarController controller, bool isExpanded) {
    if (desktopScreen.isMobile.value) {
      return const SizedBox.shrink();
    }

    final m = AppTheme.metrics;

    return AnimatedContainer(
      duration: widget.animationDuration,
      curve: AppMotion.standard,
      padding: EdgeInsets.symmetric(horizontal: m.kSpace8, vertical: m.kSpace8),
      // 侧栏头部也当标题栏用：Windows 没有系统标题栏兜底，而栏顶这一条正是
      // macOS 三颗灯所在的位置，用户会本能地抓这里拖窗口。只旁听指针、不抢
      // 手势，logo 的「回概览」和右侧把手照常点；真的拖起来了才交给系统。
      child: WindowDragRegion(
        doubleTapToMaximize: false,
        child: Row(
          // 收起态把 logo 和上面的灯、下面的图标条对齐到同一条中轴；展开态才是"字标在左、把手在右"
          mainAxisAlignment: isExpanded ? MainAxisAlignment.start : MainAxisAlignment.center,
          children: [
            const _SidebarLogo(),
            if (isExpanded) Expanded(child: SizedBox(width: m.kSpace4)),
            if (isExpanded)
              StrokeIconButton(
                // 展开/收起是同一支笔换字形：旧的擦回去、新的描出来，比硬切更能读出"栏宽变了"
                StrokeIcons.assetSidebarOpen,
                size: scaleW(22),
                onTap: controller.toggleSidebar,
                color: Theme.of(context).iconTheme.color,
                semanticLabel: '收起侧栏',
              ),
          ],
        ),
      ),
    );
  }

  /// 构建可滚动的菜单列表
  Widget _buildScrollableMenuList(
    BuildContext context,
    SidebarController controller,
    bool isExpanded,
    bool showExtends,
  ) {
    final scrollableGroups = widget.groups
        .take(widget.groups.length - 1)
        .where((group) => group.permission == null || RoleManager.canAccess(group.permission!))
        .toList();

    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: ListView.builder(
        padding: EdgeInsets.symmetric(vertical: AppTheme.metrics.kSpace8),
        itemCount: scrollableGroups.length,
        itemBuilder: (context, groupIndex) {
          final group = scrollableGroups[groupIndex];
          return _SidebarEntranceAnimation(
            index: groupIndex,
            child: _buildGroup(context, controller, group, isExpanded, showExtends),
          );
        },
      ),
    );
  }

  /// 构建底部固定菜单
  Widget _buildBottomMenu(
    BuildContext context,
    SidebarController controller,
    bool isExpanded,
    bool showExtends,
  ) {
    if (widget.groups.isEmpty) return const SizedBox.shrink();

    final bottomGroup = widget.groups.last;
    if (bottomGroup.permission != null && !RoleManager.canAccess(bottomGroup.permission!)) {
      return const SizedBox.shrink();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace16),
          child: Divider(
            height: scaleW(1),
            thickness: AppTheme.metrics.strokeUltraThin,
            color: AppSemantic.of(context).hairline,
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(vertical: AppTheme.metrics.kSpace8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (final item in bottomGroup.items) ...[
                _buildMenuItem(context, controller, item, isExpanded, showExtends),
                // 节点切换固定跟在「关于」下方；没有配置远程节点时组件内部自动不占位
                if (item.route.location == '/about')
                  SidebarNodeSelector(isExpanded: isExpanded, showExtends: showExtends),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// 构建分组
  Widget _buildGroup(
    BuildContext context,
    SidebarController controller,
    SidebarGroup group,
    bool isExpanded,
    bool showExtends,
  ) {
    final s = AppSemantic.of(context);

    return Obx(() {
      final bool isCollapsed = controller.isGroupCollapsed(group.id);

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (group.title != null && isExpanded)
            InkWell(
              onTap: () => controller.toggleGroupCollapsed(group.id),
              borderRadius: AppTheme.metrics.radius6,
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: AppTheme.metrics.kSpace14,
                  vertical: AppTheme.metrics.kSpace6,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        group.title!,
                        style: TextStyle(
                          fontSize: AppTheme.metrics.fontSize11,
                          color: s.textTertiary,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.none,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                    AnimatedRotation(
                      turns: isCollapsed ? -0.25 : 0,
                      duration: AppMotion.base,
                      curve: AppMotion.standard,
                      child: DrawIcon(
                        StrokeIcons.expandMore,
                        size: AppTheme.metrics.iconSize14,
                        color: s.textTertiary,
                        trigger: StrokeTrigger.appear,
                      ),
                    ),
                  ],
                ),
              ),
            ),

          if (group.title != null && !isExpanded)
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: AppTheme.metrics.kSpace16,
                vertical: AppTheme.metrics.kSpace8,
              ),
              child: Divider(
                height: AppTheme.metrics.kSpace1,
                thickness: AppTheme.metrics.strokeUltraThin,
                color: s.hairline,
              ),
            ),

          AnimatedSize(
            duration: AppMotion.base,
            curve: AppMotion.standard,
            alignment: Alignment.topCenter,
            child: isCollapsed && isExpanded
                ? const SizedBox.shrink()
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: group.items
                        .asMap()
                        .entries
                        .map(
                          (entry) => _buildMenuItem(
                            context,
                            controller,
                            entry.value,
                            isExpanded,
                            showExtends,
                          ),
                        )
                        .toList(),
                  ),
          ),
        ],
      );
    });
  }
}
