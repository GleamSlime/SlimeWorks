import 'package:slime_works/core/feedback/feedback_route_observer.dart';
import 'package:slime_works/core/feedback/task_dock_route_observer.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/services/app_info_service.dart';
import 'package:slime_works/core/models/library_home_collection.dart';
import 'dart:io';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/logger.dart';

import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_layout.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/core/routes/app_sidebars.dart';
import 'package:slime_works/pages/capture_screen_page.dart';
import 'package:slime_works/pages/collection/library/collection_library_screen.dart';
import 'package:slime_works/pages/collection/library/library_book_detail_screen.dart';
import 'package:slime_works/pages/collection/library/library_cached_books_screen.dart';
import 'package:slime_works/pages/collection/library/library_home_collection_screen.dart';
import 'package:slime_works/pages/collection/library/library_search_screen.dart';
import 'package:slime_works/pages/collection/library/library_tag_management_screen.dart';
import 'package:slime_works/pages/collection/picture/collection_picture_screen.dart';
import 'package:slime_works/pages/demo/gooey_dropdown_demo_page.dart';
import 'package:slime_works/pages/demo/viewmodel_demo_page.dart';
import 'package:slime_works/pages/motion_lab/motion_lab_screen.dart';
import 'package:slime_works/pages/interaction_lab/interaction_lab_screen.dart';
import 'package:slime_works/pages/surface_lab/surface_lab_screen.dart';
import 'package:slime_works/pages/motion_studio_lab/motion_studio_lab_screen.dart';
import 'package:slime_works/pages/novel_library/novel_library_page.dart';
import 'package:slime_works/pages/novel_reader/novel_reader_page.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/core/widgets/breadcrumb.dart';
import 'package:slime_works/core/widgets/binding_widget.dart';
import 'package:slime_works/core/widgets/escape_back_boundary.dart';
import 'package:slime_works/core/widgets/expandable_card_route.dart';
import 'package:slime_works/core/routes/role_manager.dart';
import 'package:slime_works/pages/theme_preview_screen.dart';
import 'package:slime_works/pages/style_showcase_screen.dart';
import 'package:slime_works/pages/dashboard_screen.dart';
import 'package:slime_works/pages/module_management_screen.dart';
import 'package:slime_works/pages/websocket_test_page.dart';
import 'package:slime_works/pages/http_bridge_test_page.dart';
import 'package:slime_works/pages/settings/settings_page.dart';
import 'package:slime_works/pages/lan_transfer/lan_transfer_screen.dart';
import 'package:slime_works/pages/lan_transfer/lan_chat_screen.dart';
import 'package:slime_works/pages/game_library/models/game_library_tab.dart';
import 'package:slime_works/pages/game_library/library/game_library_screen.dart';
import 'package:slime_works/pages/game_library/detail/game_detail_screen.dart';
import 'package:slime_works/pages/game_library/categories/game_category_detail_screen.dart';
import 'package:slime_works/pages/manga/manga_home_screen.dart';
import 'package:slime_works/pages/manga/manga_comic_detail_screen.dart';
import 'package:slime_works/pages/manga/manga_history_screen.dart';
import 'package:slime_works/pages/manga/search/manga_search_screen.dart';
import 'package:slime_works/pages/manga/reader/manga_reader_screen.dart';
import 'package:slime_works/pages/manga/manga_downloads_screen.dart';
import 'package:slime_works/pages/about/about_page.dart';
import 'package:slime_works/pages/debug_lab/debug_lab_screen.dart';
import 'package:slime_works/pages/tools/tools_screen.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_task_screen.dart';
import 'package:slime_works/pages/sentry_log/sentry_log_screen.dart';
import 'package:slime_works/pages/aliyun_ddns/aliyun_ddns_screen.dart';
import 'package:slime_works/pages/power_stats/power_stats_screen.dart';
import 'package:slime_works/pages/mijia/mijia_screen.dart';
import 'package:slime_works/pages/mijia/mijia_device_screen.dart';
import 'package:slime_works/pages/mijia/mijia_stats_screen.dart';
import 'package:slime_works/pages/device_wake/device_wake_screen.dart';
import 'package:slime_works/pages/location/location_screen.dart';
import 'package:slime_works/pages/music_player/music_player_screen.dart';
import 'package:slime_works/pages/ncm_decrypt/ncm_decrypt_screen.dart';
import 'package:slime_works/pages/local_tools/local_tools_screen.dart';
import 'package:slime_works/pages/ledger/ledger_screen.dart';
import 'package:slime_works/pages/ledger/ledger_records_screen.dart';
import 'package:slime_works/pages/ledger/ledger_stats_screen.dart';
import 'package:slime_works/pages/ledger/ledger_pending_screen.dart';
import 'package:slime_works/pages/ledger/ledger_settings_screen.dart';
import 'package:slime_works/pages/ledger/ledger_accounts_screen.dart';
import 'package:slime_works/pages/ledger/ledger_organize_screen.dart';
import 'package:slime_works/pages/ledger/ledger_templates_screen.dart';
import 'package:slime_works/pages/ledger/ledger_data_screen.dart';
import 'package:slime_works/pages/markdown/markdown_library_screen.dart';
import 'package:slime_works/pages/markdown/markdown_document_screen.dart';
import 'package:slime_works/core/services/aliyun_ddns_service.dart';
import 'package:slime_works/core/services/power_stats_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/platform/native_glass.dart';
import 'package:slime_works/core/utils/size_utils.dart';

