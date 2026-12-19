part of 'collapsible_sidebar.dart';

/// 侧边栏菜单项
class SidebarMenuItem {
  final AppRouteData route;
  final List<SidebarMenuItem>? children;

  const SidebarMenuItem({required this.route, this.children});

  bool get hasChildren => children != null && children!.isNotEmpty;
}

/// 侧边栏分组
class SidebarGroup {
  final String id;
  final String? title;
  final List<SidebarMenuItem> items;
  final int? sort;
  final String? icon;
  final Permission? permission;

  const SidebarGroup({
    required this.id,
    this.title,
    required this.items,
    this.icon,
    this.permission,
    this.sort,
  });
}

/// 侧边栏控制器
class SidebarController extends GetxController {
  // 侧边栏是否展开
  final RxBool isExpanded = isDesktop ? true.obs : false.obs;

  // 隐藏态：整条栏不占宽度，只剩内容区左缘那根指示条
  final RxBool isHidden = false.obs;

  /// 当前页面是否提供业务内菜单（如播放器播放列表）。
  final RxBool businessMenuAvailable = false.obs;

  /// 左侧导航是否正在展示业务内菜单；false 表示展示全局主导航。
  final RxBool businessMenuActive = false.obs;

  // 进"默认隐藏页"之前的显示状态（展开/收起），离开时按它恢复
  bool _lastVisibleExpanded = isDesktop;
  bool _routeForcedHidden = false;

  // 侧边栏扩展内容是否显示
  final RxBool showExtends = true.obs;

  // 当前选中的菜单路由（参数化详情会归一化到可见的父模块）
  final RxString selectedRoute = ''.obs;

  // 当前真实 URL，供面包屑等需要完整路由层级的 UI 使用。
  final RxString currentLocation = ''.obs;

  // 各个菜单项的展开状态 (使用label作为key)
  final RxMap<String, bool> expandedItems = <String, bool>{}.obs;

  // 各分组的折叠状态 (使用group.id作为key，true=折叠)
  final RxMap<String, bool> collapsedGroups = <String, bool>{}.obs;

  // ── 展开态宽度（可拖拽）──
  // 存的是设计稿像素，渲染时仍走 scaleW，窄窗自动收缩的行为不变。
  static const double kDefaultExpandedWidth = 240;
  static const double kMinExpandedWidth = 160;
  static const double kMaxExpandedWidth = 420;

  /// 侧栏宽度动画时长：文字揭示要等它跑完，两处必须共用同一个值
  static const Duration kWidthAnimation = AppMotion.slow;

  static const String _prefExpandedWidth = 'sidebar.expandedWidth';

  final RxDouble expandedWidth = kDefaultExpandedWidth.obs;

  // 拖拽中：宽度动画要关掉，否则容器慢半拍、缝追不上手指
  final RxBool resizing = false.obs;

  @override
  void onInit() {
    super.onInit();
    _loadExpandedWidth();
  }

