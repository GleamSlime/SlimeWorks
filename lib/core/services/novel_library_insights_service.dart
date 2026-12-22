import 'dart:convert';

import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_rust/rust/api/novel_cache.dart' as rust_cache;
import 'package:slime_rust/rust/api/novel_reader.dart' as rust;
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_book_cache_service.dart';
import 'package:slime_works/mock/data/novel_mock_data.dart';
import 'package:slime_works/mock/mock_mode.dart';

/// 解析远程合成 ID（`remote:<nodeId>:<rawId>`）中的节点与原始书籍 ID。
({String nodeId, String rawId})? parseRemoteNovelId(String novelId) {
  if (!novelId.startsWith('remote:')) return null;
  final rest = novelId.substring('remote:'.length);
  final separator = rest.indexOf(':');
  if (separator <= 0 || separator >= rest.length - 1) return null;
  return (
    nodeId: rest.substring(0, separator),
    rawId: rest.substring(separator + 1),
  );
}

/// 阅读时长展示格式：不足一分钟 / 分钟 / 小时+分钟。
String formatReadingDuration(int seconds) {
  if (seconds <= 0) return '暂未阅读';
  if (seconds < 60) return '不足 1 分钟';
  final minutes = seconds ~/ 60;
  if (minutes < 60) return '$minutes 分钟';
  final hours = minutes ~/ 60;
  final remain = minutes % 60;
  return remain == 0 ? '$hours 小时' : '$hours 小时 $remain 分钟';
}

String readingStatusLabel(double progress) {
  if (progress <= 0) return '未读';
  if (progress >= 0.98) return '已读完';
  return '在读';
}

/// 书籍详情数据加载（已缓存书籍优先本地缓存文件，其余本机走 Rust FFI、远程走节点 action）。
class NovelDetailsService {
  NovelDetailsService({BookCacheService? cacheService})
    : _cacheService = cacheService;

  final BookCacheService? _cacheService;

  BookCacheService get _cache => _cacheService ?? bookCacheService;

  Future<NovelDetailsData> fetch(rust.NovelMetadata novel) async {
    final remote = parseRemoteNovelId(novel.id);
    if (remote != null) {
      // 已缓存远程书优先本地缓存文件与元数据，离线/节点熔断时不再请求节点。
      final cache = _cache;
      await cache.ensureLoaded();
      final cached = cache.cachedBooks[novel.id];
      if (cached != null) {
        await cache.validateUsable(cached);
        return _fetchLocalDetails(cache.localMetadataFor(cached));
      }
      final service = GetIt.I.isRegistered<NodeSettingsService>()
          ? GetIt.I<NodeSettingsService>()
          : null;
      if (service == null) {
        throw StateError('节点服务未初始化');
      }
      final json = await service.fetchNodeNovelDetails(
        nodeId: remote.nodeId,
        novelId: remote.rawId,
      );
      return NovelDetailsData.fromJson(json);
    }
    if (MockMode.enabled) {
      return _mockDetails(novel);
    }
    final raw = await rust.getNovelDetails(novelId: novel.id);
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw StateError('书籍详情响应格式错误');
    }
    return NovelDetailsData.fromJson(Map<String, dynamic>.from(decoded));
  }

  /// 解析本地缓存文件详情；解析失败统一给出可理解的缓存损坏原因。
  Future<NovelDetailsData> _fetchLocalDetails(
    rust.NovelMetadata novel,
  ) async {
    if (MockMode.enabled) {
      return _mockDetails(novel);
    }
    try {
      final raw = await rust_cache.getCachedNovelDetails(
        novelId: novel.id,
        filePath: novel.filePath,
        format: novel.format.name,
      );
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FormatException('书籍详情响应格式错误');
      }
      return NovelDetailsData.fromJson(Map<String, dynamic>.from(decoded));
    } on BookCacheException {
      rethrow;
    } catch (error) {
      // 保留缺失/为空/格式不支持等具体原因，避免一律泛化为“损坏”。
      throw BookCacheException(_localDetailsErrorReason(error));
    }
  }

  /// 把 Rust 缓存解析错误收敛为面向用户的具体原因。
  String _localDetailsErrorReason(Object error) {
    final raw = error.toString();
    if (raw.contains('本地缓存文件缺失') || raw.contains('本地缓存文件不可用')) {
      return '本地缓存文件缺失，请重新下载';
    }
    if (raw.contains('本地缓存文件为空')) {
      return '本地缓存文件为空或已损坏，请重新下载';
    }
    if (raw.contains('不支持的缓存书籍格式')) {
      return '本地缓存格式不支持，请重新下载';
    }
    return '本地缓存文件损坏或无法解析，请重新下载';
  }

  NovelDetailsData _mockDetails(rust.NovelMetadata novel) {
    final data = MockNovelData.instance;
    if (data.contents[novel.filePath] == null) {
      data.addFromPath(novel.filePath);
    }
    final content = data.contents[novel.filePath];
    final chapters = <NovelChapterSummary>[];
    var wordCount = 0;
    if (content != null) {
      for (final chapter in content.chapters) {
        final index = chapter.index.toInt();
        chapters.add(
          NovelChapterSummary(index: index, title: chapter.title),
        );
        final body = chapter.content ?? '';
        wordCount += body
            .runes
            .where((rune) => String.fromCharCode(rune).trim().isNotEmpty)
            .length;
      }
    }
    final isEpub = novel.format == rust.NovelFormat.epub;
    return NovelDetailsData(
      novelId: novel.id,
      readingSeconds: 0,
      wordCount: wordCount,
      chapterCount: chapters.length,
      chapters: chapters,
      epub: isEpub
          ? NovelEpubExtras(
              publisher: 'SlimeWorks 演示出版',
              language: 'zh-CN',
              description: (novel.notes ?? '').trim().isNotEmpty
                  ? novel.notes!.trim()
                  : '这是一本用于演示书籍详情页的示例作品，封面、阅读进度、章节与扩展元数据都会在这里呈现。',
              subjects: novel.tags,
            )
          : null,
    );
  }
}

