import 'dart:io';
import 'dart:isolate';

/// 书库文件夹合成封面缓存的路径约定（与 Rust `novel_reader::folder_cover` 保持一致）。
///
/// 书库文件夹是数据库里的逻辑分组，没有独立磁盘路径；Rust 侧为每个文件夹分配
/// `<app_data>/novel_folders/<folder_id>/` 作为数据目录，缓存固定写在
/// `.SlimeWorks/folder_cover.jpg`。这里复刻同一套路径推导，客户端只做只读探测，
/// 生成/失效全部由 Rust 在导入、扫描和内容变更时完成。
class NovelFolderCoverCachePaths {
  const NovelFolderCoverCachePaths._();

  static const String cacheDirName = '.SlimeWorks';
  static const String fileName = 'folder_cover.jpg';

  /// 与 Rust `get_app_data_dir()` 等价的跨平台应用数据目录推导。
  static String appDataDir({
    Map<String, String>? environment,
    String? operatingSystem,
    String? tempDir,
  }) {
    final env = environment ?? Platform.environment;
    final os = operatingSystem ?? Platform.operatingSystem;
    final separator = os == 'windows' ? '\\' : '/';

    String joinAll(List<String> parts) => parts.join(separator);

    if (os == 'windows') {
      final local = env['LOCALAPPDATA'];
      if (local != null) return joinAll([local, 'slimeworks']);
      final roaming = env['APPDATA'];
      if (roaming != null) return joinAll([roaming, 'slimeworks']);
    }
    final home = env['HOME'];
    if (os == 'macos' && home != null) {
      return joinAll([home, 'Library', 'Application Support', 'slimeworks']);
    }
    if (os == 'linux' && home != null) {
      return joinAll([home, '.local', 'share', 'slimeworks']);
    }
    if (home != null) return joinAll([home, '.slimeworks']);
    return joinAll([tempDir ?? Directory.systemTemp.path, 'slimeworks']);
  }

  static bool isSafeFolderId(String folderId) =>
      folderId.isNotEmpty &&
      folderId.length <= 128 &&
      RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(folderId);

  /// 文件夹合成封面的固定缓存路径；ID 不安全时返回 null（与 Rust 侧一致）。
  static String? folderCoverPath(
    String folderId, {
    Map<String, String>? environment,
    String? operatingSystem,
    String? tempDir,
    String? pathSeparator,
  }) {
    if (!isSafeFolderId(folderId)) return null;
    final appData = appDataDir(
      environment: environment,
      operatingSystem: operatingSystem,
      tempDir: tempDir,
    );
    final separator =
        pathSeparator ?? (operatingSystem == 'windows' ? '\\' : '/');
    return [
      appData,
      'novel_folders',
      folderId,
      cacheDirName,
      fileName,
    ].join(separator);
  }
}

/// 后台批量 stat 文件夹封面缓存文件（只捕获纯数据，可安全放进 isolate）。
Map<String, int> _statFolderCoverFiles(Set<String> paths) {
  final result = <String, int>{};
  for (final path in paths) {
    try {
      final stat = File(path).statSync();
      if (stat.type == FileSystemEntityType.file && stat.size > 0) {
        // 微秒级 mtime 作为版本号；文件重写后版本变化即可触发缓存失效
        result[path] = stat.modified.microsecondsSinceEpoch;
      } else {
        result[path] = 0;
      }
    } catch (_) {
      result[path] = 0;
    }
  }
  return result;
}

/// 文件夹封面缓存存在性/版本检查器（测试可注入同步实现避免 isolate 限制）。
class NovelFolderCoverCacheFiles {
  const NovelFolderCoverCacheFiles._();

  static Future<Map<String, int>> Function(Set<String> paths) checker =
      _defaultChecker;

  static Future<Map<String, int>> _defaultChecker(Set<String> paths) async {
    try {
      return await Isolate.run(() => _statFolderCoverFiles(paths));
    } catch (_) {
      // flutter_test 等环境禁止 spawn isolate 时退回同步实现，语义不变
      return _statFolderCoverFiles(paths);
    }
  }
}
