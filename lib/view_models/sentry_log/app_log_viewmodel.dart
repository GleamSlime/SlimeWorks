import 'dart:async';
import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_rust/rust/api/logger.dart';

class AppLogEntry {
  final DateTime timestamp;
  final String rawTimestamp;
  final String level;
  final String message;
  final String source;
  final String rawLine;

  AppLogEntry({
    required this.timestamp,
    required this.rawTimestamp,
    required this.level,
    required this.message,
    required this.source,
    required this.rawLine,
  });
}

class AppLogViewModel extends GetxController {
  final RxList<AppLogEntry> entries = <AppLogEntry>[].obs;
  final RxBool isLoading = false.obs;
  final RxString searchQuery = ''.obs;
  final RxString selectedLevel = ''.obs;
  final RxBool autoScroll = true.obs;
  final RxBool isWatching = false.obs;

  /// 最近一次加载失败的原因；空串表示没有错误。
  ///
  /// 此前这里只有 `catch (e) { logger.error(...) }`，错误只进日志，界面
  /// 拿不到任何「为什么空」，于是把失败渲染成「暂无应用日志 / 点击「实时」
  /// 按钮开始收集」—— 用户以为功能没接好，实际是加载失败（节点连不上、
  /// 授权码错、模块未初始化……）。空态必须区分这两件事。
  final RxString errorMessage = ''.obs;

  ScrollController? scrollController;

  List<AppLogEntry> _allEntries = [];
  Timer? _refreshTimer;
  bool _pageActive = true;

  @override
  void onInit() {
    super.onInit();
    scrollController = ScrollController();
  }

  @override
  void onClose() {
    _refreshTimer?.cancel();
    scrollController?.dispose();
    super.onClose();
  }

  Future<void> loadLogs() async {
    isLoading.value = true;
    try {
      final dartLogs = Loggers.allLogs.toList();
      final rustLogs = await _loadRustLogs();

      final dartEntries = dartLogs.map((line) => _parseLine(line, source: 'dart')).toList();
      final rustEntries = rustLogs.map((line) => _parseLine(line, source: 'rust')).toList();

      _allEntries = [...dartEntries, ...rustEntries];
      _allEntries.sort((a, b) => a.timestamp.compareTo(b.timestamp));

      entries.value = _applyFilter(_allEntries);
      // 成功即清错误：否则修好一次之后空态还会一直挂着上一条失败原因
      errorMessage.value = '';
    } catch (e) {
      logger.error('加载应用日志失败: $e');
      // 界面要把这条显示出来，不能只落日志（见 errorMessage 的注释）
      errorMessage.value = '加载数据失败: $e';
    } finally {
      isLoading.value = false;
    }
  }

  void startWatching() {
    if (isWatching.value) return;
    isWatching.value = true;
    _syncRefreshTimer();
  }

  void stopWatching() {
    isWatching.value = false;
    _refreshTimer?.cancel();
    _refreshTimer = null;
  }

  /// 页面不可见或应用进入后台时销毁轮询；回到可见时若仍在实时采集则恢复。
  void setPageActive(bool active) {
    if (_pageActive == active) return;
    _pageActive = active;
    _syncRefreshTimer();
    if (active && isWatching.value) _pollNewLogs();
  }

  void _syncRefreshTimer() {
    if (isWatching.value && _pageActive) {
      _refreshTimer ??= Timer.periodic(const Duration(seconds: 2), (_) {
        _pollNewLogs();
      });
    } else {
      _refreshTimer?.cancel();
      _refreshTimer = null;
    }
  }

  Future<void> _pollNewLogs() async {
    try {
      final dartLogs = Loggers.allLogs.toList();
      final rustLogs = await _loadRustLogs();

      final dartEntries = dartLogs.map((line) => _parseLine(line, source: 'dart')).toList();
      final rustEntries = rustLogs.map((line) => _parseLine(line, source: 'rust')).toList();

      _allEntries = [...dartEntries, ...rustEntries];
      _allEntries.sort((a, b) => a.timestamp.compareTo(b.timestamp));

      final filtered = _applyFilter(_allEntries);
      final hadEntries = entries.length;
      entries.value = filtered;

      if (autoScroll.value && filtered.length > hadEntries && scrollController != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (scrollController!.hasClients) {
            scrollController!.animateTo(
              scrollController!.position.maxScrollExtent,
              duration: AppMotion.slow,
              curve: AppMotion.decelerate,
            );
          }
        });
      }
    } catch (e) {
      // 轮询失败也要显式暴露，不能静默保留旧日志让人以为监控正常。
      logger.error('轮询应用日志失败: $e');
      errorMessage.value = '加载数据失败: $e';
    }
  }

  Future<List<String>> _loadRustLogs() async {
    final logDir = await getLogDir();
    if (logDir == null || logDir.isEmpty) {
      // 目录不可用属于读取失败，不能伪装成「今天没有日志」。
      throw StateError('日志目录不可用');
    }

    final date = DateTime.now();
    final dateStr =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    final filePath = '$logDir/slime_works_$dateStr.log';

    final file = File(filePath);
    // 当天日志文件还没生成 = 真实查询成功且结果为空，可以正常返回空列表。
    if (!await file.exists()) return [];

    final content = await file.readAsString();
    return content.split('\n').where((line) => line.trim().isNotEmpty).toList();
  }

  AppLogEntry _parseLine(String line, {required String source}) {
    final regex = RegExp(
      r'^(\d{4}-\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}(?:[:.]\d+)?)\s+\[?(\w+)\]?\s+(.*)$',
    );
    final match = regex.matchAsPrefix(line);

    if (match != null) {
      final tsStr = match.group(1) ?? '';
      final level = match.group(2)?.toUpperCase() ?? 'INFO';
      final message = match.group(3) ?? line;

      DateTime ts;
      try {
        final clean = tsStr.replaceAll(RegExp(r'[:.]\d+$'), '');
        ts = DateTime.parse(clean);
      } catch (_) {
        ts = DateTime.now();
      }

      return AppLogEntry(
        timestamp: ts,
        rawTimestamp: tsStr,
        level: _normalizeLevel(level),
        message: message.trim(),
        source: source,
        rawLine: line,
      );
    }

    return AppLogEntry(
      timestamp: DateTime.now(),
      rawTimestamp: '',
      level: 'INFO',
      message: line.trim(),
      source: source,
      rawLine: line,
    );
  }

  String _normalizeLevel(String level) {
    final l = level.toUpperCase();
    if (l.contains('ERROR') || l.contains('ERR')) return 'ERROR';
    if (l.contains('WARN')) return 'WARN';
    if (l.contains('DEBUG') || l.contains('DBG')) return 'DEBUG';
    if (l.contains('INFO')) return 'INFO';
    return l;
  }

  List<AppLogEntry> _applyFilter(List<AppLogEntry> all) {
    var result = all;
    if (selectedLevel.value.isNotEmpty) {
      result = result.where((e) => e.level == selectedLevel.value).toList();
    }
    if (searchQuery.value.isNotEmpty) {
      final q = searchQuery.value.toLowerCase();
      result = result.where((e) => e.rawLine.toLowerCase().contains(q)).toList();
    }
    return result;
  }

  void setSearchQuery(String query) {
    searchQuery.value = query;
    entries.value = _applyFilter(_allEntries);
  }

  void setLevelFilter(String level) {
    selectedLevel.value = level;
    entries.value = _applyFilter(_allEntries);
  }

  void clearFilters() {
    searchQuery.value = '';
    selectedLevel.value = '';
    entries.value = _applyFilter(_allEntries);
  }
}
