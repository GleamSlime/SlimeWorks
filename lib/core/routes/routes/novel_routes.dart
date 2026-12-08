part of '../app_routes.dart';

/// 书籍相关路由：NovelLibrary、NovelReader
@TypedGoRoute<NovelLibraryRoute>(path: '/novel-library')
class NovelLibraryRoute extends AppRouteData with $NovelLibraryRoute {
  const NovelLibraryRoute();

  static const Permission routePermission = Permission.accessNovelLibrary;
  @override
  Permission get permission => NovelLibraryRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const NovelLibraryPage());
  }
}

@TypedGoRoute<NovelReaderRoute>(path: '/novel-reader')
class NovelReaderRoute extends AppRouteData with $NovelReaderRoute {
  const NovelReaderRoute({this.$extra});

  final NovelMetadata? $extra;

  static const Permission routePermission = Permission.accessNovelReader;
  @override
  Permission get permission => NovelReaderRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    if (Platform.isIOS) {
      return AppRoutes.buildFadePage(
        context,
        state,
        NovelReaderPage(novel: $extra),
      );
    }
    return CustomTransitionPage<void>(
      key: state.pageKey,
      transitionDuration: AppRoutes.kSlowTransitionDuration,
      reverseTransitionDuration: AppRoutes.kSlowReverseTransitionDuration,
      child: BindingWidget(
        child: EscapeBackBoundary(child: NovelReaderPage(novel: $extra)),
      ),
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
}
