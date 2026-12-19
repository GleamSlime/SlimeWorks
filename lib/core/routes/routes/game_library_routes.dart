part of '../app_routes.dart';

/// 旧游戏子路由到统一游戏页页签的重定向表。
const Map<String, String> kLegacyGameRouteTabs = <String, String>{
  '/game/home': 'home',
  '/game/categories': 'categories',
  '/game/stats': 'stats',
  '/game/settings': 'settings',
};

/// 把旧游戏子路由路径映射到 `/game/library?tab=...`；非旧路由返回 null。
String? legacyGameRedirectPath(String path) {
  final String normalized = path.length > 1 && path.endsWith('/')
      ? path.substring(0, path.length - 1)
      : path;
  final String? tab = kLegacyGameRouteTabs[normalized];
  return tab == null ? null : '/game/library?tab=$tab';
}

class GameHomeRoute extends AppRouteData with $GameHomeRoute {
  const GameHomeRoute();

  @override
  String get title => '游戏';

  @override
  String get sidebarLabel => '游戏';

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuGame;

  @override
  String get sidebarGroupId => 'game-library';

  static const Permission routePermission = Permission.accessGameLibrary;

  @override
  Permission get permission => GameHomeRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(
      context,
      state,
      const GameLibraryScreen(initialTab: GameLibraryTab.overview),
    );
  }
}

class GameLibraryRoute extends AppRouteData with $GameLibraryRoute {
  const GameLibraryRoute();

  @override
  String get title => '游戏库';

  @override
  String get sidebarLabel => '游戏库';

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuCollectLibrary;

  @override
  String get sidebarGroupId => 'game-library';

  static const Permission routePermission = Permission.accessGameLibrary;

  @override
  Permission get permission => GameLibraryRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    final GameLibraryTab initialTab = GameLibraryTab.fromQuery(
      state.uri.queryParameters['tab'],
    );
    return CustomTransitionPage<void>(
      key: state.pageKey,
      name: state.name,
      arguments: state.extra,
      transitionDuration: AppRoutes.kTransitionDuration,
      reverseTransitionDuration: AppRoutes.kTransitionDuration,
      child: GameLibraryScreen(initialTab: initialTab),
      transitionsBuilder:
          (
            BuildContext context,
            Animation<double> animation,
            Animation<double> secondaryAnimation,
            Widget child,
          ) {
            final Animation<double> fadeIn = CurvedAnimation(
              parent: animation,
              curve: AppMotion.decelerate,
            );
            final Animation<double> fadeOut = Tween<double>(
              begin: 1.0,
              end: 0.0,
            ).animate(CurvedAnimation(parent: secondaryAnimation, curve: AppMotion.accelerate));
            return FadeTransition(
              opacity: fadeIn,
              child: FadeTransition(opacity: fadeOut, child: child),
            );
          },
    );
  }
}

@TypedGoRoute<GameDetailRoute>(path: '/game/detail/:gameId')
class GameDetailRoute extends AppRouteData with $GameDetailRoute {
  const GameDetailRoute({required this.gameId});

  final String gameId;

  @override
  String get title => '游戏详情';

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuCollectPictures;

  @override
  String? get sidebarParent => '/game/library';


  static const Permission routePermission = Permission.accessGameLibrary;

  @override
  Permission get permission => GameDetailRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildFadePage(context, state, GameDetailScreen(gameId: gameId));
  }
}

class GameCategoriesRoute extends AppRouteData with $GameCategoriesRoute {
  const GameCategoriesRoute();

  @override
  String get title => '分类管理';

  @override
  String get sidebarLabel => '游戏分类';

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuCollectFile;

  @override
  String? get sidebarParent => '/game/library';

  static const Permission routePermission = Permission.accessGameLibrary;

  @override
  Permission get permission => GameCategoriesRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(
      context,
      state,
      const GameLibraryScreen(initialTab: GameLibraryTab.categories),
    );
  }
}

@TypedGoRoute<GameCategoryDetailRoute>(path: '/game/category/:categoryId')
class GameCategoryDetailRoute extends AppRouteData with $GameCategoryDetailRoute {
  const GameCategoryDetailRoute({required this.categoryId});

  final String categoryId;

  @override
  String get title => '分类详情';

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuCollectPictures;

  @override
  String? get sidebarParent => '/game/library';


  static const Permission routePermission = Permission.accessGameLibrary;

  @override
  Permission get permission => GameCategoryDetailRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, GameCategoryDetailScreen(categoryId: categoryId));
  }
}

class GameStatsRoute extends AppRouteData with $GameStatsRoute {
  const GameStatsRoute();

  @override
  String get title => '游玩统计';

  @override
  String get sidebarLabel => '游戏统计';

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuBill;

  @override
  String? get sidebarParent => '/game/library';

  static const Permission routePermission = Permission.accessGameLibrary;

  @override
  Permission get permission => GameStatsRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(
      context,
      state,
      const GameLibraryScreen(initialTab: GameLibraryTab.stats),
    );
  }
}

class GameSettingsRoute extends AppRouteData with $GameSettingsRoute {
  const GameSettingsRoute();

  @override
  String get title => '游戏设置';

  @override
  String get sidebarLabel => '游戏设置';

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuSetting;

  @override
  String? get sidebarParent => '/game/library';

  static const Permission routePermission = Permission.accessGameLibrary;

  @override
  Permission get permission => GameSettingsRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(
      context,
      state,
      const GameLibraryScreen(initialTab: GameLibraryTab.settings),
    );
  }
}
