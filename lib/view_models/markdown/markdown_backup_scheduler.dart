import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

import '../../core/services/markdown_library_service.dart';
import '../../core/services/node/node_settings_service.dart';
import '../../pages/markdown/models/markdown_backup_models.dart';
import '../../pages/markdown/models/markdown_models.dart';

/// 应用级每日备份触发器。
///
/// 时间判断只使用客户端本地时间。它刻意不做“启动后检查今天是否漏跑”：
/// 只有计划前已成功武装、且相邻轮询跨过计划点，或请求在计划前发起并跨点，
/// 才允许触发。节点离线、休眠和长时间挂起因此不会在恢复后补发旧任务。
///
/// 不会定时轮询 `markdown_backup_status`：只在启动、切节点、配置保存、
/// 计划时点到达和错误退避重试时查询；空闲时不保留周期定时器。
class MarkdownBackupScheduler {
  MarkdownBackupScheduler({
    required MarkdownBackupApi api,
    required NodeSettingsService nodes,
    required VoidCallback resetNodeGeneration,
    DateTime Function()? now,
    this.adjacentPollWindow = const Duration(seconds: 105),
  }) : _api = api,
       _nodes = nodes,
       _resetNodeGeneration = resetNodeGeneration,
       _now = now ?? DateTime.now {
    _nodeId = _nodes.activeNodeId.value;
    _nodeWorker = ever<String>(_nodes.activeNodeId, _onNodeChanged);
  }

  final MarkdownBackupApi _api;
  final NodeSettingsService _nodes;
  final VoidCallback _resetNodeGeneration;
  final DateTime Function() _now;
  final Duration adjacentPollWindow;

  Worker? _nodeWorker;
  Timer? _timer;
  late String _nodeId;
  int _generation = 0;
  bool _disposed = false;
  bool _started = false;
  bool _paused = false;
  bool _checking = false;
  int _checkToken = 0;

  bool _unsupported = false;
  bool get unsupported => _unsupported;
  bool get suspended => _unsupported;

  int _statusFailures = 0;
  DateTime? _nextStatusRetryAt;

  DateTime? _armedScheduledAt;
  String? _armedDate;
  String? _armedTime;
  String? _attemptedDate;
  String? _missedDate;
  String? _lastScheduledDate;
  bool _cachedEnabled = false;
  String? _cachedDailyTime;
  bool _evaluated = false;

  void start() {
    if (_disposed) return;
    _started = true;
    _paused = false;
    unawaited(checkNow(force: true));
  }

  /// 应用进入后台/隐藏时销毁定时器；回到前台由 [resume] 重新按需创建。
  void pause() {
    if (_disposed || _paused) return;
    _paused = true;
    _timer?.cancel();
    _timer = null;
  }

  void resume() {
    if (_disposed) return;
    _paused = false;
    if (!_started) return;
    if (!_evaluated) {
      unawaited(checkNow(force: true));
      return;
    }
    // 回到前台不查询 status，只按已缓存配置重新武装未来时点；跨过已错过的计划不补发。
    final dailyTime = _cachedDailyTime;
    if (_cachedEnabled && dailyTime != null) {
      final next = _nextOccurrence(_now(), dailyTime);
      if (_lastScheduledDate != next.date && _attemptedDate != next.date) {
        _armedDate = next.date;
        _armedTime = dailyTime;
        _armedScheduledAt = next.scheduledAt;
      } else {
        _armedScheduledAt = null;
        _armedDate = null;
        _armedTime = null;
      }
    } else {
      _armedScheduledAt = null;
      _armedDate = null;
      _armedTime = null;
    }
    _restartTimer();
  }

  /// 用户在备份设置里保存配置后调用：重新读取配置并武装下一次计划。
  void onConfigChanged() {
    if (_disposed) return;
    _nextStatusRetryAt = null;
    unawaited(checkNow(force: true));
  }

  void _restartTimer() {
    _timer?.cancel();
    _timer = null;
    if (_disposed || !_started || _paused || _unsupported) return;
    // 只在最近的「计划时点」或「错误退避重试」创建单次定时器，空闲时不保留轮询。
    DateTime? target = _armedScheduledAt;
    final retryAt = _nextStatusRetryAt;
    if (retryAt != null && (target == null || retryAt.isBefore(target))) {
      target = retryAt;
    }
    if (target == null) return;
    var delay = target.difference(_now());
    if (delay.isNegative) delay = Duration.zero;
    _timer = Timer(delay + const Duration(milliseconds: 50), () {
      _timer = null;
      unawaited(checkNow());
    });
  }

  void _onNodeChanged(String nextNode) {
    if (_disposed || nextNode == _nodeId) return;
    _nodeId = nextNode;
    _generation++;
    _checkToken++;
    _checking = false;
    _unsupported = false;
    _statusFailures = 0;
    _nextStatusRetryAt = null;
    _armedScheduledAt = null;
    _armedDate = null;
    _armedTime = null;
    _attemptedDate = null;
    _missedDate = null;
    _lastScheduledDate = null;
    _cachedEnabled = false;
    _cachedDailyTime = null;
    _evaluated = false;
    _resetNodeGeneration();
    unawaited(checkNow(force: true));
  }

  bool _isCurrent(int generation, String nodeId) =>
      !_disposed && generation == _generation && nodeId == _nodeId;

