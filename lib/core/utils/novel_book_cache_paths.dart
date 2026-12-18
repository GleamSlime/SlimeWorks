import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'novel_folder_cover_cache.dart';

/// 书库用户主动下载的书籍缓存路径约定。
///
/// 与 Rust 单书解压缓存同放在 `<app_data>/novel_book_cache/` 下，但独立落在
/// `downloads/<md5(书籍 ID)>/`，避免被只针对解压缓存的 30 分钟滑动 TTL 清理。
class NovelBookCachePaths {
  const NovelBookCachePaths._();

  static const String cacheRootName = 'novel_book_cache';
  static const String downloadsDirName = 'downloads';
  static const String metadataFileName = 'metadata.json';

  /// 测试注入的缓存根目录（生产环境为 null，跟随应用数据目录推导）。
  static String? rootDirOverride;

  /// 已缓存书籍根目录：`<app_data>/novel_book_cache/downloads`。
  static String downloadsRootDir() {
    final override = rootDirOverride;
    if (override != null && override.isNotEmpty) return override;
    final appData = NovelFolderCoverCachePaths.appDataDir();
    final separator = appData.contains('\\') ? '\\' : '/';
    return '$appData$separator$cacheRootName$separator$downloadsDirName';
  }

  /// 书籍 ID 稳定映射为安全目录名（md5，避免路径分隔符与超长标题）。
  static String cacheKeyFor(String novelId) =>
      md5.convert(utf8.encode(novelId)).toString();

  /// 根据扩展名与格式推导缓存文件扩展名（白名单）。
  static String safeExtension(String? sourcePath, String formatName) {
    final raw = sourcePath ?? '';
    final slash = raw.lastIndexOf(RegExp(r'[\\/]'));
    final name = slash >= 0 ? raw.substring(slash + 1) : raw;
    final dot = name.lastIndexOf('.');
    if (dot >= 0 && dot < name.length - 1) {
      final ext = name.substring(dot + 1).toLowerCase();
      if (RegExp(r'^[a-z0-9]{1,8}$').hasMatch(ext)) return ext;
    }
    final fallback = formatName.trim().toLowerCase();
    return RegExp(r'^[a-z0-9]{1,8}$').hasMatch(fallback) ? fallback : 'bin';
  }
}
