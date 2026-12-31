import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/node/node_actions.dart';

/// 词库安装失败分类。
enum ImeDictionaryInstallErrorKind {
  invalidManifest,
  downloadFailed,
  tooLarge,
  checksumMismatch,
  io,
}

class ImeDictionaryInstallException implements Exception {
  const ImeDictionaryInstallException(this.message, {required this.kind});

  final String message;
  final ImeDictionaryInstallErrorKind kind;

  @override
  String toString() => message;
}

/// 词库包下载抽象：测试可注入不联网实现；生产走节点 `/node/ime/dict`。
abstract class ImeDictionaryDownloader {
  Future<void> download({
    required Uri uri,
    required Map<String, String> headers,
    required File target,
    required int maxBytes,
  });
}

/// 基于 Dio 的流式下载器：边收边写临时文件，超过上限立即中止。
class DioImeDictionaryDownloader implements ImeDictionaryDownloader {
  DioImeDictionaryDownloader(this._nodes);

  final NodeSettingsService _nodes;

  @override
  Future<void> download({
    required Uri uri,
    required Map<String, String> headers,
    required File target,
    required int maxBytes,
  }) async {
    final dio = _nodes.createNodeDio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(minutes: 10),
      ),
    );
    final response = await dio.get<ResponseBody>(
      uri.toString(),
      options: Options(
        responseType: ResponseType.stream,
        headers: headers,
        followRedirects: false,
        validateStatus: (status) =>
            status != null && status >= 200 && status < 300,
      ),
    );
    final body = response.data;
    if (body == null) {
      throw const ImeDictionaryInstallException(
        '节点返回空词库响应',
        kind: ImeDictionaryInstallErrorKind.downloadFailed,
      );
    }
    final sink = target.openWrite();
    var total = 0;
    try {
      await for (final chunk in body.stream) {
        total += chunk.length;
        if (total > maxBytes) {
          throw const ImeDictionaryInstallException(
            '词库包超过大小上限',
            kind: ImeDictionaryInstallErrorKind.tooLarge,
          );
        }
        sink.add(chunk);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  }
}

/// 已安装词库版本描述（`current.json` / `previous.json`）。
class ImeInstalledDictionary {
  const ImeInstalledDictionary({
    required this.version,
    required this.tier,
    required this.sha256,
    required this.fileName,
    required this.sizeBytes,
    required this.installedAtMs,
  });

