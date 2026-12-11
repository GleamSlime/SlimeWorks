part of '../app_routes.dart';

class MarkdownRoute extends AppRouteData with $MarkdownRoute {
  const MarkdownRoute();

  @override
  String get title => 'Markdown 文档';

  @override
  StrokeIcon get sidebarIcon => StrokeIcons.description;

  @override
  String get sidebarGroupId => 'markdown';

  static const Permission routePermission = Permission.accessMarkdown;

  @override
  Permission get permission => MarkdownRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(context, state, const MarkdownLibraryScreen());
  }
}

class MarkdownDocumentRoute extends AppRouteData with $MarkdownDocumentRoute {
  const MarkdownDocumentRoute({required this.documentId});

  final String documentId;

  @override
  String get title => '文档';

  @override
  StrokeIcon? get sidebarIcon => null;

  @override
  String? get sidebarParent => '/markdown';

  @override
  String get sidebarGroupId => 'markdown';

  static const Permission routePermission = Permission.accessMarkdown;

  @override
  Permission get permission => MarkdownDocumentRoute.routePermission;

  @override
  Page<void> buildPage(BuildContext context, GoRouterState state) {
    return AppRoutes.buildPage(
      context,
      state,
      MarkdownDocumentScreen(documentId: documentId),
    );
  }
}