part 'app_routes.g.dart';

// 路由模块化拆分
part 'routes/core_routes.dart';
part 'routes/novel_routes.dart';
part 'routes/business_routes.dart';
part 'routes/test_routes.dart';
part 'routes/tools_routes.dart';
part 'routes/placeholder_routes.dart';
part 'routes/collection_routes.dart';
part 'routes/demo_routes.dart';
part 'routes/capture_routers.dart';
part 'routes/lan_transfer_routes.dart';
part 'routes/manga_routes.dart';
part 'routes/game_library_routes.dart';
part 'routes/music_player_routes.dart';
part 'routes/ledger_routes.dart';
part 'routes/markdown_routes.dart';
part 'routes/mijia_routes.dart';

const Loggers _logger = Loggers(name: '路由');

/// 非 typed 手工路由（`GoRoute` 直建、不在 `knownRoutes` 里）的访问契约。
///
/// `go_router` 的 redirect 只拿得到 URL 字符串，反查不到 `AppRouteData` 时没有
/// 任何权限依据。这里的表是那份依据的唯一来源：**没登记就等于无权访问**，
/// 新增手工路由必须在这里登记权限，否则深链会被直接拦回概览。
const Map<String, Permission> kNonTypedRoutePermissions = <String, Permission>{
  '/style-showcase': Permission.accessDemo,
};

/// 旧子路由到单页页签的兼容重定向映射。
const Map<String, String> kLegacyLedgerTabPaths = <String, String>{
  '/ledger/records': 'records',
  '/ledger/stats': 'stats',
  '/ledger/pending': 'pending',
  '/ledger/settings': 'settings',
  '/ledger/accounts': 'accounts',
  '/ledger/organize': 'organize',
  '/ledger/templates': 'templates',
  '/ledger/data': 'data',
};

const Map<String, String> kLegacyMijiaTabPaths = <String, String>{
  '/mijia/stats': 'stats',
};

/// 旧路由命中时返回带 `?tab=` 的新单页地址，未命中返回 null。
String? legacyTabRedirectLocation(Uri uri) {
  final ledgerTab = kLegacyLedgerTabPaths[uri.path];
  if (ledgerTab != null) {
    final query = Map<String, String>.from(uri.queryParameters)..['tab'] = ledgerTab;
    return Uri(path: '/ledger', queryParameters: query).toString();
  }
  final mijiaTab = kLegacyMijiaTabPaths[uri.path];
  if (mijiaTab != null) {
    final query = Map<String, String>.from(uri.queryParameters)..['tab'] = mijiaTab;
    return Uri(path: '/mijia', queryParameters: query).toString();
  }
  return null;
}

/// 路由路径常量
class Routes {
  Routes._();
}

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
final GlobalKey<NavigatorState> shellNavigatorKey = GlobalKey<NavigatorState>();