  Future<void> _loadExpandedWidth() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getDouble(_prefExpandedWidth);
    if (saved != null && saved >= kMinExpandedWidth && saved <= kMaxExpandedWidth) {
      expandedWidth.value = saved;
    }
  }

  Future<void> _saveExpandedWidth() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_prefExpandedWidth, expandedWidth.value);
  }

  void beginResize() {
    resizing.value = true;
    if (!isExpanded.value) _beginFollow();
  }

  // ── 收起/隐藏态起拖：跟手展开 ──
  // 过去往右拖一下等于点了展开，整条栏"啪"地弹到全宽，和手上的位移对不上。
  // 现在拖拽期间栏宽直接跟着指针走：拖过图标条宽当场离开隐藏态，拖回它以下
  // 当场进隐藏态；拖过最小展开宽文字就地出现；松手按进度决定展开还是弹回。
  static const double kCollapsedWidth = 75;
  final RxBool following = false.obs;
  final RxDouble followWidth = 0.0.obs;

  void _beginFollow() {
    following.value = true;
    followWidth.value = isHidden.value ? 0 : kCollapsedWidth;
  }

  /// [deltaLogical] 是指针的横向位移（逻辑像素），这里换算回设计稿像素
  void resizeBy(double deltaLogical) {
    final ratio = scaleW(100) / 100;
    if (!isExpanded.value) {
      if (!following.value) _beginFollow();
      followWidth.value = (followWidth.value + deltaLogical / ratio).clamp(0.0, kMaxExpandedWidth);
      _syncHiddenWithFollowWidth();
      return;
    }
    final next = (expandedWidth.value + deltaLogical / ratio).clamp(
      kMinExpandedWidth,
      kMaxExpandedWidth,
    );
    if (next <= kMinExpandedWidth) {
      _collapseByResize();
      return;
    }
    expandedWidth.value = next;
  }

  /// 隐藏态跟着拖拽宽度就地翻转，不等松手：
  /// 拖过图标条宽等于把栏拉回可见态，拖回图标条宽以下直接进隐藏态——
  /// 手上的位移和栏的状态始终一一对应。
  void _syncHiddenWithFollowWidth() {
    if (isHidden.value) {
      if (followWidth.value >= kCollapsedWidth) {
        _routeForcedHidden = false;
        isHidden.value = false;
      }
    } else if (followWidth.value < kCollapsedWidth) {
      hideSidebar();
    }
  }

  void endResize() {
    resizing.value = false;
    if (following.value) {
      following.value = false;
      // 过半才认：拖到最小展开宽的六成算"要展开"，往回弹是手滑
      if (followWidth.value >= kMinExpandedWidth * 0.6) {
        // 落点宽直接接手跟手宽：松手瞬间不许跳
        expandedWidth.value = followWidth.value.clamp(kMinExpandedWidth, kMaxExpandedWidth);
        _routeForcedHidden = false;
        isHidden.value = false;
        openSidebar();
        _saveExpandedWidth();
      }
      return;
    }
    _saveExpandedWidth();
  }

  /// 拖到最窄就自动收成图标条
  ///
  /// 宽度同时回到默认值：肯一路拖到最窄的人是想要它收起来，不是想要一条
  /// 160 的窄栏，下次展开给他一条正常的。
  void _collapseByResize() {
    // 收这一刻要把动画打开，否则整条侧栏是瞬间弹没而不是收起来
    resizing.value = false;
    expandedWidth.value = kDefaultExpandedWidth;
    toggleSidebar();
    _saveExpandedWidth();
  }

  // 是否已初始化为移动端模式
  bool _initializedMobile = false;

  /// 切换侧边栏展开/收起状态
  void toggleSidebar() async {
    isExpanded.value = !isExpanded.value;

    if (isExpanded.value) {
      await Future.delayed(SidebarController.kWidthAnimation);
      showExtends.value = true;
    } else {
      showExtends.value = false;
    }
  }

  void openSidebar() async {
    if (!isExpanded.value) {
      isExpanded.value = true;
      await Future.delayed(SidebarController.kWidthAnimation);
      showExtends.value = true;
    }
  }

  /// 关闭侧边栏（移动端使用）
  void closeSidebar() {
    if (isExpanded.value) {
      showExtends.value = false;
      isExpanded.value = false;
    }
  }

  /// 进入隐藏态：整条栏收到 0 宽，只剩内容区左缘的指示条
  void hideSidebar() {
    if (isHidden.value) return;
    // 路由强制隐藏时不许覆盖记忆：_routeForcedHidden 置位就是"已经记过了"
    if (!_routeForcedHidden) _lastVisibleExpanded = isExpanded.value;
    showExtends.value = false;
    isExpanded.value = false;
    isHidden.value = true;
  }

  /// 退出隐藏态，回到之前记着的显示状态
  void _revealSidebar({bool? expanded}) {
    if (!isHidden.value) return;
    isHidden.value = false;
    if (expanded ?? _lastVisibleExpanded) {
      openSidebar();
    }
  }

  /// 指示条的三态循环：展开 → 收起 → 隐藏 → 展开
  void cycleVisibility() {
    if (isHidden.value) {
      _routeForcedHidden = false;
      _revealSidebar(expanded: true);
    } else if (isExpanded.value) {
      toggleSidebar();
    } else {
      _routeForcedHidden = false;
      hideSidebar();
    }
  }

  /// 路由切换时对齐显示状态：默认隐藏页强制隐藏，回到普通页恢复进页前的状态。
  /// 用户在普通页手动隐藏的意图不被恢复——只有"页面逼的"才在离开时还原。
  void applyVisibilityForPath(String path, {required bool defaultHidden}) {
    if (defaultHidden) {
      if (!isHidden.value) {
        _lastVisibleExpanded = isExpanded.value;
        _routeForcedHidden = true;
        hideSidebar();
      }
    } else if (_routeForcedHidden && isHidden.value) {
      _routeForcedHidden = false;
      _revealSidebar();
    }
  }

  /// 初始化为移动端模式（默认收起）
  void initMobileMode() {
    if (!_initializedMobile) {
      _initializedMobile = true;
      isExpanded.value = false;
      showExtends.value = false;
    }
  }

  final RxBool isTest = false.obs;

  /// 同步业务内菜单可用性：进入双菜单页面自动切到业务菜单，离开后回到主导航。
  void syncBusinessMenuAvailability(bool available) {
    if (businessMenuAvailable.value == available) return;
    businessMenuAvailable.value = available;
    businessMenuActive.value = available;
  }

  /// 显式切换主导航 / 业务内菜单；页面未提供业务菜单时保持主导航。
  void setBusinessMenuActive(bool active) {
    businessMenuActive.value = businessMenuAvailable.value && active;
  }

  /// 在主导航与业务内菜单之间切换。
  void toggleBusinessMenu() {
    if (!businessMenuAvailable.value) return;
    businessMenuActive.value = !businessMenuActive.value;
  }

  /// 切到业务内菜单并保证侧栏可见且展开，供播放条等入口直达。
  void revealBusinessMenu() {
    if (!businessMenuAvailable.value) return;
    businessMenuActive.value = true;
    if (isHidden.value) {
      _routeForcedHidden = false;
      _revealSidebar(expanded: true);
    } else if (!isExpanded.value) {
      openSidebar();
    }
  }

  /// 选择菜单项。空路径表示当前页不属于主导航，不保留旧高亮。
  void selectItem(String? route) {
    selectedRoute.value = route ?? '';
  }

  /// 将真实 URL 归一化为侧栏实际展示的选中项；未知/独立页面保持无选中。
  void syncLocation(String location, {bool remoteMode = false}) {
    currentLocation.value = location;
    selectItem(
      AppRoutes.sidebarSelectionForLocation(
        location,
        remoteMode: remoteMode,
      ),
    );
  }

  /// 切换菜单项的展开状态
  void toggleItemExpanded(String itemLabel) {
    expandedItems[itemLabel] = !(expandedItems[itemLabel] ?? false);
  }

  /// 检查菜单项是否展开
  bool isItemExpanded(String itemLabel) {
    return expandedItems[itemLabel] ?? false;
  }

  /// 切换分组的折叠/展开状态
  void toggleGroupCollapsed(String groupId) {
    collapsedGroups[groupId] = !(collapsedGroups[groupId] ?? false);
  }

  /// 检查分组是否折叠
  bool isGroupCollapsed(String groupId) {
    return collapsedGroups[groupId] ?? false;
  }
}

