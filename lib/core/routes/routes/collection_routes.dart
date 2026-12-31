part of '../app_routes.dart';

class CollectionLibraryRoute extends AppRouteData with $CollectionLibraryRoute {
  const CollectionLibraryRoute();

  @override
  String get title => '书库';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuCollectLibrary;

  @override
  String get sidebarGroupId => 'collection';

  static const Permission routePermission = Permission.accessCollection;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const CollectionLibraryScreen());
  }
}

class CollectionLibrarySearchRoute extends AppRouteData
    with $CollectionLibrarySearchRoute {
  const CollectionLibrarySearchRoute();

  @override
  String get title => '搜索书籍';

  static const Permission routePermission = Permission.accessCollection;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    final extra = state.extra;
    return AppRoutes.buildPage(
      context,
      state,
      LibrarySearchScreen(
        request: extra is LibrarySearchRequest ? extra : null,
      ),
    );
  }
}

class CollectionLibraryTagManagementRoute extends AppRouteData
    with $CollectionLibraryTagManagementRoute {
  const CollectionLibraryTagManagementRoute();

  @override
  String get title => '标签管理';

  static const Permission routePermission = Permission.accessCollection;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const LibraryTagManagementScreen());
  }
}

class CollectionLibraryBookDetailRoute extends AppRouteData
    with $CollectionLibraryBookDetailRoute {
  const CollectionLibraryBookDetailRoute({this.$extra});

  final NovelMetadata? $extra;

  @override
  String get title => '书籍详情';

  static const Permission routePermission = Permission.accessCollection;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    final novel = $extra;
    if (novel == null) {
      return AppRoutes.buildPage(
        context,
        state,
        const CollectionLibraryScreen(),
      );
    }
    final origin = ExpandableCardOrigin.routeOriginFor(state.pageKey, novel.id);
    if (origin == null) {
      return AppRoutes.buildPage(
        context,
        state,
        LibraryBookDetailScreen(novel: novel),
      );
    }
    return ExpandableCardPage<void>(
      key: state.pageKey,
      name: state.name,
      startRect: origin.rect,
      coverBuilder: origin.cover,
      builder: (_) => BindingWidget(
        child: EscapeBackBoundary(
          child: LibraryBookDetailScreen(novel: novel),
        ),
      ),
    );
  }
}

class CollectionLibraryCachedRoute extends AppRouteData
    with $CollectionLibraryCachedRoute {
  const CollectionLibraryCachedRoute();

  @override
  String get title => '已缓存书籍';

  static const Permission routePermission = Permission.accessCollection;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(
      context,
      state,
      const LibraryCachedBooksScreen(),
    );
  }
}

/// 书库首页区块的完整列表页，路径参数区分收藏、阅读时间最长与最近阅读。
class CollectionLibraryHomeCollectionRoute extends AppRouteData
    with $CollectionLibraryHomeCollectionRoute {
  const CollectionLibraryHomeCollectionRoute({required this.kind});

  final String kind;

  @override
  String get title => LibraryHomeCollectionKind.fromRouteValue(kind).title;

  static const Permission routePermission = Permission.accessCollection;

  @override
  Permission get permission => CollectionLibraryHomeCollectionRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(
      context,
      state,
      LibraryHomeCollectionScreen(
        kind: LibraryHomeCollectionKind.fromRouteValue(kind),
      ),
    );
  }
}

class CollectionPictureRoute extends AppRouteData with $CollectionPictureRoute {
  const CollectionPictureRoute();

  @override
  String get title => '媒体库';

  @override
  String get sidebarLabel => title;

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.assetMenuCollectPictures;

  @override
  String get sidebarGroupId => 'collection';

  static const Permission routePermission = Permission.accessCollection;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const CollectionPictureScreen());
  }
}