/// 带侧边栏的 ShellRoute
@TypedShellRoute<AppShellRouteData>(
  routes: <TypedRoute<RouteData>>[
    TypedGoRoute<DashboardRoute>(path: '/dashboard'),
    TypedGoRoute<CaptureRoute>(path: '/capture'),
    TypedGoRoute<CollectionLibraryRoute>(path: '/collection/library'),
    TypedGoRoute<CollectionLibrarySearchRoute>(path: '/collection/library/search'),
    TypedGoRoute<CollectionLibraryTagManagementRoute>(
      path: '/collection/library/tags',
    ),
    TypedGoRoute<CollectionLibraryBookDetailRoute>(
      path: '/collection/library/book-detail',
    ),
    TypedGoRoute<CollectionLibraryCachedRoute>(
      path: '/collection/library/cached',
    ),
    TypedGoRoute<CollectionLibraryHomeCollectionRoute>(
      path: '/collection/library/home/:kind',
    ),
    TypedGoRoute<CollectionPictureRoute>(path: '/collection/picture'),
    TypedGoRoute<GameHomeRoute>(path: '/game/home'),
    TypedGoRoute<GameLibraryRoute>(path: '/game/library'),
    TypedGoRoute<GameCategoriesRoute>(path: '/game/categories'),
    TypedGoRoute<GameStatsRoute>(path: '/game/stats'),
    TypedGoRoute<GameSettingsRoute>(path: '/game/settings'),
    TypedGoRoute<MangaHomeRoute>(path: '/manga'),
    TypedGoRoute<MangaDownloadsRoute>(path: '/manga/downloads'),
    TypedGoRoute<MusicPlayerRoute>(path: '/music'),
    TypedGoRoute<LedgerRoute>(path: '/ledger'),
    TypedGoRoute<LedgerRecordsRoute>(path: '/ledger/records'),
    TypedGoRoute<LedgerStatsRoute>(path: '/ledger/stats'),
    TypedGoRoute<LedgerPendingRoute>(path: '/ledger/pending'),
    TypedGoRoute<LedgerSettingsRoute>(path: '/ledger/settings'),
    TypedGoRoute<LedgerAccountsRoute>(path: '/ledger/accounts'),
    TypedGoRoute<LedgerOrganizeRoute>(path: '/ledger/organize'),
    TypedGoRoute<LedgerTemplatesRoute>(path: '/ledger/templates'),
    TypedGoRoute<LedgerDataRoute>(path: '/ledger/data'),
    TypedGoRoute<MarkdownRoute>(path: '/markdown'),
    TypedGoRoute<MarkdownDocumentRoute>(path: '/markdown/document/:documentId'),
    TypedGoRoute<LanTransferRoute>(path: '/lan-transfer'),
    TypedGoRoute<SettingsRoute>(path: '/settings'),
    TypedGoRoute<AboutRoute>(path: '/about'),
    TypedGoRoute<AboutLabRoute>(path: '/settings/about/lab'),
    TypedGoRoute<ToolsRoute>(path: '/tools'),
    TypedGoRoute<AdaptiveCompressionRoute>(path: '/adaptive-compression'),
    TypedGoRoute<SentryLogRoute>(path: '/sentry-log'),
    TypedGoRoute<AliyunDdnsRoute>(path: '/aliyun'),
    TypedGoRoute<NcmDecryptRoute>(path: '/ncm-decrypt'),
    TypedGoRoute<LocalToolsRoute>(path: '/local-tools'),
    TypedGoRoute<PowerStatsRoute>(path: '/power-stats'),
    TypedGoRoute<DeviceWakeRoute>(path: '/device-wake'),
    TypedGoRoute<LocationRoute>(path: '/location'),
    TypedGoRoute<MijiaRoute>(path: '/mijia'),
    TypedGoRoute<MijiaStatsRoute>(path: '/mijia/stats'),

    // 以下页面过去不在外壳里（整窗都是内容、没有侧边栏）。
    // 侧栏改成全局后它们也进外壳，进入时按默认隐藏态处理，见 kSidebarDefaultHiddenPaths。
    TypedGoRoute<NovelLibraryRoute>(path: '/novel-library'),
    TypedGoRoute<NovelReaderRoute>(path: '/novel-reader'),
    TypedGoRoute<ModuleManagementRoute>(path: '/module-management'),
    TypedGoRoute<ThemePreviewRoute>(path: '/theme-preview'),
    TypedGoRoute<HttpBridgeTestRoute>(path: '/http-bridge-test'),
    TypedGoRoute<WebSocketTestRoute>(path: '/websocket-test'),
    TypedGoRoute<MediaLibraryRoute>(path: '/media-library'),
    TypedGoRoute<DatasourceRoute>(path: '/datasource'),
    TypedGoRoute<ClearwaterRoute>(path: '/clearwater'),
    TypedGoRoute<CloudWordRoute>(path: '/cloud-word'),
    TypedGoRoute<DistributedRoute>(path: '/distributed'),
    TypedGoRoute<RequestHostRoute>(path: '/request-host'),
    TypedGoRoute<GooeyDemoRoute>(path: '/gooey-demo'),
    TypedGoRoute<ViewModelDemoRoute>(path: '/viewmodel-demo'),
    TypedGoRoute<MotionLabRoute>(path: '/motion-lab'),
    TypedGoRoute<InteractionLabRoute>(path: '/interaction-lab'),
    TypedGoRoute<SurfaceLabRoute>(path: '/surface-lab'),
    TypedGoRoute<MotionStudioLabRoute>(path: '/motion-studio-lab'),
    TypedGoRoute<LanChatRoute>(path: '/lan-chat'),
    TypedGoRoute<MangaComicDetailRoute>(path: '/manga/comic/:comicId'),
    TypedGoRoute<MangaSearchRoute>(path: '/manga/search'),
    TypedGoRoute<MangaReaderRoute>(path: '/manga/read/:comicId/:epsOrder'),
    TypedGoRoute<MangaHistoryRoute>(path: '/manga/history'),
    TypedGoRoute<GameDetailRoute>(path: '/game/detail/:gameId'),
    TypedGoRoute<GameCategoryDetailRoute>(path: '/game/category/:categoryId'),
    TypedGoRoute<MijiaDeviceRoute>(path: '/mijia/device/:did'),
  ],
)
class AppShellRouteData extends ShellRouteData {
  const AppShellRouteData();