  final String version;
  final String tier;
  final String sha256;
  final String fileName;
  final int sizeBytes;
  final int installedAtMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'schema_version': 1,
    'version': version,
    'tier': tier,
    'sha256': sha256,
    'file': fileName,
    'size_bytes': sizeBytes,
    'installed_at_ms': installedAtMs,
  };

  static ImeInstalledDictionary? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final version = raw['version']?.toString() ?? '';
    final tier = raw['tier']?.toString() ?? '';
    final sha = raw['sha256']?.toString() ?? '';
    final file = raw['file']?.toString() ?? '';
    if (version.isEmpty || sha.isEmpty || file.isEmpty) return null;
    return ImeInstalledDictionary(
      version: version,
      tier: tier,
      sha256: sha,
      fileName: file,
      sizeBytes: (raw['size_bytes'] as num?)?.toInt() ?? 0,
      installedAtMs: (raw['installed_at_ms'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 词库下载安装器：SHA-256 校验 + 按版本目录存放 + `current.json` 原子切换 + 上一版回滚。
///
/// 仅负责本地文件安全与版本切换；不依赖 Flutter UI，目录可注入便于测试。
class ImeDictionaryInstaller {
  ImeDictionaryInstaller({
    required Future<Directory> Function() rootProvider,
    ImeDictionaryDownloader? downloader,
    DateTime Function()? clock,
  }) : _rootProvider = rootProvider,
       _downloader = downloader,
       _clock = clock ?? DateTime.now;

  /// 单档词库包上限（与节点 `ime_module::manifest::MAX_DICT_FILE_BYTES` 对齐）。
  static const int maxPackageBytes = 512 * 1024 * 1024;
  static const String currentFileName = 'current.json';
  static const String previousFileName = 'previous.json';

  final Future<Directory> Function() _rootProvider;
  final ImeDictionaryDownloader? _downloader;
  final DateTime Function() _clock;

  Future<Directory> _dictDir(String tier) async {
    final root = await _rootProvider();
    final dir = Directory(p.join(root.path, 'ime', 'dict', tier));
    await dir.create(recursive: true);
    return dir;
  }

  /// 校验 version/tier 是否可作为路径片段（白名单 + 拒绝 `..`）。
  static String? validateSegment(String raw) {
    final value = raw.trim();
    if (value.isEmpty || value.length > 64) return null;
    if (value == '.' || value == '..' || value.contains('..')) return null;
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$').hasMatch(value)) return null;
    return value;
  }

  static String? normalizeSha256(String raw) {
    final value = raw.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) return null;
    return value;
  }

  Future<ImeInstalledDictionary?> readCurrent(String tier) async {
    final cleanTier = validateSegment(tier);
    if (cleanTier == null) return null;
    final dir = await _dictDir(cleanTier);
    return _readPointer(File(p.join(dir.path, currentFileName)));
  }

  Future<ImeInstalledDictionary?> readPrevious(String tier) async {
    final cleanTier = validateSegment(tier);
    if (cleanTier == null) return null;
    final dir = await _dictDir(cleanTier);
    return _readPointer(File(p.join(dir.path, previousFileName)));
  }

  ImeInstalledDictionary? _readPointer(File file) {
    try {
      if (!file.existsSync()) return null;
      final decoded = jsonDecode(file.readAsStringSync());
      return ImeInstalledDictionary.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  /// 已安装版本对应的词库包文件路径；指针或文件缺失返回 null。
  Future<File?> packageFile(ImeInstalledDictionary installed) async {
    final tier = validateSegment(installed.tier);
    final version = validateSegment(installed.version);
    final file = validateSegment(installed.fileName);
    if (tier == null || version == null || file == null) return null;
    final dir = await _dictDir(tier);
    final target = File(
      p.joinAll(<String>[dir.path, 'versions', version, file]),
    );
    return target.existsSync() ? target : null;
  }

  /// 下载并安装词库包：校验失败或下载失败不改动现有 `current.json`。
  Future<ImeInstalledDictionary> install({
    required String version,
    required String tier,
    required String expectedSha256,
    required int expectedSizeBytes,
    required Uri downloadUri,
    Map<String, String> headers = const <String, String>{},
    void Function(double progress)? onProgress,
  }) async {
    final cleanTier = validateSegment(tier);
    if (cleanTier == null || (cleanTier != 'full' && cleanTier != 'lite')) {
      throw const ImeDictionaryInstallException(
        '不支持的词库档位',
        kind: ImeDictionaryInstallErrorKind.invalidManifest,
      );
    }
    final cleanVersion = validateSegment(version);
    if (cleanVersion == null || cleanVersion == '0.0.0') {
      throw const ImeDictionaryInstallException(
        '词库版本号不合法',
        kind: ImeDictionaryInstallErrorKind.invalidManifest,
      );
    }
    final expectedSha = normalizeSha256(expectedSha256);
    if (expectedSha == null) {
      throw const ImeDictionaryInstallException(
        '词库清单缺少有效 SHA-256',
        kind: ImeDictionaryInstallErrorKind.invalidManifest,
      );
    }
    if (expectedSizeBytes < 0 || expectedSizeBytes > maxPackageBytes) {
      throw const ImeDictionaryInstallException(
        '词库大小超过上限或为负数',
        kind: ImeDictionaryInstallErrorKind.tooLarge,
      );
    }
    if (downloadUri.scheme != 'http' && downloadUri.scheme != 'https') {
      throw const ImeDictionaryInstallException(
        '词库下载地址不合法',
        kind: ImeDictionaryInstallErrorKind.invalidManifest,
      );
    }
    final downloader = _downloader;
    if (downloader == null) {
      throw const ImeDictionaryInstallException(
        '未配置词库下载器',
        kind: ImeDictionaryInstallErrorKind.downloadFailed,
      );
    }
    final dir = await _dictDir(cleanTier);
    final tmpDir = Directory(p.join(dir.path, 'tmp'));
    await tmpDir.create(recursive: true);
    final fileName = 'dict-$cleanTier-$cleanVersion.pkg';
    final tmpFile = File(
      p.join(
        tmpDir.path,
        '$fileName.$pid-${_clock().microsecondsSinceEpoch}.part',
      ),
    );
    try {
      try {
        await downloader.download(
          uri: downloadUri,
          headers: headers,
          target: tmpFile,
          maxBytes: maxPackageBytes,
        );
      } on ImeDictionaryInstallException {
        rethrow;
      } catch (error) {
        throw ImeDictionaryInstallException(
          '下载词库失败，请检查节点连接后重试',
          kind: ImeDictionaryInstallErrorKind.downloadFailed,
        );
      }
      if (!tmpFile.existsSync()) {
        throw const ImeDictionaryInstallException(
          '下载未产生词库文件',
          kind: ImeDictionaryInstallErrorKind.downloadFailed,
        );
      }
      final size = tmpFile.lengthSync();
      if (size > maxPackageBytes ||
          (expectedSizeBytes > 0 && size != expectedSizeBytes)) {
        throw ImeDictionaryInstallException(
          '词库大小与清单不一致（期望 $expectedSizeBytes，实际 $size）',
          kind: ImeDictionaryInstallErrorKind.checksumMismatch,
        );
      }
      onProgress?.call(0.6);
      final actualSha = await _sha256File(tmpFile);
      if (actualSha != expectedSha) {
        throw const ImeDictionaryInstallException(
          '词库 SHA-256 校验失败，已拒绝安装并保留现有词库',
          kind: ImeDictionaryInstallErrorKind.checksumMismatch,
        );
      }
      onProgress?.call(0.85);
      final versionDir = Directory(p.join(dir.path, 'versions', cleanVersion));
      await versionDir.create(recursive: true);
      final target = File(p.join(versionDir.path, fileName));
      if (target.existsSync()) {
        final oldSha = await _sha256File(target);
        if (oldSha == actualSha) {
          // 已存在同一校验通过的版本：删除临时文件，直接复用。
          await _deleteIfExists(tmpFile);
        } else {
          await tmpFile.rename(target.path);
        }
      } else {
        await tmpFile.rename(target.path);
      }
      if (onProgress != null) onProgress(1.0);
      final installed = ImeInstalledDictionary(
        version: cleanVersion,
        tier: cleanTier,
        sha256: actualSha,
        fileName: fileName,
        sizeBytes: size,
        installedAtMs: _clock().millisecondsSinceEpoch,
      );
      final currentBefore = _readPointer(
        File(p.join(dir.path, currentFileName)),
      );
      final previousBefore = _readPointer(
        File(p.join(dir.path, previousFileName)),
      );
      await _switchCurrent(dir, installed);
      final keepVersions = <String>{
        installed.version,
        if (currentBefore != null && currentBefore.version != installed.version)
          currentBefore.version,
        if (currentBefore == null || currentBefore.version == installed.version)
          if (previousBefore != null) previousBefore.version,
      };
      await _pruneOldVersions(dir, keepVersions);
      await _cleanupTmp(tmpDir);
      return installed;
    } finally {
      await _deleteIfExists(tmpFile);
    }
  }

  /// 原子切换 `current.json`，并把原当前版本写入 `previous.json` 以支持回滚。
  Future<void> _switchCurrent(
    Directory dir,
    ImeInstalledDictionary next,
  ) async {
    final currentFile = File(p.join(dir.path, currentFileName));
    final previous = _readPointer(currentFile);
    if (previous != null && previous.version != next.version) {
      await _atomicWriteJson(
        File(p.join(dir.path, previousFileName)),
        previous.toJson(),
      );
    } else if (previous != null && previous.version == next.version) {
      // 同版本重装保留更早的 previous 指针，不覆盖成自己。
      final existingPrevious = _readPointer(
        File(p.join(dir.path, previousFileName)),
      );
      if (existingPrevious != null) {
        await _atomicWriteJson(
          File(p.join(dir.path, previousFileName)),
          existingPrevious.toJson(),
        );
      }
    }
    await _atomicWriteJson(currentFile, next.toJson());
  }

  /// 回滚到上一版本；没有可回滚版本返回 null。
  Future<ImeInstalledDictionary?> rollback(String tier) async {
    final cleanTier = validateSegment(tier);
    if (cleanTier == null) return null;
    final dir = await _dictDir(cleanTier);
    final previous = _readPointer(File(p.join(dir.path, previousFileName)));
    if (previous == null) return null;
    final previousFile = await packageFile(previous);
    if (previousFile == null) return null;
    final current = _readPointer(File(p.join(dir.path, currentFileName)));
    await _atomicWriteJson(
      File(p.join(dir.path, currentFileName)),
      previous.toJson(),
    );
    if (current != null && current.version != previous.version) {
      await _atomicWriteJson(
        File(p.join(dir.path, previousFileName)),
        current.toJson(),
      );
    } else {
      await _deleteIfExists(File(p.join(dir.path, previousFileName)));
    }
    return previous;
  }

  /// 只保留当前版本与上一版本目录，清理更早版本以限制磁盘占用。
  Future<void> _pruneOldVersions(Directory dir, Set<String> keep) async {
    final versionsDir = Directory(p.join(dir.path, 'versions'));
    if (!versionsDir.existsSync()) return;
    try {
      await for (final entity in versionsDir.list()) {
        if (entity is! Directory) continue;
        final name = p.basename(entity.path);
        if (keep.contains(name)) continue;
        if (validateSegment(name) == null) continue;
        await entity.delete(recursive: true);
      }
    } catch (_) {
      // 清理失败不影响新版本已生效；下次安装再重试。
    }
  }

  Future<void> _atomicWriteJson(File target, Map<String, dynamic> json) async {
    final tmp = File('${target.path}.tmp-${_clock().microsecondsSinceEpoch}');
    await tmp.writeAsString(jsonEncode(json), flush: true);
    await tmp.rename(target.path);
  }

  Future<void> _cleanupTmp(Directory tmpDir) async {
    try {
      await for (final entity in tmpDir.list()) {
        if (entity is File && entity.path.endsWith('.part')) {
          // 其他并发下载可能仍在写入，仅清理超过 1 小时的残留。
          final modified = entity.statSync().modified;
          if (_clock().difference(modified) > const Duration(hours: 1)) {
            await _deleteIfExists(entity);
          }
        }
      }
    } catch (_) {}
  }

  static Future<void> _deleteIfExists(File file) async {
    try {
      if (file.existsSync()) await file.delete();
    } catch (_) {}
  }

  static Future<String> _sha256File(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }
}

/// 比较客户端版本是否满足节点词库声明的最低版本（`x.y.z` 数字比较，忽略构建号/后缀）。
bool isClientVersionSupported({
  required String clientVersion,
  required String minVersion,
}) {
  List<int> parse(String raw) {
    final core = raw.trim().split('+').first.split('-').first;
    final parts = core
        .split('.')
        .map((part) => int.tryParse(part) ?? 0)
        .toList();
    while (parts.length < 3) {
      parts.add(0);
    }
    return parts;
  }

  final required = parse(minVersion);
  final current = parse(clientVersion);
  for (var i = 0; i < 3; i++) {
    if (current[i] > required[i]) return true;
    if (current[i] < required[i]) return false;
  }
  return true;
}

/// 词库节点地址拼接：`download_path` 只接受以 `/` 开头的安全路径。
Uri buildImeDictionaryUri({
  required String baseUrl,
  required String downloadPath,
  required String tier,
  required String version,
}) {
  final base = baseUrl.endsWith('/')
      ? baseUrl.substring(0, baseUrl.length - 1)
      : baseUrl;
  final path = downloadPath.startsWith('/') ? downloadPath : '/$downloadPath';
  if (path.contains('..') || path.contains('//')) {
    throw const ImeDictionaryInstallException(
      '词库下载路径不合法',
      kind: ImeDictionaryInstallErrorKind.invalidManifest,
    );
  }
  return Uri.parse('$base$path').replace(
    queryParameters: <String, String>{'tier': tier, 'version': version},
  );
}

/// 供调用方复用的 action 常量别名（避免拼裸字符串）。
String get imeDictionaryManifestAction => NodeActions.imeDictionaryManifest;
