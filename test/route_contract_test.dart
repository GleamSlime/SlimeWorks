import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:slime_works/core/models/library_home_collection.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/routes/app_sidebars.dart';
import 'package:slime_works/core/routes/role_manager.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';

void main() {
  group('路由注册表契约', () {
    test('真实路由树中的每个页面都能被 routeAt 识别', () {
      final missing = <String>[];

      void visit(List<RouteBase> routes, String parentPath) {
        for (final route in routes) {
          if (route is! GoRoute) continue;
          final fullPath = route.path.startsWith('/')
              ? route.path
              : '$parentPath/${route.path}';
          final samplePath = fullPath.replaceAll(
            RegExp(r':[^/]+'),
            'contract-value',
          );
          // 非 typed 的手工路由没有 AppRouteData，不参与权限和面包屑反查。
          if (samplePath == '/style-showcase') continue;
          if (AppRoutes.routeAt(samplePath) == null) {
            missing.add(fullPath);
          }
          visit(route.routes, fullPath);
        }
      }

      visit($appRoutes, '');
      expect(
        missing,
        isEmpty,
        reason: '以下路由未登记到 knownRoutes: ${missing.join(', ')}',
      );
    });

    test('设备日志直达参数会保留在 URL 中', () {
      const route = SentryLogRoute(
        deviceOnly: true,
        deviceId: 'dev_mobile',
      );
      final uri = Uri.parse(route.location);
      expect(uri.path, '/sentry-log');
      expect(uri.queryParameters, {
        'device-id': 'dev_mobile',
        'device-only': 'true',
      });
      expect(route.title, '本设备诊断日志');
    });

    test('侧栏父级必须能反查到已登记路由', () {
      final invalidParents = <String>[];
      for (final route in AppRoutes.knownRoutes.whereType<AppRouteData>()) {
        final parent = route.sidebarParent;
        if (parent != null && AppRoutes.routeAt(parent) == null) {
          invalidParents.add('${route.location} -> $parent');
        }
      }
      expect(invalidParents, isEmpty, reason: invalidParents.join(', '));
    });

    test('已移除图片工具占位路由且不再默认隐藏侧栏', () {
      for (final path in ['/image-tools', '/image-toolbox']) {
        expect(AppRoutes.routeAt(path), isNull, reason: path);
        expect(sidebarDefaultHidden(path), isFalse, reason: path);
      }
    });

    test('流水账与米家子菜单收敛为单页入口，旧路径重定向到页签', () {
      RoleManager.setUserRole(UserRole.creator);
      final locations = <String>{};
      for (final group in buildSidebarGroupsFromRoutes(remoteMode: false)) {
        for (final item in group.items) {
          locations.add(item.route.location);
          for (final child in item.children ?? const <SidebarMenuItem>[]) {
            locations.add(child.route.location);
          }
        }
      }
      expect(locations, contains('/ledger'));
      expect(locations, contains('/mijia'));
      for (final legacy in <String>[
        ...kLegacyLedgerTabPaths.keys,
        ...kLegacyMijiaTabPaths.keys,
      ]) {
        expect(locations, isNot(contains(legacy)), reason: legacy);
      }

      final ledgerTarget = Uri.parse(legacyTabRedirectLocation(Uri.parse('/ledger/accounts'))!);
      expect(ledgerTarget.path, '/ledger');
      expect(ledgerTarget.queryParameters, {'tab': 'accounts'});

      final mijiaTarget = Uri.parse(
        legacyTabRedirectLocation(Uri.parse('/mijia/stats?did=plug%2F42'))!,
      );
      expect(mijiaTarget.path, '/mijia');
      expect(mijiaTarget.queryParameters, {'tab': 'stats', 'did': 'plug/42'});

      expect(const LedgerRoute(tab: 'templates').location, '/ledger?tab=templates');
      final mijiaRoute = Uri.parse(const MijiaRoute(tab: 'stats', did: 'plug/42').location);
      expect(mijiaRoute.path, '/mijia');
      expect(mijiaRoute.queryParameters, {'tab': 'stats', 'did': 'plug/42'});
      expect(AppRoutes.routeAt('/ledger?tab=accounts'), isA<LedgerRoute>());
      expect(AppRoutes.routeAt('/mijia?tab=stats'), isA<MijiaRoute>());
    });

    test('非 typed 路由登记表不与 typed 元数据重复', () {
      // typed 路由的权限写在 RouteData.routePermission 里；出现在登记表说明
      // 元数据缺失，权限会出现两份来源。
      for (final path in kNonTypedRoutePermissions.keys) {
        expect(
          AppRoutes.routeAt(path),
          isNull,
          reason: '$path 已在 knownRoutes 中，权限应写在路由元数据里',
        );
      }
    });
  });

  group('书库首页更多列表路由契约', () {
    test('收藏、阅读时间最长与最近阅读均登记且可远程进入', () {
      for (final kind in LibraryHomeCollectionKind.values) {
        final path = '/collection/library/home/${kind.routeValue}';
        final route = AppRoutes.routeAt(path);
        expect(
          route,
          isA<CollectionLibraryHomeCollectionRoute>(),
          reason: path,
        );
        expect(route!.permission, Permission.accessCollection, reason: path);
        expect(
          CollectionLibraryHomeCollectionRoute(kind: kind.routeValue).title,
          kind.title,
        );
        expect(
          CollectionLibraryHomeCollectionRoute(kind: kind.routeValue).location,
          path,
        );
        expect(
          RouteAccessPolicy.redirectPath(
            path,
            remoteMode: true,
            canAccess: (_) => true,
          ),
          isNull,
          reason: path,
        );
      }
    });
  });

  group('Markdown 路由契约', () {
    test('列表和正文均登记且远程模式可进入', () {
      expect(AppRoutes.routeAt('/markdown'), isA<MarkdownRoute>());
      expect(
        AppRoutes.routeAt('/markdown/document/doc-1'),
        isA<MarkdownDocumentRoute>(),
      );
      expect(
        RouteAccessPolicy.redirectPath(
          '/markdown/document/doc-1',
          remoteMode: true,
          canAccess: (_) => true,
        ),
        isNull,
      );
      expect(remoteUnsupportedPath('/markdown'), isFalse);
      expect(
        AppRoutes.parentLocationFor('/markdown/document/doc-1'),
        '/markdown',
      );
    });
  });

  group('路由访问策略', () {
    test('远程模式允许漫画、音乐、游戏进入本机页面', () {
      for (final path in [
        '/manga',
        '/manga/comic/123',
        '/music',
        '/game/library',
        '/game/detail/123',
      ]) {
        expect(
          RouteAccessPolicy.redirectPath(
            path,
            remoteMode: true,
            canAccess: (_) => true,
          ),
          isNull,
          reason: path,
        );
      }
    });

    test('远程模式其他本机专属工具深链仍统一回概览', () {
      for (final path in [
        '/lan-transfer',
        '/ncm-decrypt',
        '/local-tools',
        '/capture',
      ]) {
        expect(
          RouteAccessPolicy.redirectPath(
            path,
            remoteMode: true,
            canAccess: (_) => true,
          ),
          '/dashboard',
          reason: path,
        );
      }
    });

    test('本地小工具路由登记权限与远程隐藏前缀', () {
      final route = AppRoutes.routeAt('/local-tools');
      expect(route, isA<LocalToolsRoute>());
      expect(route!.permission, Permission.accessTools);
      expect(route.desktopOnly, isTrue);
      expect(remoteUnsupportedPath('/local-tools'), isTrue);
      expect(
        RouteAccessPolicy.redirectPath(
          '/local-tools',
          remoteMode: false,
          canAccess: (_) => true,
        ),
        isNull,
      );
    });

    test('压缩任务页与本机工具页在远程模式可进入（页面内再按能力过滤卡片）', () {
      for (final path in ['/tools', '/adaptive-compression']) {
        expect(
          RouteAccessPolicy.redirectPath(
            path,
            remoteMode: true,
            canAccess: (_) => true,
          ),
          isNull,
          reason: path,
        );
      }
      expect(AppRoutes.routeAt('/adaptive-compression'), isA<AdaptiveCompressionRoute>());
      expect(
        AppRoutes.parentLocationFor('/adaptive-compression'),
        isNull,
        reason: '任务页不作为侧栏子项，面包屑保持单级',
      );
    });

    test('远程模式侧栏保留本机内容模块并继续隐藏本机工具', () {
      RoleManager.setUserRole(UserRole.creator);
      final groups = buildSidebarGroupsFromRoutes(remoteMode: true);
      final locations = <String>{};
      for (final group in groups) {
        for (final item in group.items) {
          locations.add(item.route.location);
          for (final child in item.children ?? const <SidebarMenuItem>[]) {
            locations.add(child.route.location);
          }
        }
      }

      expect(locations, contains('/manga'));
      expect(locations, contains('/music'));
      expect(locations, contains('/game/library'));
      expect(locations, isNot(contains('/lan-transfer')));
    });

    test('本机模式与有权限的普通页面不被拦截', () {
      expect(
        RouteAccessPolicy.redirectPath(
          '/music',
          remoteMode: false,
          canAccess: (_) => true,
        ),
        isNull,
      );
      expect(
        RouteAccessPolicy.redirectPath(
          '/settings',
          remoteMode: true,
          canAccess: (_) => true,
        ),
        isNull,
      );
    });

    test('无权限页面仍按原规则回概览', () {
      expect(
        RouteAccessPolicy.redirectPath(
          '/module-management',
          remoteMode: false,
          canAccess: (permission) => permission != Permission.manageModules,
        ),
        '/dashboard',
      );
    });

    test('旧游戏子路由重定向到统一游戏页对应页签', () {
      const expected = <String, String>{
        '/game/home': '/game/library?tab=home',
        '/game/categories': '/game/library?tab=categories',
        '/game/stats': '/game/library?tab=stats',
        '/game/settings': '/game/library?tab=settings',
      };
      expected.forEach((String path, String target) {
        expect(
          RouteAccessPolicy.redirectPath(
            path,
            remoteMode: false,
            canAccess: (_) => true,
          ),
          target,
          reason: path,
        );
      });
      expect(
        RouteAccessPolicy.redirectPath(
          '/game/categories/',
          remoteMode: false,
          canAccess: (_) => true,
        ),
        '/game/library?tab=categories',
      );
      expect(
        RouteAccessPolicy.redirectPath(
          '/game/library?tab=stats',
          remoteMode: false,
          canAccess: (_) => true,
        ),
        isNull,
      );
      expect(
        RouteAccessPolicy.redirectPath(
          '/game/stats',
          remoteMode: false,
          canAccess: (_) => false,
        ),
        '/dashboard',
        reason: '无权限时仍优先拦回概览，不暴露重定向目标',
      );
      expect(legacyGameRedirectPath('/game/unknown'), isNull);
    });

    test('侧栏游戏入口收敛为单个游戏库，旧子路由不再单独挂载', () {
      RoleManager.setUserRole(UserRole.creator);
      final locations = <String>{};
      for (final group in buildSidebarGroupsFromRoutes()) {
        for (final item in group.items) {
          locations.add(item.route.location);
          for (final child in item.children ?? const <SidebarMenuItem>[]) {
            locations.add(child.route.location);
          }
        }
      }

      expect(locations, contains('/game/library'));
      expect(
        locations,
        isNot(contains('/game/categories')),
      );
      expect(locations, isNot(contains('/game/stats')));
      expect(locations, isNot(contains('/game/settings')));
      expect(locations, isNot(contains('/game/home')));
      expect(AppRoutes.routeAt('/game/categories'), isNotNull);
      expect(AppRoutes.routeAt('/game/stats'), isNotNull);
      expect(AppRoutes.routeAt('/game/settings'), isNotNull);
      expect(AppRoutes.routeAt('/game/home'), isNotNull);
    });
  });

  group('权限失败即拒绝', () {
    test('未登记的非 typed 路径一律拦回概览', () {
      // 反查不到元数据时不能放行，否则任何新加的直达链接都能绕过权限。
      for (final path in ['/not-registered', '/style-showcase-typo']) {
        expect(
          RouteAccessPolicy.redirectPath(
            path,
            remoteMode: false,
            canAccess: (_) => true,
          ),
          '/dashboard',
          reason: path,
        );
      }
    });

    test('已登记的非 typed 路由按登记权限判定', () {
      expect(
        RouteAccessPolicy.redirectPath(
          '/style-showcase',
          remoteMode: false,
          canAccess: (_) => true,
        ),
        isNull,
      );
      expect(
        RouteAccessPolicy.redirectPath(
          '/style-showcase',
          remoteMode: false,
          canAccess: (_) => false,
        ),
        '/dashboard',
      );
    });

    test('query 与 fragment 不参与权限反查', () {
      for (final path in ['/style-showcase?tab=2', '/style-showcase#top']) {
        expect(
          RouteAccessPolicy.redirectPath(
            path,
            remoteMode: false,
            canAccess: (_) => true,
          ),
          isNull,
          reason: path,
        );
      }
    });
  });

  group('开发用页面只在非生产构建可见', () {
    test('六个开发页面在非 release 构建可进入、release 拦回概览', () {
      expect(kDevOnlyPathPrefixes.length, 6);
      for (final path in kDevOnlyPathPrefixes) {
        expect(
          RouteAccessPolicy.redirectPath(
            path,
            remoteMode: false,
            canAccess: (_) => true,
            devOnlyVisible: true,
          ),
          isNull,
          reason: '$path 在非 release 构建应可进入',
        );
        expect(
          RouteAccessPolicy.redirectPath(
            path,
            remoteMode: false,
            canAccess: (_) => true,
            devOnlyVisible: false,
          ),
          '/dashboard',
          reason: '$path 在 release 构建应被拦截',
        );
      }
    });

    test('release 构建的侧栏不出现开发页面', () {
      RoleManager.setUserRole(UserRole.creator);
      final locations = <String>{};
      for (final group in buildSidebarGroupsFromRoutes(
        remoteMode: false,
        devOnlyVisible: false,
      )) {
        for (final item in group.items) {
          locations.add(item.route.location);
          for (final child in item.children ?? const <SidebarMenuItem>[]) {
            locations.add(child.route.location);
          }
        }
      }

      for (final path in kDevOnlyPathPrefixes) {
        expect(locations, isNot(contains(path)), reason: path);
      }
      // 开发页面之外的功能入口不受影响
      expect(locations, contains('/tools'));
    });
  });
}
