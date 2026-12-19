import 'dart:async';
import 'dart:convert';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/utils/app_error.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/services/node/node_alert_policy.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/sentry_settings_service.dart';
import 'package:slime_works/core/utils/logger.dart';

import 'package:slime_works/mock/seams/sentry_api_seam.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
const Loggers _logger = Loggers(name: 'Sentry日志VM');

/// 容错解析节点返回的 JSON 对象：类型不符时返回 null，由调用方走空态，
/// 不要让一条脏数据中断整轮刷新。
Map<String, dynamic>? _asMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) {
    return value.map((k, v) => MapEntry(k.toString(), v));
  }
  return null;
}

/// 容错解析对象数组，跳过非对象元素。
List<Map<String, dynamic>> _asMapList(Object? value) {
  if (value is! List) return const [];
  final out = <Map<String, dynamic>>[];
  for (final item in value) {
    final map = _asMap(item);
    if (map != null) out.add(map);
  }
  return out;
}

/// 兼容 int/double/数字字符串。
int _asInt(Object? value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? 0;
  return 0;
}

class SentryLogViewModel extends GetxController {
  final RxList<Map<String, dynamic>> events = <Map<String, dynamic>>[].obs;
  final RxList<Map<String, dynamic>> projects = <Map<String, dynamic>>[].obs;
  final RxMap<String, dynamic> stats = <String, dynamic>{}.obs;
  final RxBool isLoading = false.obs;
  final RxBool isLoadingMore = false.obs;
  final RxString errorMessage = ''.obs;
  final RxString loadMoreError = ''.obs;

  final RxString selectedProjectId = ''.obs;
  final RxString selectedLevel = ''.obs;
  final RxString searchQuery = ''.obs;
  final RxString selectedEnvironment = ''.obs;
  final Rxn<DateTime> startTime = Rxn<DateTime>();
  final Rxn<DateTime> endTime = Rxn<DateTime>();
  final RxSet<String> bookmarkedEventIds = <String>{}.obs;
  final RxInt totalEvents = 0.obs;
  final RxInt currentOffset = 0.obs;
  final int pageSize = 50;

  final RxString currentNodeId = ''.obs;

  /// SharedPreferences 中保存书签事件 ID 列表的键。
  static const String bookmarksPrefsKey = 'sentry_log_bookmarks';

  SentrySettingsService? _sentrySettings;
  Timer? _refreshTimer;
  int? _refreshTimerSeconds;
  bool _pageActive = true;
  bool _refreshing = false;
  bool _refreshFailureLogged = false;
  Future<void>? _bookmarksLoadFuture;
  int _eventRequestSeq = 0;
  Worker? _autoRefreshWorker;
  Worker? _intervalWorker;

  bool get isLocal => currentNodeId.value.isEmpty;

  /// 查询接口按 UTC ISO 字符串比较时间，避免本地时区偏移影响排序。
  String? get startTimeIso => startTime.value?.toUtc().toIso8601String();
  String? get endTimeIso => endTime.value?.toUtc().toIso8601String();

  /// 设置自定义时间范围，任一为空表示不限。
  void setTimeRange(DateTime? start, DateTime? end) {
    startTime.value = start;
    endTime.value = end;
  }

  /// 设置最近一段时间范围，传 null 清除时间筛选。
  void setQuickTimeRange(Duration? range) {
    if (range == null) {
      setTimeRange(null, null);
    } else {
      final end = DateTime.now();
      setTimeRange(end.subtract(range), end);
    }
  }

  @override
  void onInit() {
    super.onInit();
    _sentrySettings = GetIt.instance.get<SentrySettingsService>();
    currentNodeId.value = _sentrySettings?.selectedNodeId.value ?? '';
    final settings = _sentrySettings;
    if (settings != null) {
      _autoRefreshWorker = ever<bool>(
        settings.autoRefresh,
        (_) => _syncRefreshTimer(),
      );
      _intervalWorker = ever<int>(
        settings.refreshIntervalSeconds,
        (_) => _syncRefreshTimer(),
      );
    }
    _syncRefreshTimer();
    _bookmarksLoadFuture = loadBookmarks();
  }

  /// 是否已标记为重要日志。
  bool isBookmarked(String eventId) => bookmarkedEventIds.contains(eventId);

