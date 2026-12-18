import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/routes/role_manager.dart';
import 'package:slime_works/core/routes/app_routes.dart';

/// 历史上没有侧边栏的页面。侧栏全局化后它们并入外壳，但进入时默认落在
/// 隐藏态——只剩内容区左缘一根指示条，阅读/工具类页面的沉浸感才和过去一致。
/// 已登记进侧栏条目的页面（动效实验室）不算：从侧栏点进去
/// 又被立刻藏起来，等于自相矛盾。
const Set<String> kSidebarDefaultHiddenPaths = {
  '/novel-library',
  '/novel-reader',
  '/module-management',
  '/theme-preview',
  '/http-bridge-test',
  '/websocket-test',
  '/image-tools',
  '/image-toolbox',
  '/media-library',
  '/datasource',
  '/clearwater',
  '/cloud-word',
  '/distributed',
  '/request-host',
  '/gooey-demo',
  '/viewmodel-demo',
  '/lan-chat',
  '/manga/comic',
  '/manga/search',
  '/manga/read',
  '/game/detail',
  '/game/category',
  '/style-showcase',
};

/// 按路径段前缀匹配：参数化路径（/manga/read/x/1 等）也算命中。
/// 用 `'$base/'` 而不是裸前缀，否则 '/game/category' 会误伤 '/game/categories'。
bool sidebarDefaultHidden(String location) => kSidebarDefaultHiddenPaths.any(
  (base) => location == base || location.startsWith('$base/'),
);

/// 全局远程节点模式下隐藏的入口：这些功能依赖本机设备、动态库或扩展工具，
/// 留在侧栏点进去会造成“看起来能用、实际只有本机数据/能力”的歧义。
/// 宁可隐藏，也不静默回退本机。
///
/// 例外：漫画、音乐、游戏（`/manga`、`/music`、`/game`）是用户明确要求保留的
/// 本机内容模块。它们不读取全局节点数据，远程模式下仍可进入；全局节点选择不变。
const Set<String> kRemoteUnsupportedPathPrefixes = {
  '/capture',
  // `/tools` 本身保留：远程节点模式下工具页只放出「自适应压缩」卡片（有节点侧
  // action），解压/NCM/日志在页面内按 remoteMode 过滤掉，不能整组放行。
  '/lan-transfer',
  '/motion-lab',
  '/interaction-lab',
  '/surface-lab',
  // 这两个此前「恰好」点不到（唯一入口挂在已隐藏的 /tools 下），但那是巧合：
  // 任何人加一条直达链接/深链，用户就能进到一个**只读写本机**的页面。
  // 无头节点模式下这两块都没有节点侧实现，显式登记，别靠入口位置碰巧挡住。
  '/ncm-decrypt',
  '/module-management',
};

/// [location] 是否命中远程模式不支持的前缀（参数化路径同样算命中）。
bool remoteUnsupportedPath(String location) => kRemoteUnsupportedPathPrefixes.any(
  (base) => location == base || location.startsWith('$base/'),
);

/// 开发用页面：动效/交互/表面三个实验室、两个 demo 页和风格总览。
///
/// 它们的定位是"内部验收看的东西"，不是给用户用的功能入口，因此生产构建
/// （release）里既不进侧栏，也不接受深链直达；debug/profile 构建保持原样。
const Set<String> kDevOnlyPathPrefixes = {
  '/motion-lab',
  '/interaction-lab',
  '/surface-lab',
  '/gooey-demo',
  '/viewmodel-demo',
  '/style-showcase',
};

/// [location] 是否命中开发用页面（参数化路径同样算命中）。
bool devOnlyPath(String location) => kDevOnlyPathPrefixes.any(
  (base) => location == base || location.startsWith('$base/'),
);

/// 当前构建是否暴露开发用页面；release 一律不暴露。
///
/// [devOnlyVisible] 只给测试注入用：测试跑在 debug 下，无法验证 release 行为。
bool devOnlyPagesVisible({bool? devOnlyVisible}) => devOnlyVisible ?? !kReleaseMode;

