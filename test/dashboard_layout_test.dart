import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/routes/role_manager.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_service.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('概览布局持久化', () {
    test('首次使用保留原有指标和六个功能入口', () async {
      final service = DashboardLayoutService();
      await service.ensureInitialized();

      expect(service.widgetIds, DashboardWidgetCatalog.defaultIds);
      expect(
        service.widgetIds,
        containsAll(<String>[
          DashboardWidgets.cpu,
          DashboardWidgets.memory,
          DashboardWidgets.rx,
          DashboardWidgets.tx,
          DashboardWidgets.capture,
          DashboardWidgets.ledger,
          DashboardWidgets.aliyun,
          DashboardWidgets.tools,
          DashboardWidgets.media,
          DashboardWidgets.lanTransfer,
        ]),
      );
      expect(
        service.widgetIds,
        isNot(contains(DashboardWidgets.ledgerInsight)),
      );
    });

    test('空布局是用户的明确选择，重新加载后不能回填默认组件', () async {
      SharedPreferences.setMockInitialValues({
        DashboardLayoutService.storageKey: <String>[],
      });
      final service = DashboardLayoutService();
      await service.ensureInitialized();

      expect(service.widgetIds, isEmpty);
    });

    test('移除后保存，再次初始化仍保持移除状态', () async {
      final service = DashboardLayoutService();
      await service.ensureInitialized();
      await service.remove(DashboardWidgets.cpu);

      final reopened = DashboardLayoutService();
      await reopened.ensureInitialized();

      expect(reopened.widgetIds, isNot(contains(DashboardWidgets.cpu)));
      expect(reopened.widgetIds, contains(DashboardWidgets.memory));
    });

    test('重复和未知组件 id 会被清理', () async {
      SharedPreferences.setMockInitialValues({
        DashboardLayoutService.storageKey: <String>[
          DashboardWidgets.cpu,
          DashboardWidgets.cpu,
          'unknown_widget',
          DashboardWidgets.memory,
        ],
      });
      final service = DashboardLayoutService();
      await service.ensureInitialized();

      expect(service.widgetIds, <String>[
        DashboardWidgets.cpu,
        DashboardWidgets.memory,
      ]);
    });

    test('存储类型损坏时回退默认布局', () async {
      SharedPreferences.setMockInitialValues({
        DashboardLayoutService.storageKey: 'not-a-list',
      });
      final service = DashboardLayoutService();
      await service.ensureInitialized();

      expect(service.widgetIds, DashboardWidgetCatalog.defaultIds);
    });

    test('恢复默认会清掉自定义顺序和移除结果', () async {
      final service = DashboardLayoutService();
      await service.ensureInitialized();
      await service.remove(DashboardWidgets.cpu);
      await service.reset();

      expect(service.widgetIds, DashboardWidgetCatalog.defaultIds);
    });
  });

  group('概览组件目录', () {
    test('id 唯一，功能入口都指向已注册路由', () {
      final ids = DashboardWidgetCatalog.all.map((item) => item.id).toList();
      expect(ids.toSet().length, ids.length);
      final locations = AppRoutes.knownRoutes
          .map((route) => route.location)
          .toSet();
      for (final definition in DashboardWidgetCatalog.all) {
        if (definition.kind == DashboardWidgetKind.feature) {
          expect(definition.route, isNotNull, reason: definition.id);
          expect(
            locations,
            contains(definition.location),
            reason: definition.id,
          );
        }
      }
    });
  });

  group('概览组件可用性', () {
    test('远程模式复用路由的不支持名单', () {
      final capture = DashboardWidgetCatalog.byId[DashboardWidgets.capture]!;
      final ledger = DashboardWidgetCatalog.byId[DashboardWidgets.ledger]!;

      expect(
        DashboardLayoutService.isAvailable(capture, remoteMode: true),
        isFalse,
      );
      expect(
        DashboardLayoutService.isAvailable(capture, remoteMode: false),
        isTrue,
      );
      expect(
        DashboardLayoutService.isAvailable(ledger, remoteMode: true),
        isTrue,
      );
    });

    test('节点请求在远程始终可用，本机仅在节点服务启用时显示', () {
      final requests =
          DashboardWidgetCatalog.byId[DashboardWidgets.nodeRequests]!;

      expect(
        DashboardLayoutService.isRenderable(
          requests,
          remoteMode: true,
          localNodeEnabled: false,
        ),
        isTrue,
      );
      expect(
        DashboardLayoutService.isRenderable(
          requests,
          remoteMode: true,
          localNodeEnabled: true,
        ),
        isTrue,
      );
      expect(
        DashboardLayoutService.isRenderable(
          requests,
          remoteMode: false,
          localNodeEnabled: false,
        ),
        isFalse,
      );
      expect(
        DashboardLayoutService.isRenderable(
          requests,
          remoteMode: false,
          localNodeEnabled: true,
        ),
        isTrue,
      );
    });

    test('无权限的入口不进入组件库和页面', () {
      RoleManager.currentUserRole = UserRole.guest;
      addTearDown(() => RoleManager.currentUserRole = UserRole.creator);
      final ledger = DashboardWidgetCatalog.byId[DashboardWidgets.ledger]!;

      expect(
        DashboardLayoutService.isAvailable(ledger, remoteMode: false),
        isFalse,
      );
    });
  });

  group('概览组件排序', () {
    test('只重排可见组件，隐藏组件仍占据原来的位置', () {
      const allIds = <String>['a', 'hidden', 'b', 'c'];
      final reordered = DashboardLayoutService.reorderVisibleIds(
        allIds: allIds,
        visibleIds: <String>['a', 'b', 'c'],
        oldIndex: 0,
        newIndex: 2,
      );

      expect(reordered, <String>['b', 'hidden', 'c', 'a']);
    });

    test('向后移动时按最终插入位置计算', () {
      const allIds = <String>['a', 'b', 'c', 'd'];
      final reordered = DashboardLayoutService.reorderVisibleIds(
        allIds: allIds,
        visibleIds: allIds,
        oldIndex: 3,
        newIndex: 0,
      );

      expect(reordered, <String>['d', 'a', 'b', 'c']);
    });
  });
}