  static final GlobalKey<NavigatorState> $navigatorKey = shellNavigatorKey;

  @override
  Widget builder(BuildContext context, GoRouterState state, Widget navigator) {
    return DesktopLayout(child: navigator);
  }
}

/// 应用路由配置
class AppRoutes {
  AppRoutes._();

  static GoRouter? router;

  /// 已知路由清单：权限检查、侧栏分组、外壳面包屑三处共用这一份。
  ///
  /// 分开放三份的话，新页面很容易只登记进其中一处——症状是"能打开但侧栏没有"
  /// 或"侧栏有但面包屑断了一级"。
  static final List<AppRouteData> knownRoutes = <AppRouteData>[
    const DashboardRoute(),
    const CaptureRoute(),
    const CollectionLibraryRoute(),
    const CollectionLibrarySearchRoute(),
    const CollectionLibraryTagManagementRoute(),
    const CollectionLibraryBookDetailRoute(),
    const CollectionLibraryCachedRoute(),
    const CollectionLibraryHomeCollectionRoute(kind: ''),
    const CollectionPictureRoute(),
    const GameHomeRoute(),
    const GameLibraryRoute(),
    const GameCategoriesRoute(),
    const GameStatsRoute(),
    const GameSettingsRoute(),
    const MangaHomeRoute(),
    const MangaDownloadsRoute(),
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
    const MarkdownDocumentRoute(documentId: ''),
    const LanTransferRoute(),
    const SettingsRoute(),
    const AboutRoute(),
    const AboutLabRoute(),
    const ToolsRoute(),
    const AdaptiveCompressionRoute(),
    const SentryLogRoute(),
    const AliyunDdnsRoute(),
    const NcmDecryptRoute(),
    const LocalToolsRoute(),
    const PowerStatsRoute(),
    const DeviceWakeRoute(),
    const LocationRoute(),
    const MijiaRoute(),
    const MijiaStatsRoute(),

    const NovelLibraryRoute(),
    const NovelReaderRoute(),
    const ModuleManagementRoute(),
    const ThemePreviewRoute(),
    const HttpBridgeTestRoute(),
    const WebSocketTestRoute(),
    const MediaLibraryRoute(),
    const DatasourceRoute(),
    const ClearwaterRoute(),
    const CloudWordRoute(),
    const DistributedRoute(),
    const RequestHostRoute(),
    const GooeyDemoRoute(),
    const ViewModelDemoRoute(),
    const MotionLabRoute(),
    const InteractionLabRoute(),
    const SurfaceLabRoute(),
    const MotionStudioLabRoute(),
    const MangaComicDetailRoute(comicId: ''),
    const MangaSearchRoute(),
    const MangaReaderRoute(comicId: '', epsOrder: 0),
    const MangaHistoryRoute(),
    const GameDetailRoute(gameId: ''),
    const GameCategoryDetailRoute(categoryId: ''),
    const LanChatRoute(peerId: '', peerName: ''),
    const MijiaDeviceRoute(did: ''),
  ];