/// 路由访问策略：权限与远程节点限制使用同一套判定，避免侧栏和深链行为不一致。
abstract final class RouteAccessPolicy {
  /// 侧栏、概览组件库与深链共用的入口可见性判断。
  static bool canShow(
    AppRouteData route, {
    required bool remoteMode,
    bool? mobilePlatform,
    bool? devOnlyVisible,
    bool Function(Permission permission)? canAccess,
  }) {
    if (route.desktopOnly &&
        (mobilePlatform ?? (Platform.isAndroid || Platform.isIOS))) {
      return false;
    }
    if (devOnlyPath(route.location) &&
        !devOnlyPagesVisible(devOnlyVisible: devOnlyVisible)) {
      return false;
    }
    if (remoteMode && remoteUnsupportedPath(route.location)) return false;
    return (canAccess ?? RoleManager.canAccess)(route.permission);
  }

  static String? redirectPath(
    String location, {
    required bool remoteMode,
    required bool Function(Permission permission) canAccess,
    bool? devOnlyVisible,
  }) {
    final path = _pathOnly(location);
    // 失败即拒绝：typed 路由取元数据权限，非 typed 手工路由取登记表权限。
    // 两边都查不到时说明这条路径没有声明过访问契约，一律按无权访问拦截，
    // 不能"查不到就放行"——那样任何新加的直达链接都能绕过整套权限。
    final permission =
        AppRoutes.routeAt(path)?.permission ?? kNonTypedRoutePermissions[path];
    if (permission == null || !canAccess(permission)) return '/dashboard';
    if (devOnlyPath(path) &&
        !devOnlyPagesVisible(devOnlyVisible: devOnlyVisible)) {
      return '/dashboard';
    }
    if (remoteMode && remoteUnsupportedPath(path)) return '/dashboard';
    return null;
  }

  /// 去掉 query 与 fragment：权限反查只认路径部分。
  static String _pathOnly(String location) {
    var path = location;
    final query = path.indexOf('?');
    if (query >= 0) path = path.substring(0, query);
    final fragment = path.indexOf('#');
    if (fragment >= 0) path = path.substring(0, fragment);
    return path;
  }
}

