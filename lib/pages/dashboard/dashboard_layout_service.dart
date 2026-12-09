import 'dart:io';

import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/routes/app_sidebars.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';

/// 概览布局：只持久化组件 id 与顺序，不保存节点数据。
class DashboardLayoutService extends GetxService {
  static const String storageKey = 'dashboard_widget_ids_v1';

  final RxList<String> _widgetIds = <String>[].obs;
  final RxBool isReady = false.obs;
  Future<DashboardLayoutService>? _initializing;

  SharedPreferences? _prefs;
  Future<void> _writeQueue = Future<void>.value();

  List<String> get widgetIds => List.unmodifiable(_widgetIds);

  Future<DashboardLayoutService> ensureInitialized() {
    if (isReady.value) return Future.value(this);
    return _initializing ??= _load();
  }

  Future<DashboardLayoutService> _load() async {
    _prefs = await SharedPreferences.getInstance();
    final stored = _prefs?.get(storageKey);
    if (stored is List) {
      final valid = <String>[];
      final seen = <String>{};
      for (final raw in stored) {
        final id = raw?.toString() ?? '';
        if (!seen.add(id) || !DashboardWidgetCatalog.byId.containsKey(id)) {
          continue;
        }
        valid.add(id);
      }
      _widgetIds.assignAll(valid);
    } else {
      _widgetIds.assignAll(DashboardWidgetCatalog.defaultIds);
      await _persist();
    }
    isReady.value = true;
    return this;
  }

  bool contains(String id) => _widgetIds.contains(id);

  Future<void> add(String id) async {
    if (!DashboardWidgetCatalog.byId.containsKey(id) || contains(id)) return;
    _widgetIds.add(id);
    await _persist();
  }

  Future<void> remove(String id) async {
    if (!_widgetIds.remove(id)) return;
    await _persist();
  }

  Future<void> reorder(int oldIndex, int newIndex) async {
    if (oldIndex == newIndex || oldIndex < 0 || oldIndex >= _widgetIds.length) {
      return;
    }
    var target = newIndex;
    if (target > oldIndex) target -= 1;
    final id = _widgetIds.removeAt(oldIndex);
    _widgetIds.insert(target.clamp(0, _widgetIds.length), id);
    await _persist();
  }

  Future<void> replaceOrder(List<String> ids) async {
    final current = _widgetIds.toList();
    final incoming = ids.toSet();
    // 只接受当前布局的完整重排，避免可见列表把隐藏组件误删。
    if (current.length != ids.length ||
        !current.every(incoming.contains) ||
        incoming.length != ids.length) {
      return;
    }
    _widgetIds.assignAll(ids);
    await _persist();
  }

  Future<void> reset() async {
    _widgetIds.assignAll(DashboardWidgetCatalog.defaultIds);
    await _persist();
  }

  Future<void> _persist() {
    final snapshot = List<String>.from(_widgetIds);
    final write = _writeQueue.catchError((_) {}).then((_) async {
      await _prefs?.setStringList(storageKey, snapshot);
    });
    _writeQueue = write;
    return write;
  }

  /// 远程不可用、无权限或当前平台不支持时，只从本次渲染中过滤，不改用户布局。
  static bool isAvailable(
    DashboardWidgetDefinition definition, {
    required bool remoteMode,
  }) {
    final route = definition.route;
    if (route == null) return true;
    return RouteAccessPolicy.canShow(
      route,
      remoteMode: remoteMode,
      mobilePlatform: Platform.isAndroid || Platform.isIOS,
    );
  }

  /// 运行时条件不满足时只隐藏渲染，用户添加的组件与顺序仍保留。
  static bool isRenderable(
    DashboardWidgetDefinition definition, {
    required bool remoteMode,
    required bool localNodeEnabled,
  }) {
    if (definition.id == DashboardWidgets.nodeRequests && !localNodeEnabled) {
      return false;
    }
    return isAvailable(definition, remoteMode: remoteMode);
  }

  /// 分区内拖动：把可见顺序映射回完整布局，隐藏项的位置保持不变。
  static List<String> reorderVisibleIds({
    required List<String> allIds,
    required List<String> visibleIds,
    required int oldIndex,
    required int newIndex,
  }) {
    if (oldIndex < 0 ||
        oldIndex >= visibleIds.length ||
        newIndex < 0 ||
        newIndex > visibleIds.length) {
      return allIds;
    }
    final reorderedVisible = List<String>.from(visibleIds);
    final moved = reorderedVisible.removeAt(oldIndex);
    reorderedVisible.insert(newIndex, moved);

    final visibleQueue = List<String>.from(reorderedVisible);
    var visibleIndex = 0;
    return [
      for (final id in allIds)
        if (visibleIds.contains(id)) visibleQueue[visibleIndex++] else id,
    ];
  }
}
