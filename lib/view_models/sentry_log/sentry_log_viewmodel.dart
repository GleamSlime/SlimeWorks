import 'dart:convert';
import 'package:get/get.dart';
import 'package:slime_works/core/utils/app_error.dart';
import 'package:get_it/get_it.dart';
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
  final RxInt totalEvents = 0.obs;
  final RxInt currentOffset = 0.obs;
  final int pageSize = 50;

  final RxString currentNodeId = ''.obs;

  SentrySettingsService? _sentrySettings;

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
  }

  Future<void> switchNode(String nodeId) async {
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
  }

  Future<void> loadInitialData() async {
    isLoading.value = true;
    try {
      await Future.wait([loadProjects(), loadStats(), loadEvents()]);
    } catch (e) {
      errorMessage.value = '加载数据失败: $e';
      _logger.error('加载Sentry日志数据失败: $e');
    } finally {
      isLoading.value = false;
    }
  }

  Future<void> loadEvents() async {
    errorMessage.value = '';
    try {
      if (isLocal) {
        final result = await sentryLogQuery(
          projectId: selectedProjectId.value.isEmpty ? null : selectedProjectId.value,
          level: selectedLevel.value.isEmpty ? null : selectedLevel.value,
          query: searchQuery.value.isEmpty ? null : searchQuery.value,
          environment: selectedEnvironment.value.isEmpty ? null : selectedEnvironment.value,
          startTime: startTimeIso,
          endTime: endTimeIso,
          offset: BigInt.from(currentOffset.value),
          limit: BigInt.from(pageSize),
        );

        final parsed = _asMap(jsonDecode(result));
        final eventList = _asMapList(parsed?['events']);
        totalEvents.value = _asInt(parsed?['total']);
        events.value = eventList;
      } else {
        final result = await _sentrySettings!.fetchRemoteLogs(
          projectId: selectedProjectId.value.isEmpty ? null : selectedProjectId.value,
          level: selectedLevel.value.isEmpty ? null : selectedLevel.value,
          query: searchQuery.value.isEmpty ? null : searchQuery.value,
          environment: selectedEnvironment.value.isEmpty ? null : selectedEnvironment.value,
          startTime: startTimeIso,
          endTime: endTimeIso,
          offset: currentOffset.value,
          limit: pageSize,
        );

        final eventList = _asMapList(result['events']);
        totalEvents.value = _asInt(result['total']);
        events.value = eventList;
      }
    } catch (e) {
      errorMessage.value = AppError.from(e).message;
      _logger.error('加载Sentry事件失败: $e');
      rethrow;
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
    try {
      if (isLocal) {
        final result = await sentryLogQuery(
          projectId: selectedProjectId.value.isEmpty ? null : selectedProjectId.value,
          level: selectedLevel.value.isEmpty ? null : selectedLevel.value,
          query: searchQuery.value.isEmpty ? null : searchQuery.value,
          environment: selectedEnvironment.value.isEmpty ? null : selectedEnvironment.value,
          startTime: startTimeIso,
          endTime: endTimeIso,
          offset: BigInt.from(currentOffset.value),
          limit: BigInt.from(pageSize),
        );

        final parsed = _asMap(jsonDecode(result));
        final eventList = _asMapList(parsed?['events']);
        events.addAll(eventList);
      } else {
        final result = await _sentrySettings!.fetchRemoteLogs(
          projectId: selectedProjectId.value.isEmpty ? null : selectedProjectId.value,
          level: selectedLevel.value.isEmpty ? null : selectedLevel.value,
          query: searchQuery.value.isEmpty ? null : searchQuery.value,
          environment: selectedEnvironment.value.isEmpty ? null : selectedEnvironment.value,
          startTime: startTimeIso,
          endTime: endTimeIso,
          offset: currentOffset.value,
          limit: pageSize,
        );

        final eventList = _asMapList(result['events']);
        events.addAll(eventList);
      }
    } catch (e) {
      currentOffset.value = previousOffset;
      loadMoreError.value = AppError.from(e).message;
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