  /// [force] 只绕过状态读取失败的退避，不绕过计划时点、去重或旧节点挂起。
  Future<void> checkNow({bool force = false}) async {
    if (_disposed || _checking || _unsupported) return;
    final startedAt = _now();
    final retryAt = _nextStatusRetryAt;
    if (!force && retryAt != null && startedAt.isBefore(retryAt)) return;

    _checking = true;
    final token = ++_checkToken;
    final generation = _generation;
    final nodeId = _nodeId;
    try {
      final config = await _api.getBackupConfig();
      if (!_isCurrent(generation, nodeId) || token != _checkToken) return;
      // 关闭自动备份时只需要配置来解除武装，不需要查询备份状态。
      final status = config.enabled
          ? await _api.getBackupStatus()
          : const MarkdownBackupStatus();
      if (!_isCurrent(generation, nodeId) || token != _checkToken) return;

      _statusFailures = 0;
      _nextStatusRetryAt = null;
      _unsupported = false;
      await _evaluate(
        config: config,
        status: status,
        startedAt: startedAt,
        generation: generation,
        nodeId: nodeId,
      );
    } catch (error) {
      if (!_isCurrent(generation, nodeId) || token != _checkToken) return;
      final exception = error is MarkdownException
          ? error
          : MarkdownException.from(error);
      if (exception.code == 'markdown_node_changed') return;
      if (exception.code == 'markdown_backup_unsupported') {
        _unsupported = true;
        _armedDate = null;
        _armedTime = null;
        _armedScheduledAt = null;
        _restartTimer();
        return;
      }
      _statusFailures++;
      final exponent = _statusFailures - 1;
      final minutes = exponent >= 6 ? 60 : 1 << exponent;
      final delay = Duration(minutes: minutes.clamp(1, 60));
      _nextStatusRetryAt = _now().add(delay);
    } finally {
      if (!_disposed && token == _checkToken) {
        _checking = false;
        _restartTimer();
      }
    }
  }

  Future<void> _evaluate({
    required MarkdownBackupConfig config,
    required MarkdownBackupStatus status,
    required DateTime startedAt,
    required int generation,
    required String nodeId,
  }) async {
    final now = _now();
    final schedule = _nextOccurrence(startedAt, config.dailyTime);
    final requestCrossed =
        startedAt.isBefore(schedule.scheduledAt) &&
        !now.isBefore(schedule.scheduledAt) &&
        schedule.date == _dateKey(schedule.scheduledAt);

    final armedDate = _armedDate;
    final armedTime = _armedTime;
    final armedAt = _armedScheduledAt;
    var candidateDate = '';

    if (requestCrossed) {
      candidateDate = schedule.date;
    } else if (armedDate != null &&
        armedTime == config.dailyTime &&
        armedAt != null &&
        !now.isBefore(armedAt)) {
      // 单次计划定时器应在约 105 秒窗口内执行；休眠/离线迟到过久则记错过不补发。
      final lateBy = startedAt.difference(armedAt);
      if (!lateBy.isNegative && lateBy <= adjacentPollWindow) {
        candidateDate = armedDate;
      } else {
        _missedDate = armedDate;
      }
      _armedDate = null;
      _armedTime = null;
      _armedScheduledAt = null;
    }

    if (candidateDate.isNotEmpty) {
      final done =
          _attemptedDate == candidateDate ||
          _missedDate == candidateDate ||
          status.lastScheduledDate == candidateDate;
      if (config.enabled && !done) {
        _attemptedDate = candidateDate;
        await _runAutomatic(
          candidateDate,
          generation: generation,
          nodeId: nodeId,
        );
        if (!_isCurrent(generation, nodeId)) return;
      } else if (!config.enabled) {
        _missedDate = candidateDate;
      }
    }

    // 无论本轮是否触发，都为下一次计划重新武装。启动时已过点不会补当天，
    // 而是从当前时刻开始等待下一次（含 00:00 的前一日深夜）。
    final next = _nextOccurrence(now, config.dailyTime);
    _lastScheduledDate = status.lastScheduledDate;
    _cachedEnabled = config.enabled;
    _cachedDailyTime = config.dailyTime;
    _evaluated = true;
    if (config.enabled &&
        startedAt.isBefore(next.scheduledAt) &&
        status.lastScheduledDate != next.date &&
        _attemptedDate != next.date) {
      _armedDate = next.date;
      _armedTime = config.dailyTime;
      _armedScheduledAt = next.scheduledAt;
    } else {
      _armedDate = null;
      _armedTime = null;
      _armedScheduledAt = null;
    }
  }

  Future<void> _runAutomatic(
    String scheduledDate, {
    required int generation,
    required String nodeId,
  }) async {
    try {
      await _api.runBackup(force: false, scheduledDate: scheduledDate);
    } catch (error) {
      if (!_isCurrent(generation, nodeId)) return;
      final exception = error is MarkdownException
          ? error
          : MarkdownException.from(error);
      if (exception.code == 'markdown_backup_unsupported') {
        _unsupported = true;
        _restartTimer();
      }
      // 其他失败也保留 _attemptedDate：当天绝不自动重试。
    }
  }

  static _BackupOccurrence _nextOccurrence(DateTime now, String hhmm) {
    final parts = hhmm.split(':');
    final hour = int.tryParse(parts.first) ?? 20;
    final minute = parts.length == 2 ? int.tryParse(parts[1]) ?? 0 : 0;
    final today = DateTime(now.year, now.month, now.day, hour, minute);
    if (now.isBefore(today)) {
      return _BackupOccurrence(_dateKey(today), today);
    }
    final tomorrow = DateTime(now.year, now.month, now.day + 1, hour, minute);
    return _BackupOccurrence(_dateKey(tomorrow), tomorrow);
  }

  static String _dateKey(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _timer?.cancel();
    _nodeWorker?.dispose();
    _nodeWorker = null;
  }
}

class _BackupOccurrence {
  const _BackupOccurrence(this.date, this.scheduledAt);

  final String date;
  final DateTime scheduledAt;
}