  /// 反查一个真实路径对应的路由声明（参数化路径按前缀匹配，最长者胜）
  static AppRouteData? routeAt(String location) {
    AppRouteData? best;
    var bestLen = -1;
    final pathOnly = location.split('?').first.split('#').first;
    for (final r in knownRoutes) {
      final base = r.location.endsWith('/')
          ? r.location.substring(0, r.location.length - 1)
          : r.location;
      if (base.isEmpty) continue;
      final hasQuery = base.contains('?');
      final matches = hasQuery
          ? pathOnly.startsWith(base.split('?').first)
          : pathOnly == base || pathOnly.startsWith('$base/');
      if (matches) {
        if (base.length > bestLen) {
          best = r;
          bestLen = base.length;
        }
      }
    }
    return best;
  }

  /// 将真实 URL 归一化为当前侧栏里实际存在的选中项。
  ///
  /// `showInSidebar` 只表示路由声明带图标，搜索页、详情页也可能带图标但并未
  /// 放进侧栏；因此这里以生成后的侧栏分组为准，再沿 sidebarParent 向上找。
  static String? sidebarSelectionForLocation(
    String location, {
    bool remoteMode = false,
  }) {
    final selectable = buildSidebarGroupsFromRoutes(remoteMode: remoteMode)
        .expand((group) => group.items)
        .expand((item) => [item.route, ...?item.children?.map((child) => child.route)])
        .map((route) => route.location)
        .toSet();

    var current = routeAt(location);
    final visited = <String>{};
    while (current != null && visited.add(current.location)) {
      if (selectable.contains(current.location)) return current.location;
      final parent = current.sidebarParent;
      if (parent == null) break;
      current = routeAt(parent);
    }
    return null;
  }

  /// 由路由元数据拼面包屑：`父链 / 当前项`。
  ///
  /// 只有一级时返回 null——顶栏退回单级标题。"概览"上面再挂一个"概览"
  /// 比不挂更吵，而且那一格本来就是互斥的同一格。
  ///
  /// [leafLabel] 是页面自己报出的名字（详情页的实体名，如某个游戏标题）。
  /// 静态路由在那种位置上的名字是废话——"游戏详情"不如"寂静之海"有用，所以给它盖掉。
  static List<BreadcrumbEntry>? breadcrumbFor(
    String location, {
    void Function(String routeLocation)? navigate,
    String? leafLabel,
  }) {
    final current = routeAt(location);
    if (current == null) return null;

    final trail = <AppRouteData>[current];
    final visited = <String>{current.location};
    var parent = _parentOf(current);
    while (parent != null && visited.add(parent.location)) {
      trail.insert(0, parent);
      parent = _parentOf(parent);
    }
    if (trail.length < 2) return null;

    final named = leafLabel != null && leafLabel.isNotEmpty;
    return <BreadcrumbEntry>[
      for (var i = 0; i < trail.length; i++)
        BreadcrumbEntry(
          // 上级一律取侧栏里的叫法：层级是从侧栏来的，两处名字不一样就白挂了
          (i == trail.length - 1 && named) ? leafLabel : trail[i].sidebarLabel,
          // 当前页不可点：它已经是用户站着的地方
          onTap: i == trail.length - 1 || navigate == null
              ? null
              : () => navigate(trail[i].location),
        ),
    ];
  }

  /// 深链打开子页且导航栈为空时，返回按钮应去的直接上级。
  /// 只取一层：面包屑负责跨级跳转，返回动作保持“上一级”的语义。
  static String? parentLocationFor(String location) {
    final current = routeAt(location);
    if (current == null) return null;
    return _parentOf(current)?.location;
  }

  static AppRouteData? _parentOf(AppRouteData route) {
    final parent = route.sidebarParent;
    if (parent == null) return null;
    return routeAt(parent);
  }

