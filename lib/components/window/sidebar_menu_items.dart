part of 'collapsible_sidebar.dart';

/// 侧栏菜单项构建（主导航/子项），拆出以控制单文件规模。
extension _SidebarMenuItemBuilders on _CollapsibleSidebarState {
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
