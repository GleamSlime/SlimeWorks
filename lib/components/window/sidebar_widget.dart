part of 'collapsible_sidebar.dart';

/// 可收起的侧边栏组件
class CollapsibleSidebar extends StatefulWidget {
  final List<SidebarGroup> groups;
  // 展开态宽度不在此处：它是用户可改的持久状态，归 SidebarController 管
  final double collapsedWidth;
  final Duration animationDuration;

  const CollapsibleSidebar({
    super.key,
    required this.groups,
    this.collapsedWidth = SidebarController.kCollapsedWidth,
    this.animationDuration = SidebarController.kWidthAnimation,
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

        Expanded(child: _buildScrollableMenuList(context, controller, isExpanded, showExtends)),

        _buildBottomMenu(context, controller, isExpanded, showExtends),
      ],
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
              child: Divider(height: 1, thickness: AppTheme.metrics.strokeUltraThin, color: s.hairline),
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

  /// 构建菜单项
  Widget _buildMenuItem(
    BuildContext context,
    SidebarController controller,
    SidebarMenuItem item,
    bool isExpanded,
    bool showExtends,
  ) {
    return Obx(() {
      final isSelected = controller.selectedRoute.value == item.route.location;
      final isItemExpanded = controller.isItemExpanded(item.route.title);
      final s = AppSemantic.of(context);

      return Container(
        decoration: isExpanded
            ? null
            : BoxDecoration(
                color: isItemExpanded ? s.surfaceHover : Colors.transparent,
                border: isItemExpanded ? Border.all(width: AppTheme.metrics.strokeHairline, color: s.hairline) : null,
              ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: isExpanded ? AppTheme.metrics.kSpace10 : AppTheme.metrics.kSpace12,
                vertical: AppTheme.metrics.kSpace2,
              ),
              child: _SidebarMenuItemButton(
                isSelected: isSelected,
                isExpanded: isExpanded,
                onTap: () {
                  if (item.hasChildren) {
                    // 图标条上没有行尾箭头，整行仍只负责展开/收起
                    if (!isExpanded) {
                      controller.toggleItemExpanded(item.route.title);
                      return;
                    }
                    // 父项本身就是页面：点行进页面并保证展开，
                    // 折叠交给行尾箭头，别把登录/首页这类唯一入口锁死在展开动作里
                    if (!controller.isItemExpanded(item.route.title)) {
                      controller.toggleItemExpanded(item.route.title);
                    }
                  }
                  _navigateAndMaybeClose(controller, item.route.location);
                },
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // 展开箭头在行的**右端**，不在行首：行首那一格是图标和
                    // 选中指示条的位置，再塞一个箭头会先撞车，读起来也像两列。
                    if (isExpanded && item.hasChildren)
                      Positioned(
                        right: 0,
                        top: 0,
                        bottom: 0,
                        child: Center(
                          // 箭头只管折叠/展开；整行点击是"进页面"，两者分开
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () =>
                                controller.toggleItemExpanded(item.route.title),
                            child: Padding(
                              padding: EdgeInsets.all(AppTheme.metrics.kSpace6),
                              child: AnimatedRotation(
                                duration: AppMotion.slow,
                                curve: AppMotion.decelerate,
                                // 收合时 ›、展开时 ⌄。和分组标题那枚箭头是同一个图形，
                                // 用整支箭头（带杆）会读成"往下跳"而不是"这一组有子项"。
                                turns: isItemExpanded ? 0 : -0.25,
                                child: DrawIcon(
                                  StrokeIcons.expandMore,
                                  size: AppTheme.metrics.fontSize13,
                                  color: s.textTertiary,
                                  trigger: StrokeTrigger.appear,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (item.route.sidebarIcon != null)
                          isExpanded
                              ? AnimatedContainer(
                                  duration: AppMotion.base,
                                  curve: AppMotion.standard,
                                  padding: EdgeInsets.all(AppTheme.metrics.kSpace4),
                                  decoration: BoxDecoration(
                                    color: isSelected ? s.accentContainer : Colors.transparent,
                                    borderRadius: AppTheme.metrics.radius8,
                                  ),
                                  child: DrawIcon(
                                    item.route.sidebarIcon!,
                                    size: AppTheme.metrics.fontSize18,
                                    color: isSelected ? s.accent : s.textPrimary,
                                    duration: _kRowStrokeDuration,
                                  ),
                                )
                              : Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    AnimatedContainer(
                                      duration: AppMotion.base,
                                      curve: AppMotion.standard,
                                      // 内边距只到 kSpace4：这一格横向只余 32 设计像素，
                                      // 图标 18 再加两侧各 4 就已经贴边，再给就撑破
                                      padding: EdgeInsets.all(AppTheme.metrics.kSpace4),
                                      decoration: BoxDecoration(
                                        color: isSelected && isExpanded
                                            ? s.accentContainer
                                            : Colors.transparent,
                                        borderRadius: AppTheme.metrics.radius8,
                                      ),
                                      child: DrawIcon(
                                        item.route.sidebarIcon!,
                                        // 和展开态同一档，且必须留在宽度族：
                                        // fontSize22 走的是字号族，还要再乘用户调的
                                        // 字号比例——栏宽不动、图标跟着字体长，
                                        // 比例不是 1 就把这一行顶破
                                        size: _kSidebarIconSize,
                                        color: isSelected ? s.accent : s.textTertiary,
                                        duration: _kRowStrokeDuration,
                                      ),
                                    ),
                                    if (item.route.sidebarBadgeWidget(context) != null)
                                      Positioned(
                                        right: AppTheme.metrics.kSpace2,
                                        top: AppTheme.metrics.kSpace2,
                                        child: item.route.sidebarBadgeWidget(context)!,
                                      ),
                                  ],
                                ),
                        if (isExpanded && showExtends)
                          Expanded(
                            child: AnimatedOpacity(
                              duration: AppMotion.base,
                              curve: AppMotion.standard,
                              opacity: showExtends ? 1.0 : 0.0,
                              child: ClipRect(
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    SizedBox(width: AppTheme.metrics.kSpace8),
                                    Expanded(
                                      child: Text(
                                        item.route.sidebarLabel,
                                        style: TextStyle(
                                          fontSize: AppTheme.metrics.fontSize13,
                                          fontWeight: isSelected
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                          color: isSelected ? s.accentText : s.textPrimary,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                        softWrap: false,
                                        maxLines: 1,
                                      ),
                                    ),
                                    if (item.route.sidebarBadgeCount != null)
                                      _trailing(
                                        Container(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: AppTheme.metrics.kSpace6,
                                            vertical: AppTheme.metrics.kSpace2,
                                          ),
                                          constraints: BoxConstraints(
                                            minWidth: AppTheme.metrics.kSpace18,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isSelected ? s.accentContainer : s.surfaceHover,
                                            borderRadius: AppTheme.metrics.radius8,
                                          ),
                                          child: Text(
                                            item.route.sidebarBadgeCount.toString(),
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              fontSize: AppTheme.metrics.fontSize9,
                                              fontWeight: FontWeight.w600,
                                              color: isSelected ? s.accentText : s.textSecondary,
                                            ),
                                            maxLines: 1,
                                          ),
                                        ),
                                      ),
                                    if (item.route.sidebarBadgeWidget(context) != null)
                                      _trailing(
                                        Padding(
                                          padding: EdgeInsets.only(left: AppTheme.metrics.kSpace4),
                                          child: item.route.sidebarBadgeWidget(context)!,
                                        ),
                                      ),
                                    if (item.route.sidebarStatusWidget(context) != null)
                                      _trailing(
                                        Padding(
                                          padding: EdgeInsets.only(left: AppTheme.metrics.kSpace4),
                                          child: item.route.sidebarStatusWidget(context)!,
                                        ),
                                      ),
                                    // 给行末的展开箭头让出横向空间，否则长标签会钻到箭头底下
                                    if (item.hasChildren)
                                      SizedBox(width: AppTheme.metrics.kSpace20),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            if (item.hasChildren)
              AnimatedSize(
                duration: AppMotion.slow,
                curve: AppMotion.decelerate,
                alignment: Alignment.topCenter,
                child: !isItemExpanded
                    ? const SizedBox.shrink()
                    : isExpanded && showExtends
                    ? TreeConnector(
                        // 竖干在父项图标下方起，横枝把每个子项接到竖干上：
                        // 一族的关系靠线成立，不靠缩进猜。
                        childCount: item.children!.length,
                        rowHeight: _kChildRowHeight,
                        spacing: AppTheme.metrics.kSpace2,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          spacing: AppTheme.metrics.kSpace2,
                          children: [
                            for (final child in item.children!)
                              _SidebarChildItem(
                                item: child,
                                selected: controller.selectedRoute.value == child.route.location,
                                onTap: () =>
                                    _navigateAndMaybeClose(controller, child.route.location),
                              ),
                            SizedBox(height: AppTheme.metrics.kSpace4),
                          ],
                        ),
                      )
                    : Column(
                        // 图标条太窄，画不出竖干；子项仍逐条排在父项下面
                        mainAxisSize: MainAxisSize.min,
                        spacing: AppTheme.metrics.kSpace4,
                        children: [
                          for (final child in item.children!)
                            _buildCollapsedChildItem(context, controller, child),
                          SizedBox(height: AppTheme.metrics.kSpace4),
                        ],
                      ),
              ),
          ],
        ),
      );
    });
  }

  /// 行尾那簇附加内容（计数徽章 / 状态点 / 版本字）
  ///
  /// 它们内部全是字号族，字号比例拉到 2 倍时固有宽度能吃完整行宽，而这一行的宽
  /// 只由侧栏宽决定——族不同就压不动。统一钉在宽度族的上限里再裁：宁可截一段，
  /// 不许顶破。
  Widget _trailing(Widget child) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: AppTheme.metrics.kSpace56),
      child: ClipRect(child: child),
    );
  }

  /// 构建收起状态下的子菜单项
  Widget _buildCollapsedChildItem(
    BuildContext context,
    SidebarController controller,
    SidebarMenuItem item,
  ) {
    return Obx(() {
      final isSelected = controller.selectedRoute.value == item.route.location;
      final s = AppSemantic.of(context);

      return Material(
        color: Colors.transparent,
        child: StrokeZone(
          // 整行都是命中区，点在文字上也该让图标描一次
          child: InkWell(
            onTap: () {
              _navigateAndMaybeClose(controller, item.route.location);
            },
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.transparent,
            borderRadius: AppTheme.metrics.radius12,
            hoverColor: s.surfaceHover,
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: AppTheme.metrics.kSpace12,
                vertical: AppTheme.metrics.kSpace10,
              ),
              decoration: BoxDecoration(
                borderRadius: AppTheme.metrics.radius12,
                color: isSelected ? s.accentContainer : Colors.transparent,
              ),
              child: Tooltip(
                message: item.route.sidebarLabel,
                child: DrawIcon(
                  item.route.sidebarIcon!,
                  // 和展开态的子项同一档：这一列上下吃的都是外层 kSpace12 + 内层 kSpace12，
                  // 图标 22 时子项比顶层还贴边，收到 16 才留得住呼吸
                  size: _kSidebarChildIconSize,
                  color: isSelected ? s.accent : null,
                  // auto：悬停进这一格和按下都描一次，事件源是包住整行的 StrokeZone
                  trigger: StrokeTrigger.auto,
                  duration: _kRowStrokeDuration,
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}
