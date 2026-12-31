import 'dart:async';
import 'dart:convert';

import 'package:slime_works/core/services/clipboard_platform_bridge.dart';
import 'package:slime_works/core/services/clipboard_service.dart';
import 'package:slime_works/core/utils/clipboard_crypto.dart';
import 'package:slime_works/core/utils/logger.dart';

/// 桌面端「实时剪切板」协调器。
///
/// 仅在用户开启实时剪切板且具备节点密钥时工作：
/// - 采集：读取原生桥返回的系统剪切板变化；concealed/transient/超限内容一律跳过；
///   自身写入造成的变化按内容哈希与 changeCount 双重抑制，避免回环上传；
/// - 同步：轮询当前节点历史，只把启动后新出现的其他设备条目解密并写入系统剪切板；
///   首次拉取只做基线登记，不会把历史条目灌进系统剪切板。
///
/// 定时器只在显式 [start] 后运行；[processOnce] 可单独调用，便于确定性测试。
class ClipboardRealtimeCoordinator {
  ClipboardRealtimeCoordinator({
    required this.service,
    ClipboardPlatformBridge? bridge,
    this.pollInterval = const Duration(milliseconds: 1500),
  }) : bridge = bridge ?? MethodChannelClipboardBridge();

  final ClipboardService service;
  final ClipboardPlatformBridge bridge;
  final Duration pollInterval;
  final Loggers _logger = Loggers(name: '剪切板实时');

  Timer? _timer;
  bool _running = false;
  bool _busy = false;
  bool _primed = false;
  int _changeCount = 0;
  String? _lastWrittenHash;
  final Set<String> _seenItemIds = <String>{};

  /// 节点离线/上传失败时暂存的本地剪切板变化，恢复后按顺序补传。
  ///
  /// 仅在内存中保存（明文不落盘），上限 20 条，避免离线期间无限占用内存。
  final List<({String kind, List<int> bytes, String mime})> _pending =
      <({String kind, List<int> bytes, String mime})>[];
  static const int _maxPending = 20;

  /// 当前待补传条数（供诊断/测试）。
  int get pendingCount => _pending.length;

  bool get isRunning => _running;

  /// 最近一次错误（仅内存展示，不写内容）。
  String? lastError;

  Future<void> start() async {
    if (_running) return;
    if (!await bridge.probe()) {
      service.realtimeBridgeAvailable.value = false;
      service.realtimeNotice.value = '当前安装包缺少系统剪切板原生桥，实时剪切板暂不可用';
      _logger.info('当前平台未提供系统剪切板原生桥，实时剪切板保持关闭');
      return;
    }
    service.realtimeBridgeAvailable.value = true;
    service.realtimeNotice.value = null;
    _running = true;
    _timer = Timer.periodic(pollInterval, (_) {
      unawaited(processOnce());
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _running = false;
  }

  /// 执行一次采集 + 同步。任何异常只记录错误，不向调用方抛出（定时器场景）。
  Future<void> processOnce() async {
    if (_busy) return;
    if (!service.realtimeEnabled.value || !service.hasKey) return;
    _busy = true;
    try {
      await _captureLocal();
      final flushed = await _flushPending();
      if (!flushed) {
        lastError = '节点暂不可用，本地剪切板变化已暂存，恢复后将自动补传';
        service.realtimeNotice.value = lastError;
        return;
      }
      await _applyRemote();
      lastError = null;
      service.realtimeNotice.value = null;
    } catch (error) {
      lastError = '实时剪切板暂不可用，将在下次重试';
      service.realtimeNotice.value = lastError;
      _logger.info('实时剪切板同步失败: ${error.runtimeType}');
    } finally {
      _busy = false;
    }
  }

  Future<void> _captureLocal() async {
    final change = await bridge.readChange(_changeCount);
    if (change.changeCount == _changeCount && change.kind == null) return;
    _changeCount = change.changeCount;
    if (change.concealed || change.tooLarge || !change.hasContent) return;
    final kind = change.kind!;
    late final List<int> bytes;
    late final String mime;
    if (kind == 'text') {
      final text = change.text ?? '';
      if (text.isEmpty) return;
      bytes = utf8.encode(text);
      mime = change.mime.isEmpty ? 'text/plain; charset=utf-8' : change.mime;
      if (bytes.length > ClipboardService.maxTextBytes) return;
    } else if (kind == 'image') {
      final data = change.bytes;
      if (data == null || data.isEmpty) return;
      bytes = data;
      mime = change.mime.isEmpty ? 'image/png' : change.mime;
      if (bytes.length > ClipboardService.maxImageBytes) return;
    } else {
      return;
    }
    final hash = ClipboardCrypto.sha256Hex(bytes);
    if (hash == _lastWrittenHash) return;
    if (_pending.length >= _maxPending) {
      // 超出队列上限时丢弃最旧一条，保留最新变化（仅内存队列，不落盘）。
      _pending.removeAt(0);
    }
    _pending.add((kind: kind, bytes: bytes, mime: mime));
  }

  /// 按 FIFO 补传待发送变化；遇到失败保留剩余条目并返回 false。
  Future<bool> _flushPending() async {
    while (_pending.isNotEmpty) {
      final item = _pending.first;
      try {
        await service.pushContent(
          bytes: item.bytes,
          kind: item.kind,
          mime: item.mime,
        );
        _pending.removeAt(0);
      } catch (_) {
        return false;
      }
    }
    return true;
  }

  Future<void> _applyRemote() async {
    final result = await service.listEntries();
    final live = result.entries.where((entry) => !entry.deleted).toList();
    if (!_primed) {
      // 首次只登记基线：启动前已存在的条目（含其他设备旧历史）不灌入系统剪切板。
      _seenItemIds.addAll(result.entries.map((entry) => entry.itemId));
      _primed = true;
      return;
    }
    final deviceId = await service.currentDeviceId();
    for (final entry in live) {
      if (_seenItemIds.contains(entry.itemId)) continue;
      _seenItemIds.add(entry.itemId);
      if (entry.deviceId == deviceId) continue;
      final decrypted = await service.decryptEntry(entry);
      if (decrypted.isText) {
        final text = decrypted.text!;
        final hash = ClipboardCrypto.sha256Hex(utf8.encode(text));
        _lastWrittenHash = hash;
        final count = await bridge.writeText(text);
        if (count != null) _changeCount = count;
      } else if (decrypted.isImage) {
        final bytes = decrypted.bytes!;
        if (bytes.length > ClipboardService.maxImageBytes) continue;
        final hash = ClipboardCrypto.sha256Hex(bytes);
        _lastWrittenHash = hash;
        final count = await bridge.writeImage(bytes, mime: entry.mime);
        if (count != null) _changeCount = count;
      }
    }
  }
}