/// 阅读时长统计：本机/节点各自持久化，本地保留一层乐观缓存供首页立即刷新。
class NovelReadingStatsService extends GetxService {
  final RxMap<String, int> readingSeconds = <String, int>{}.obs;
  final RxBool isLoading = false.obs;

  /// 阅读时长版本号：供列表只在统计真正变化时重算派生数据。
  final RxInt revision = 0.obs;
  final Map<String, int> _plainSeconds = <String, int>{};

  int secondsOf(String novelId) => readingSeconds[novelId] ?? 0;

  /// 不建立 Obx 依赖的只读访问，避免大列表因一次统计写入整页重建。
  int secondsOfUntracked(String novelId) => _plainSeconds[novelId] ?? 0;

  Map<String, int> get plainSeconds => _plainSeconds;

  void _commitReadingSeconds(Map<String, int> result) {
    _plainSeconds
      ..clear()
      ..addAll(result);
    readingSeconds.assignAll(result);
    revision.value++;
  }

  /// 书籍列表刷新后同步本机与各远程节点的阅读时长。
  Future<void> refreshFromLibrary(List<rust.NovelMetadata> books) async {
    final previous = Map<String, int>.of(readingSeconds);
    final result = <String, int>{};
    final localIds = <String>[];
    final remoteByNode = <String, Map<String, String>>{};
    for (final book in books) {
      final remote = parseRemoteNovelId(book.id);
      if (remote == null) {
        localIds.add(book.id);
      } else {
        remoteByNode.putIfAbsent(remote.nodeId, () => <String, String>{})[
          book.id
        ] = remote.rawId;
      }
    }
    if (MockMode.enabled) {
      for (final book in books) {
        final base = book.progress <= 0
            ? 0
            : 600 + (book.progress * 7200).round();
        result[book.id] = previous[book.id] ?? base;
      }
      _commitReadingSeconds(result);
      return;
    }
    isLoading.value = true;
    try {
      final futures = <Future<void>>[];
      if (localIds.isNotEmpty) {
        futures.add(() async {
          try {
            final raw = await rust.getNovelReadingStats();
            final decoded = jsonDecode(raw);
            final localStats = decoded is Map
                ? Map<String, dynamic>.from(decoded)
                : <String, dynamic>{};
            for (final id in localIds) {
              final value = localStats[id];
              final parsed = value is num
                  ? value.toInt()
                  : int.tryParse(value?.toString() ?? '');
              result[id] = parsed ?? previous[id] ?? 0;
            }
          } catch (_) {
            for (final id in localIds) {
              result[id] = previous[id] ?? 0;
            }
          }
        }());
      }
      final nodeService = GetIt.I.isRegistered<NodeSettingsService>()
          ? GetIt.I<NodeSettingsService>()
          : null;
      if (nodeService != null) {
        for (final entry in remoteByNode.entries) {
          futures.add(() async {
            try {
              final rawStats = await nodeService.fetchNodeNovelReadingStats(
                nodeId: entry.key,
              );
              for (final mapping in entry.value.entries) {
                result[mapping.key] = rawStats[mapping.value] ?? 0;
              }
            } catch (_) {
              for (final id in entry.value.keys) {
                result[id] = previous[id] ?? 0;
              }
            }
          }());
        }
      }
      await Future.wait(futures);
      _commitReadingSeconds(result);
    } finally {
      isLoading.value = false;
    }
  }

  /// 记录一次阅读会话时长；先乐观更新本地缓存，再持久化到本机/节点。
  /// [localOnly] 为 true 时只更新本地缓存（已缓存书籍离线阅读不请求节点）。
  Future<void> recordSession({
    required rust.NovelMetadata novel,
    required int seconds,
    bool localOnly = false,
  }) async {
    if (seconds <= 0) return;
    final optimistic = (readingSeconds[novel.id] ?? 0) + seconds;
    readingSeconds[novel.id] = optimistic;
    _plainSeconds[novel.id] = optimistic;
    revision.value++;
    if (localOnly) return;
    final remote = parseRemoteNovelId(novel.id);
    if (MockMode.enabled) return;
    try {
      if (remote != null) {
        final nodeService = GetIt.I.isRegistered<NodeSettingsService>()
            ? GetIt.I<NodeSettingsService>()
            : null;
        if (nodeService == null) return;
        final total = await nodeService.addNodeNovelReadingSeconds(
          nodeId: remote.nodeId,
          novelId: remote.rawId,
          seconds: seconds,
        );
        if (total > 0) {
          readingSeconds[novel.id] = total;
          _plainSeconds[novel.id] = total;
          revision.value++;
        }
      } else {
        final total = await rust.addNovelReadingSeconds(
          novelId: novel.id,
          seconds: BigInt.from(seconds),
        );
        final normalized = total.toInt();
        readingSeconds[novel.id] = normalized;
        _plainSeconds[novel.id] = normalized;
        revision.value++;
      }
    } catch (_) {
      // 统计失败不影响阅读，保留乐观值。
    }
  }
}