/// 挂在内容区左缘的侧栏把手
///
/// 放在内容区而不是侧栏里：Row 里后画的盖先画的，把手贴在侧栏右缘上会被
/// 内容区吃掉半截，缩回侧栏内侧又会被那条滚动条压住——两边都不干净，
/// 只有内容区这一侧是没人挡的。
class SidebarResizeStrip extends StatelessWidget {
  const SidebarResizeStrip({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = Get.find<SidebarController>();
    return Obx(
      () => SidebarResizeHandle(
        collapsed: !controller.isExpanded.value,
        onDragStart: controller.beginResize,
        onDragUpdate: controller.resizeBy,
        onDragEnd: controller.endResize,
        // 箭头只沿"可见"这根轴走一格：展开 ↔ 收起，隐藏态点它 = 展开。
        // 从收起再往"看不见"走一格交给悬停时浮出的闭眼图标——过去点一下
        // 箭头三态连跳，收起态点完直接消失，看着像侧栏丢了。
        onToggle: () {
          if (controller.isHidden.value) {
            controller.cycleVisibility(); // 隐藏 → 展开
          } else {
            controller.toggleSidebar(); // 展开 ↔ 收起
          }
        },
        onHide: !controller.isExpanded.value && !controller.isHidden.value
            ? controller.hideSidebar
            : null,
      ),
    );
  }
}
