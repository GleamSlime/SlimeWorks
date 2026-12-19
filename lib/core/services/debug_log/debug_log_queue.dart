import 'dart:async';

import 'package:flutter/foundation.dart';

import 'debug_log_models.dart';

/// 发送器：返回是否已被节点接受。实现方不得抛异常到队列外。
typedef DebugLogSender = Future<bool> Function(List<DebugLogEvent> batch);

/// 一次冲刷的明确结果，供“立即发送”给出即时反馈。
enum DebugLogFlushResult { sent, failed, empty, skipped }

/// 有界批次队列。只在事件循环中运行，不做磁盘持久化，避免额外 I/O 影响 UI。
class DebugLogQueue {
  DebugLogQueue({
    required this.sender,
    this.maxEvents = 1200,
    this.maxHistoryEvents = 2000,
    this.batchSize = 100,
    this.flushInterval = const Duration(seconds: 5),
    this.maxBatchChars = 240000,
    this.backoffBase = const Duration(seconds: 5),
    this.backoffMax = const Duration(minutes: 2),
  });

  final DebugLogSender sender;
  final int maxEvents;

  /// 本机采集历史上限；发送成功也保留，供离线查看本设备日志。
  final int maxHistoryEvents;
  final int batchSize;
  final Duration flushInterval;
  final int maxBatchChars;
  final Duration backoffBase;
  final Duration backoffMax;

  final List<DebugLogEvent> _events = <DebugLogEvent>[];
  final List<DebugLogEvent> _history = <DebugLogEvent>[];
  Timer? _timer;
  bool _flushing = false;
  bool _disposed = false;
  int _consecutiveFailures = 0;
  DateTime? _retryAt;
  int _droppedEvents = 0;
  int _sentEvents = 0;
  DateTime? _lastSuccessAt;
  String _lastError = '';

  int get pendingCount => _events.length;

  /// 本机保留的最近事件历史，仅用于本设备日志离线查看。
  List<DebugLogEvent> get localHistory =>
      List<DebugLogEvent>.unmodifiable(_history);
  int get droppedEvents => _droppedEvents;
  int get sentEvents => _sentEvents;
  int get consecutiveFailures => _consecutiveFailures;
  DateTime? get lastSuccessAt => _lastSuccessAt;
  String get lastError => _lastError;
  bool get isFlushing => _flushing;

  /// 仅用于隐私回归测试读取尚未发送的事件，不参与生产发送流程。
  @visibleForTesting
  List<DebugLogEvent> get pendingEventsForTest =>
      List<DebugLogEvent>.unmodifiable(_events);

  void start() {
    if (_disposed) return;
    _timer ??= Timer.periodic(flushInterval, (_) => unawaited(flush()));
  }

  void add(DebugLogEvent event) {
    if (_disposed) return;
    _events.add(event);
    while (_events.length > maxEvents) {
      _events.removeAt(0);
      _droppedEvents++;
    }
    _history.add(event);
    while (_history.length > maxHistoryEvents) {
      _history.removeAt(0);
    }
    if (_events.length >= batchSize) unawaited(flush());
  }

  Future<DebugLogFlushResult> flush({bool force = false}) async {
    if (_disposed || _events.isEmpty) return DebugLogFlushResult.empty;
    if (_flushing) return DebugLogFlushResult.skipped;
    final now = DateTime.now();
    if (!force && _retryAt != null && now.isBefore(_retryAt!)) {
      return DebugLogFlushResult.skipped;
    }

    _flushing = true;
    try {
      final batch = _takeBatch();
      if (batch.isEmpty) return DebugLogFlushResult.empty;
      bool ok = false;
      try {
        ok = await sender(batch);
      } catch (e) {
        _lastError = DebugLogRedactor.message(e);
        ok = false;
      }
      if (_disposed) return DebugLogFlushResult.skipped;
      if (ok) {
        _consecutiveFailures = 0;
        _retryAt = null;
        _lastSuccessAt = DateTime.now();
        _lastError = '';
        _sentEvents += batch.length;
        return DebugLogFlushResult.sent;
      } else {
        // 失败批次放回队首；容量不足时丢最旧的事件。
        _events.insertAll(0, batch);
        while (_events.length > maxEvents) {
          _events.removeAt(0);
          _droppedEvents++;
        }
        _consecutiveFailures++;
        final exponent = _consecutiveFailures.clamp(1, 6);
        final delay = backoffBase * (1 << (exponent - 1));
        _retryAt = DateTime.now().add(delay > backoffMax ? backoffMax : delay);
        return DebugLogFlushResult.failed;
      }
    } finally {
      _flushing = false;
      if (_events.isNotEmpty && _retryAt == null) {
        // 连续产生新事件时不要等下一个定时周期。
        if (_events.length >= batchSize) unawaited(flush());
      }
    }
  }

  List<DebugLogEvent> _takeBatch() {
    final batch = <DebugLogEvent>[];
    var chars = 0;
    while (_events.isNotEmpty && batch.length < batchSize) {
      final event = _events.first;
      final encoded = DebugLogRedactor.encodeEvent(event);
      if (batch.isNotEmpty && chars + encoded.length > maxBatchChars) break;
      _events.removeAt(0);
      batch.add(event);
      chars += encoded.length;
      // 单条事件本身已经截断；极端 extra 仍可能超过整批上限，不能因此饿死队列。
      if (chars >= maxBatchChars) break;
    }
    return batch;
  }

  /// 关闭采集时尽力发送一次；调用方应控制等待时间。
  Future<void> dispose({bool flushRemaining = true}) async {
    if (_disposed) return;
    _timer?.cancel();
    _timer = null;
    if (flushRemaining) {
      _retryAt = null;
      await flush();
    }
    _disposed = true;
    _events.clear();
  }
}