/// 从路由元数据自动生成侧边栏分组
///
/// [remoteMode] 为 true 时（已选中全局远程节点），隐藏没有节点侧实现的入口。
/// [devOnlyVisible] 只在测试里注入，用来验证生产构建隐藏开发页面；不传时按当前构建模式。
List<SidebarGroup> buildSidebarGroupsFromRoutes({
  bool remoteMode = false,
  bool? devOnlyVisible,
}) {
  final isMobilePlatform = Platform.isAndroid || Platform.isIOS;

  // 侧栏只认这一份名单：showInSidebar 的含义是"能从侧栏点到"，
  // 顶层项和展开后的子项都算，具体站哪一层由 sidebarParent 决定。
  final shellRoutes = <AppRouteData>[
    const DashboardRoute(),
    const CaptureRoute(),
    const ToolsRoute(),
    const SentryLogRoute(),
    const AliyunDdnsRoute(),
    const PowerStatsRoute(),
    const DeviceWakeRoute(),
    const LocationRoute(),
    const MijiaRoute(),
    const MijiaStatsRoute(),
    const LanTransferRoute(),
    const MangaHomeRoute(),
    const MusicPlayerRoute(),
    const LedgerRoute(),
    const LedgerRecordsRoute(),
    const LedgerStatsRoute(),
    const LedgerPendingRoute(),
    const LedgerSettingsRoute(),
    const LedgerAccountsRoute(),
    const LedgerOrganizeRoute(),
    const LedgerTemplatesRoute(),
    const LedgerDataRoute(),
    const MarkdownRoute(),
    const CollectionPictureRoute(),
    const CollectionLibraryRoute(),
    const GameLibraryRoute(),
    const AboutRoute(),
    const SettingsRoute(),
    const MotionLabRoute(),
    const InteractionLabRoute(),
    const SurfaceLabRoute(),

    const GameCategoriesRoute(),
    const GameStatsRoute(),
    const GameSettingsRoute(),
  ];

  bool visible(AppRouteData route) => RouteAccessPolicy.canShow(
    route,
    remoteMode: remoteMode,
    mobilePlatform: isMobilePlatform,
    devOnlyVisible: devOnlyVisible,
  );

  // 顶层 = 进侧栏且没有父级；有父级的按 sidebarParent 归到父项下面。
  // 层级只从路由元数据读一份：侧栏和面包屑各写一遍迟早对不上。
  final parents = shellRoutes.where(
    (r) => r.showInSidebar && r.sidebarParent == null && visible(r),
  );
  // 父级没进侧栏（被权限挡了、或者压根没列进来）时，子项退回顶层。
  // 静默丢掉的话症状是"某个页面从侧栏消失了"，很难往层级元数据上想。
  final parentLocations = parents.map((r) => r.location).toSet();
  final topLevel = shellRoutes.where(
    (r) =>
        r.showInSidebar &&
        visible(r) &&
        (r.sidebarParent == null || !parentLocations.contains(r.sidebarParent)),
  );

  List<SidebarMenuItem> childrenOf(AppRouteData parent) => shellRoutes
      .where(
        (r) =>
            r.sidebarParent == parent.location &&
            r.showInSidebar &&
            visible(r),
      )
      .map((r) => SidebarMenuItem(route: r))
      .toList();

  final groupMap = <String, List<SidebarMenuItem>>{};
  for (final route in topLevel) {
    final groupId = route.sidebarGroupId ?? 'default';
    groupMap.putIfAbsent(groupId, () => []).add(
      SidebarMenuItem(route: route, children: childrenOf(route).isEmpty ? null : childrenOf(route)),
    );
  }

  final groupConfigs = <String, _GroupConfig>{
    'core': _GroupConfig(id: 'core', sort: 10, permission: Permission.viewDashboard),
    'collection': _GroupConfig(
      id: 'collection',
      title: '收藏夹',
      sort: 20,
      permission: Permission.accessCollection,
    ),
    'music': _GroupConfig(id: 'music', sort: 42, permission: Permission.accessCollection),
    // 流水账单独一段、不给标题：顶层那格就叫"流水账"，再挂一个同名分组头是重复。
    'ledger': _GroupConfig(id: 'ledger', sort: 44, permission: Permission.accessLedger),
    'markdown': _GroupConfig(id: 'markdown', sort: 45, permission: Permission.accessMarkdown),
    // 米家同理不给标题：顶层格就叫"米家"；排在账本前面，贴近"设备/采集"那一档。
    'mijia': _GroupConfig(id: 'mijia', sort: 43, permission: Permission.accessMijia),
    'tools': _GroupConfig(id: 'tools', title: '工具', sort: 45, permission: Permission.accessTools),
    // 实验室单独一段：两页都是"看的东西，不是用的东西"，混进工具里读起来像功能入口。
    // 排在 50 之后：没在下面登记过的分组（游戏库）会落到默认 50 且没有标题，
    // 插到它们中间会让那几项看着像归属于"实验室"。
    'lab': _GroupConfig(id: 'lab', title: '实验室', sort: 55, permission: Permission.accessDemo),
    'bottom': _GroupConfig(id: 'bottom', sort: 90, permission: Permission.accessSettings),
  };

  final groups = <SidebarGroup>[];
  for (final entry in groupMap.entries) {
    final config = groupConfigs[entry.key] ?? _GroupConfig(id: entry.key, sort: 50);
    if (config.permission != null && !RoleManager.canAccess(config.permission!)) continue;

    groups.add(
      SidebarGroup(
        id: config.id,
        title: config.title,
        sort: config.sort,
        permission: config.permission,
        items: entry.value,
      ),
    );
  }

  groups.sort((a, b) => (a.sort ?? 50).compareTo(b.sort ?? 50));

  return groups;
}

class _GroupConfig {
  final String id;
  final String? title;
  final int? sort;
  final Permission? permission;

  const _GroupConfig({required this.id, this.title, this.sort, this.permission});
}