  /// 把普通 Shell 转成按页面模块懒加载的状态分支。
  ///
  /// 已访问分支的 Navigator 保留在 IndexedStack 中，侧栏/tab 切换不会销毁
  /// 输入框、滚动位置等临时 State；未访问分支不会提前实例化业务页面。
  static List<RouteBase> preserveNavigationState(List<RouteBase> routes) {
    return routes.map((route) {
      if (route is! ShellRoute) return route;
      assert(
        route.observers == null || route.observers!.isEmpty,
        '状态分支的每个 Navigator 需要独立 observer；启用前请提供按分支创建的工厂。',
      );
      final children = route.routes.whereType<GoRoute>().toList();
      final templates = <AppRouteData, String>{};
      for (final child in children) {
        final metadata = routeAt(child.path);
        if (metadata != null) templates[metadata] = child.path;
      }

      bool covers(String base, String path) =>
          path == base || path.startsWith('$base/');

      String branchKey(GoRoute child) {
        // 无参数页面各自保留一个导航栈，同级页面之间切换也不丢 State。
        if (!child.path.contains(':')) return child.path;

        // 参数化详情不能作为分支默认页；沿 sidebarParent 归入最近的无参数
        // 父页面，让 push/pop 继续发生在来源模块的 Navigator 中。
        final visited = <String>{};
        var parentLocation = routeAt(child.path)?.sidebarParent;
        while (parentLocation != null && visited.add(parentLocation)) {
          final parent = routeAt(parentLocation);
          if (parent == null) break;
          final parentPath = templates[parent] ?? parentLocation;
          if (!parentPath.contains(':')) return parentPath;
          parentLocation = parent.sidebarParent;
        }

        // 测试或未登记元数据的路由：退回最长的无参数 URL 前缀。
        final candidates = children.where(
          (candidate) =>
              !candidate.path.contains(':') &&
              covers(candidate.path, child.path),
        );
        if (candidates.isNotEmpty) {
          return candidates
              .map((candidate) => candidate.path)
              .reduce((a, b) => a.length >= b.length ? a : b);
        }
        return children
            .firstWhere((candidate) => !candidate.path.contains(':'))
            .path;
      }

      final groups = <String, List<GoRoute>>{};
      for (final child in children) {
        groups.putIfAbsent(branchKey(child), () => []).add(child);
      }

      return StatefulShellRoute.indexedStack(
        redirect: route.redirect,
        notifyRootObserver: route.notifyRootObserver,
        parentNavigatorKey: route.parentNavigatorKey,
        restorationScopeId: route.restorationScopeId,
        builder: route.builder == null
            ? null
            : (context, state, shell) => NavigationShellScope(
                shell: shell,
                child: route.builder!(context, state, shell),
              ),
        pageBuilder: route.pageBuilder == null
            ? null
            : (context, state, shell) =>
                  route.pageBuilder!(context, state, shell),
        branches: [
          for (final group in groups.values)
            StatefulShellBranch(
              // 保留原 Shell 的全局导航 key，供既有弹窗/导航调用复用。
              navigatorKey: group.first.path == '/dashboard'
                  ? shellNavigatorKey
                  : null,
              // 每个分支 Navigator 独立观察命令式 push，避免底栏误留在详情页。
              observers: <NavigatorObserver>[MobileNavRouteObserver()],
              routes: group,
            ),
        ],
      );
    }).toList();
  }