  /// 从本地偏好读取书签事件 ID。
  Future<void> loadBookmarks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(bookmarksPrefsKey) ?? const <String>[];
      bookmarkedEventIds.assignAll(
        saved.where((id) => id.trim().isNotEmpty),
      );
    } catch (e) {
      _logger.info('读取日志书签失败: $e');
    }
  }

  /// 切换事件书签并写入本地偏好。
  Future<void> toggleBookmark(String eventId) async {
    if (eventId.isEmpty) return;
    final pendingLoad = _bookmarksLoadFuture;
    if (pendingLoad != null) {
      await pendingLoad;
      _bookmarksLoadFuture = null;
    }
    if (!bookmarkedEventIds.remove(eventId)) {
      bookmarkedEventIds.add(eventId);
    }
    await _persistBookmarks();
  }

  Future<void> _persistBookmarks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids = bookmarkedEventIds.toList()..sort();
      await prefs.setStringList(bookmarksPrefsKey, ids);
    } catch (e) {
      _logger.info('保存日志书签失败: $e');
    }
  }

  /// 删除事件成功后清理对应书签，避免留下失效标记。
  Future<void> _removeBookmarks(Iterable<String> eventIds) async {
    var changed = false;
    for (final id in eventIds) {
      if (bookmarkedEventIds.remove(id)) changed = true;
    }
    if (changed) await _persistBookmarks();
  }

  @override
  void onClose() {
    _stopRefreshTimer();
    _autoRefreshWorker?.dispose();
    _intervalWorker?.dispose();
    super.onClose();
  }

  /// 页面可见且 App 在前台时启用定时刷新，自动刷新开关或间隔由设置服务驱动。
  void setPageActive(bool active) {
    if (_pageActive == active) return;
    _pageActive = active;
    _syncRefreshTimer();
    if (active && (_sentrySettings?.autoRefresh.value ?? false)) {
      unawaited(refreshEvents());
    }
  }

  void _stopRefreshTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    _refreshTimerSeconds = null;
  }

  void _syncRefreshTimer() {
    final enabled =
        _pageActive && (_sentrySettings?.autoRefresh.value ?? false);
    if (!enabled) {
      _stopRefreshTimer();
      return;
    }
    final seconds = (_sentrySettings?.refreshIntervalSeconds.value ?? 30)
        .clamp(1, 3600);
    if (_refreshTimer != null && _refreshTimerSeconds == seconds) return;
    _stopRefreshTimer();
    _refreshTimerSeconds = seconds;
    _refreshTimer = Timer.periodic(
      Duration(seconds: seconds),
      (_) => refreshEvents(),
    );
  }

  Future<void> switchNode(String nodeId) async {
    _stopRefreshTimer();
    _eventRequestSeq++;
    currentNodeId.value = nodeId;
    if (_sentrySettings != null) {
      await _sentrySettings!.setSelectedNodeId(nodeId);
    }
    events.clear();
    projects.clear();
    stats.clear();
    totalEvents.value = 0;
    currentOffset.value = 0;
    errorMessage.value = '';
    await loadInitialData();
    _syncRefreshTimer();
  }

  Future<void> loadInitialData() async {
    isLoading.value = true;
    try {
      await Future.wait([loadProjects(), loadStats(), loadEvents()]);
    } catch (e) {
      final message = _visibleNodeError(e);
      errorMessage.value = message.isEmpty ? '' : '加载数据失败: $message';
      _logger.error('加载Sentry日志数据失败: $e');
    } finally {
      isLoading.value = false;
    }
  }

  /// 本机模式屏蔽节点错误文案，远程模式保留节点状态提示。
  String _visibleNodeError(Object error) {
    final message = AppError.from(error).message;
    if (isLocal) return message;
    if (!GetIt.instance.isRegistered<NodeSettingsService>()) return message;
    return NodeAlertPolicy.filterStatusMessage(
      GetIt.instance<NodeSettingsService>(),
      message,
    );
  }

  /// 按当前筛选快照查询一页事件，避免请求期间筛选变化导致串页。
  Future<({List<Map<String, dynamic>> events, int total})> _fetchEvents({
    required int offset,
    required int limit,
  }) async {
    final projectId = selectedProjectId.value.isEmpty
        ? null
        : selectedProjectId.value;
    final level = selectedLevel.value.isEmpty ? null : selectedLevel.value;
    final query = searchQuery.value.isEmpty ? null : searchQuery.value;
    final environment = selectedEnvironment.value.isEmpty
        ? null
        : selectedEnvironment.value;
    final start = startTimeIso;
    final end = endTimeIso;
    if (isLocal) {
      final result = await sentryLogQuery(
        projectId: projectId,
        level: level,
        query: query,
        environment: environment,
        startTime: start,
        endTime: end,
        offset: BigInt.from(offset),
        limit: BigInt.from(limit),
      );
      final parsed = _asMap(jsonDecode(result));
      return (
        events: _asMapList(parsed?['events']),
        total: _asInt(parsed?['total']),
      );
    }
    final result = await _sentrySettings!.fetchRemoteLogs(
      projectId: projectId,
      level: level,
      query: query,
      environment: environment,
      startTime: start,
      endTime: end,
      offset: offset,
      limit: limit,
    );
    return (
      events: _asMapList(result['events']),
      total: _asInt(result['total']),
    );
  }

  Future<void> loadEvents() async {
    errorMessage.value = '';
    final seq = ++_eventRequestSeq;
    try {
      final result = await _fetchEvents(
        offset: currentOffset.value,
        limit: pageSize,
      );
      if (seq != _eventRequestSeq) return;
      totalEvents.value = result.total;
      events.value = result.events;
    } catch (e) {
      if (seq != _eventRequestSeq) return;
      errorMessage.value = _visibleNodeError(e);
      _logger.error('加载Sentry事件失败: $e');
      rethrow;
    }
  }

  /// 自动刷新只重拉第一页与总数，不打断正在进行的筛选或加载更多请求。
  Future<void> refreshEvents() async {
    if (!_pageActive ||
        _refreshing ||
        isLoading.value ||
        isLoadingMore.value) {
      return;
    }
    _refreshing = true;
    final seq = ++_eventRequestSeq;
    try {
      final result = await _fetchEvents(offset: 0, limit: pageSize);
      if (seq != _eventRequestSeq) return;
      events.value = result.events;
      totalEvents.value = result.total;
      currentOffset.value = 0;
      errorMessage.value = '';
      _refreshFailureLogged = false;
    } catch (e) {
      if (seq == _eventRequestSeq && !_refreshFailureLogged) {
        _refreshFailureLogged = true;
        _logger.info('自动刷新Sentry事件失败: $e');
      }
    } finally {
      _refreshing = false;
    }
  }

  Future<void> loadProjects() async {
    try {
      if (isLocal) {
        final result = await sentryLogGetProjects();
        final parsed = jsonDecode(result);
        projects.value = parsed is List ? _asMapList(parsed) : const [];
      } else {
        final result = await _sentrySettings!.fetchRemoteProjects();
        projects.value = result;
      }
    } catch (e) {
      _logger.error('加载Sentry项目失败: $e');
    }
  }

  Future<void> loadStats() async {
    try {
      if (isLocal) {
        final result = await sentryLogGetStats();
        final parsed = _asMap(jsonDecode(result));
        stats.value = parsed ?? <String, dynamic>{};
      } else {
        final result = await _sentrySettings!.fetchRemoteStats();
        stats.value = result;
      }
    } catch (e) {
      _logger.error('加载Sentry统计失败: $e');
    }
  }

  Future<void> reloadData() async {
    currentOffset.value = 0;
    await loadInitialData();
  }

  Future<void> applyFilter() async {
    currentOffset.value = 0;
    isLoading.value = true;
    try {
      await loadEvents();
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> loadMore() async {
    if (isLoadingMore.value ||
        (events.length >= totalEvents.value)) {
      return;
    }
    isLoadingMore.value = true;
    loadMoreError.value = '';
    final previousOffset = currentOffset.value;
    currentOffset.value = events.length;
    final seq = ++_eventRequestSeq;
    try {
      final result = await _fetchEvents(
        offset: currentOffset.value,
        limit: pageSize,
      );
      if (seq != _eventRequestSeq) return;
      events.addAll(result.events);
    } catch (e) {
      if (seq != _eventRequestSeq) return;
      currentOffset.value = previousOffset;
      loadMoreError.value = _visibleNodeError(e);
      _logger.error('加载更多Sentry事件失败: $e');
    } finally {
      isLoadingMore.value = false;
    }
  }

  Future<bool> deleteEvent(String eventId) async {
    try {
      bool result;
      if (isLocal) {
        result = await sentryLogDeleteEvent(eventId: eventId);
      } else {
        result = await _sentrySettings!.deleteRemoteEvent(eventId);
      }
      if (result) {
        events.removeWhere((e) => e['event_id'] == eventId);
        totalEvents.value--;
        await _removeBookmarks([eventId]);
        await loadStats();
      }
      return result;
    } catch (e) {
      _logger.error('删除Sentry事件失败: $e');
      return false;
    }
  }

  Future<int> deleteEvents(List<String> eventIds) async {
    try {
      int count;
      if (isLocal) {
        final c = await sentryLogDeleteEvents(eventIds: eventIds);
        count = c.toInt();
      } else {
        count = await _sentrySettings!.deleteRemoteEvents(eventIds);
      }
      events.removeWhere((e) => eventIds.contains(e['event_id']));
      totalEvents.value -= count;
      if (count > 0) await _removeBookmarks(eventIds);
      await loadStats();
      return count;
    } catch (e) {
      _logger.error('批量删除Sentry事件失败: $e');
      return 0;
    }
  }

  Future<String> exportLogs() async {
    try {
      if (isLocal) {
        return await sentryLogExportJson(
          projectId: selectedProjectId.value.isEmpty ? null : selectedProjectId.value,
          level: selectedLevel.value.isEmpty ? null : selectedLevel.value,
          query: searchQuery.value.isEmpty ? null : searchQuery.value,
          environment: selectedEnvironment.value.isEmpty ? null : selectedEnvironment.value,
          startTime: startTimeIso,
          endTime: endTimeIso,
        );
      } else {
        return await _sentrySettings!.exportRemoteLogs(
          projectId: selectedProjectId.value.isEmpty ? null : selectedProjectId.value,
          level: selectedLevel.value.isEmpty ? null : selectedLevel.value,
          query: searchQuery.value.isEmpty ? null : searchQuery.value,
          environment: selectedEnvironment.value.isEmpty ? null : selectedEnvironment.value,
          startTime: startTimeIso,
          endTime: endTimeIso,
        );
      }
    } catch (e) {
      _logger.error('导出Sentry日志失败: $e');
      return '';
    }
  }

  Future<void> updateProjectName(String projectId, String name) async {
    try {
      if (isLocal) {
        await sentryLogUpdateProjectName(projectId: projectId, name: name);
      } else {
        _logger.info('远程节点不支持更新项目名称');
      }
      await loadProjects();
    } catch (e) {
      _logger.error('更新项目名称失败: $e');
    }
  }

  Future<void> clearProjectEvents(String projectId) async {
    try {
      if (isLocal) {
        await sentryLogClearProjectEvents(projectId: projectId);
      } else {
        // 节点侧 `DELETE /sentry/projects/<id>/events` 一直实现着，
        // 之前这里却只写一行日志就刷新列表 —— 用户点带「不可撤销」确认的
        // 按钮，结果一条没少，属于纯假成功。现在真的发到节点。
        await GetIt.instance
            .get<SentrySettingsService>()
            .clearRemoteProjectEvents(projectId);
      }
      final clearedIds = events
          .where((e) => e['project_id']?.toString() == projectId)
          .map((e) => e['event_id']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();
      if (clearedIds.isNotEmpty) await _removeBookmarks(clearedIds);
      await loadInitialData();
    } catch (e) {
      _logger.error('清空项目事件失败: $e');
    }
  }

  StrokeIcon getLevelIcon(String level) {
    switch (level) {
      case 'fatal':
        return StrokeIcons.error;
      case 'error':
        return StrokeIcons.errorOutline;
      case 'warning':
        return StrokeIcons.warningAmber;
      case 'info':
        return StrokeIcons.infoOutline;
      case 'debug':
        return StrokeIcons.bugReport;
      default:
        return StrokeIcons.article;
    }
  }

  String formatTimestamp(String? timestamp) {
    if (timestamp == null || timestamp.isEmpty) return '-';
    try {
      final dt = DateTime.parse(timestamp);
      return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
          '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}';
    } catch (_) {
      return timestamp;
    }
  }
}
