import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'headless_node_launcher.dart';

/// 内嵌版判定：编译期开关或应用可执行目录内确实带有包内 `slime_node`。
///
/// 普通客户端版安装包不带该二进制且不传编译期开关，因此不会显示内置节点选项；
/// 开发环境可用 `--dart-define=SLIME_EMBEDDED_NODE=true` 或环境变量
/// `SLIME_EMBEDDED_NODE_BINARY` 启用内嵌版界面，缺二进制时由节点服务回退本机 FFI。
abstract final class EmbeddedNodeEdition {
  /// 编译期开关，由内嵌版构建参数 `--dart-define=SLIME_EMBEDDED_NODE=true` 打开。
  static const bool compiledIn = bool.fromEnvironment('SLIME_EMBEDDED_NODE');

  static bool? _overrideForTest;
  static bool? _bundledDetected;

  /// 当前是否按内嵌版运行。
  static bool get enabled => _overrideForTest ?? (compiledIn || _detectBundled());

  /// 包内节点可执行文件名（Windows 带 `.exe`）。
  static String get binaryName => HeadlessNodeLauncher.executableName;

  /// 包内节点可执行文件的候选位置：应用可执行目录、macOS Resources、环境变量覆盖。
  static List<String> bundledCandidates() {
    final sep = Platform.pathSeparator;
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final envPath = Platform.environment['SLIME_EMBEDDED_NODE_BINARY']?.trim() ?? '';
    return <String>[
      if (envPath.isNotEmpty) envPath,
      '$exeDir$sep$binaryName',
      '$exeDir$sep..${sep}Resources$sep$binaryName',
    ];
  }

  static bool _detectBundled() {
    final cached = _bundledDetected;
    if (cached != null) return cached;
    var found = false;
    for (final path in bundledCandidates()) {
      if (File(path).existsSync()) {
        found = true;
        break;
      }
    }
    _bundledDetected = found;
    return found;
  }

  @visibleForTesting
  static void overrideForTest(bool? value) {
    _overrideForTest = value;
  }

  @visibleForTesting
  static void resetBundledCacheForTest() {
    _bundledDetected = null;
  }
}
