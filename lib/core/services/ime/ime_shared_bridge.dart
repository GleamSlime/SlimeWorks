import 'dart:io';

import 'package:flutter/services.dart';
import 'package:slime_works/core/services/ime/ime_shared_contract.dart';

/// 主应用写入输入法共享配置（`ime_config.json`）与获取共享容器的原生桥接。
///
/// 复用 Widget 的 App Group（由原生 `WidgetHostBridge` 读取 Info.plist 的
/// `WidgetAppGroup` 唯一决定），但走独立 MethodChannel，避免与 Widget 快照
/// 更新互相影响。宿主未实现通道（例如旧包/测试环境）时调用方应降级为不写快照，
/// 不能视为致命错误。
class ImeSharedBridge {
  ImeSharedBridge({MethodChannel channel = _defaultChannel})
    : _channel = channel;

  static const MethodChannel _defaultChannel = MethodChannel(
    'slime_works/ime_shared',
  );

  final MethodChannel _channel;

  /// 共享容器目录（App Group 容器）；平台不支持/未实现时返回 null。
  Future<Directory?> sharedContainer() async {
    try {
      final raw = await _channel.invokeMethod<String>('imeSharedContainerPath');
      final path = raw?.trim() ?? '';
      if (path.isEmpty) return null;
      return Directory(path);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 原子写入版本化共享配置，返回写入文件路径；失败返回 null（不抛异常）。
  Future<String?> write(ImeSharedConfig config) async {
    try {
      final path = await _channel.invokeMethod<String>(
        'writeImeSharedConfig',
        <String, dynamic>{'json': config.encode()},
      );
      final trimmed = path?.trim() ?? '';
      return trimmed.isEmpty ? null : trimmed;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 读取共享配置（诊断/测试用）；缺失或损坏返回 null。
  Future<ImeSharedConfig?> read() async {
    try {
      final raw = await _channel.invokeMethod<String>('readImeSharedConfig');
      if (raw == null || raw.isEmpty) return null;
      return ImeSharedConfig.decode(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