  static GoRouter createRouter() {
    if (router != null) return router!;

    final controller = Get.put(SidebarController());

    router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        ...preserveNavigationState($appRoutes),
        GoRoute(
          path: '/style-showcase',
          // 非 typed 路由进不了上面的 ShellRoute，手动包同一层外壳
          builder: (context, state) =>
              const DesktopLayout(child: StyleShowcaseScreen()),
        ),
      ],
      navigatorKey: navigatorKey,
      // 原生 tab bar 需要在弹窗 / 全屏路由出现时隐藏；无插件时是空观察器。
      observers: [
        NativeGlass.createRouteObserver(),
        FeedbackRouteObserver.shared,
        TaskDockRouteObserver.shared,
        MobileNavRouteObserver(),
      ],
      debugLogDiagnostics: true,
      redirect: (context, state) {
        final legacyTarget = legacyTabRedirectLocation(state.uri);
        if (legacyTarget != null) return legacyTarget;
        final path = state.uri.path;
        final nodeSettings = GetIt.instance.isRegistered<NodeSettingsService>()
            ? GetIt.instance<NodeSettingsService>()
            : null;
        final redirect = RouteAccessPolicy.redirectPath(
          path,
          remoteMode: nodeSettings?.isRemoteMode ?? false,
          canAccess: RoleManager.canAccess,
        );
        if (redirect != null) {
          _logger.info('[路由] 访问 $path 被策略拦截，重定向到 $redirect');
          return redirect;
        }

        WidgetsBinding.instance.addPostFrameCallback((_) {
          controller.syncLocation(
            path,
            remoteMode: nodeSettings?.isRemoteMode ?? false,
          );
          // 历史上没有侧栏的页面进来就落在隐藏态，离开时恢复（见 SidebarController）
          controller.applyVisibilityForPath(
            path,
            defaultHidden: sidebarDefaultHidden(path),
          );
        });

        return null;
      },
    );
    return router!;
  }

  // 退场取进场的相邻低档：base → fast，slow → base。
  static const Duration kTransitionDuration = AppMotion.base;
  static const Duration kReverseTransitionDuration = AppMotion.fast;
  static const Duration kSlowTransitionDuration = AppMotion.slow;
  static const Duration kSlowReverseTransitionDuration = AppMotion.base;

  static Page<dynamic> buildPage(
    BuildContext context,
    GoRouterState state,
    Widget child,
  ) {
    final content = BindingWidget(child: EscapeBackBoundary(child: child));
    if (state.extra == kMobileTabNavigationExtra) {
      // 底部 tab 是同级内容切换，不做左右覆盖/视差；侧栏与普通详情页不受影响。
      return NoTransitionPage(key: state.pageKey, child: content);
    }
    if (Platform.isIOS) {
      return CupertinoPage(
        key: state.pageKey,
        child: ColoredBox(
          color: AppSemantic.of(context).canvas,
          child: content,
        ),
      );
    }
    return CustomTransitionPage(
      key: state.pageKey,
      transitionDuration: kTransitionDuration,
      reverseTransitionDuration: kReverseTransitionDuration,
      child: content,
      transitionsBuilder: defaultTransitionsBuilder,
    );
  }

  static Page<dynamic> buildFadePage(
    BuildContext context,
    GoRouterState state,
    Widget child,
  ) {
    if (Platform.isIOS) {
      return CupertinoPage(
        key: state.pageKey,
        child: ColoredBox(
          color: AppSemantic.of(context).canvas,
          child: BindingWidget(child: EscapeBackBoundary(child: child)),
        ),
      );
    }
    return CustomTransitionPage(
      key: state.pageKey,
      transitionDuration: kSlowTransitionDuration,
      reverseTransitionDuration: kSlowReverseTransitionDuration,
      child: BindingWidget(child: EscapeBackBoundary(child: child)),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        return AppPageTransitions.buildTransitions(
          context,
          animation,
          secondaryAnimation,
          child,
          backgroundColor: AppSemantic.of(context).canvas,
        );
      },
    );
  }

  @visibleForTesting
  static Widget defaultTransitionsBuilder(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return AppPageTransitions.buildTransitions(
      context,
      animation,
      secondaryAnimation,
      child,
    );
  }

  static Widget buildPlaceholder(String title) {
    return Scaffold(
      body: Center(
        child: Builder(
          builder: (context) => Text(
            '$title 页面开发中...',
            style: AppTextStyles.role(
              context,
              fontSize: AppTheme.metrics.fontSize22,
              color: AppSemantic.of(context).textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

final goRouter = AppRoutes.createRouter();

abstract class AppRouteData extends GoRouteData {
  const AppRouteData();

  String get title => '';

  /// 侧栏那一行的图标；null 表示这一项不进侧栏。
  StrokeIcon? get sidebarIcon => null;

  String get sidebarLabel => title;

  String? get sidebarTooltip => sidebarLabel;

  int? get sidebarOrder => null;

  /// 侧栏里的父项 location。
  ///
  /// 非空表示这一项不占顶层行，而是挂在父项下、展开时用连接线成组；
  /// 同时它也是面包屑反查上级的唯一依据——导航层级和路径层级必须是同一份数据，
  /// 各写一遍迟早对不上。
  String? get sidebarParent => null;

  int? get sidebarBadgeCount => null;

  Widget? sidebarBadgeWidget(BuildContext context) => null;

  Widget? sidebarStatusWidget(BuildContext context) => null;

  String? get sidebarGroupId => null;

  bool get showInSidebar => sidebarIcon != null;

  /// 是否仅桌面端显示（移动端隐藏侧边栏入口）
  bool get desktopOnly => false;

  Permission get permission => Permission.viewDashboard;

  static const Permission routePermission = Permission.viewDashboard;
}
