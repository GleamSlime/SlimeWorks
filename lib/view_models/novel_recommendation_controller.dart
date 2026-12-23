import 'dart:async';

import 'package:get/get.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/services/node/node_alert_policy.dart';
import 'package:slime_works/core/services/novel_recommendation_service.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

const Loggers _recommendLogger = Loggers(name: '书库推荐');

/// 推荐卡片条目：复用书库已有元数据，额外带分数与理由。
class NovelRecommendationEntry {
  const NovelRecommendationEntry({
    required this.novel,
    required this.score,
    required this.reason,
  });

  final NovelMetadata novel;
  final double score;
  final String reason;
}

class _SourceState {
  _SourceState({required this.isLocal, required this.nodeId});

  final bool isLocal;
  final String nodeId;
  final List<NovelRecommendationEntry> buffer = <NovelRecommendationEntry>[];
  int offset = 0;
  bool hasMore = true;
  bool unsupported = false;
  bool failed = false;
}

class _LoadPageResult {
  const _LoadPageResult({
    required this.items,
    required this.hasMore,
    required this.unsupportedOnly,
    this.error,
  });

  final List<NovelRecommendationEntry> items;
  final bool hasMore;
  final bool unsupportedOnly;
  final String? error;
}

/// 首页「为你推荐」分页控制器。
///
/// 只负责异步取数、跨节点归并、去重与过期请求丢弃；不参与首页其它区块的
/// Obx 构建，避免推荐请求阻塞「最近阅读」「阅读时间最长」。
class NovelRecommendationController {
  NovelRecommendationController({
    required this.viewModel,
    NovelRecommendationService? service,
    this.pageSize = 12,
  }) : _service =
           service ??
           (getIt.isRegistered<NovelRecommendationService>()
               ? getIt<NovelRecommendationService>()
               : NovelRecommendationService(
                   nodeSettingsService: viewModel.nodeSettingsService,
                 ));

  final NovelLibraryViewModel viewModel;
  final NovelRecommendationService _service;
  final int pageSize;

  final RxList<NovelRecommendationEntry> items =
      <NovelRecommendationEntry>[].obs;
  final RxBool isLoading = false.obs;
  final RxBool isLoadingMore = false.obs;
  final RxBool hasMore = false.obs;
  final RxBool isInitialized = false.obs;
  final RxBool unsupported = false.obs;
  final RxString error = ''.obs;
  final RxString loadMoreError = ''.obs;

  final List<_SourceState> _sources = <_SourceState>[];
  final Set<String> _seenBookIds = <String>{};
  Map<String, NovelMetadata>? _bookIndex;
  Worker? _novelsWorker;
  Worker? _remoteNovelsWorker;
  Worker? _activeNodeWorker;
  Timer? _reloadDebounce;
  int _generation = 0;
  bool _started = false;
  bool _disposed = false;

  /// 监听书库、远程书库与活动节点变化并触发首屏加载；重复调用只生效一次。
  void start() {
    if (_started || _disposed) return;
    _started = true;
    _novelsWorker = ever<List<NovelMetadata>>(
      viewModel.novels,
      (_) => _scheduleReload(),
    );
    _remoteNovelsWorker = ever<List<NovelMetadata>>(
      viewModel.remoteNovels,
      (_) => _scheduleReload(),
    );
    _activeNodeWorker = ever<String>(
      viewModel.nodeSettingsService.activeNodeId,
      (_) => _scheduleReload(),
    );
    unawaited(reload());
  }

  /// 防抖调度重载，避免书库列表连续变更时重复请求推荐。
  void _scheduleReload() {
    if (_disposed) return;
    _reloadDebounce?.cancel();
    _reloadDebounce = Timer(const Duration(milliseconds: 180), () {
      if (_disposed) return;
      unawaited(reload());
    });
  }

  /// 重新加载第一页：清空旧结果，递增代际让在途请求失效。
  Future<void> reload() async {
    if (_disposed) return;
    final generation = ++_generation;
    _reloadDebounce?.cancel();
    _bookIndex = null;
    _seenBookIds.clear();
    _sources
      ..clear()
      ..addAll(_buildSources());
    // 重新加载期间保留已展示条目，避免列表瞬间变矮把滚动位置弹回页面中部。
    hasMore.value = false;
    unsupported.value = false;
    error.value = '';
    loadMoreError.value = '';
    isLoadingMore.value = false;

    if (_sources.isEmpty) {
      items.clear();
      isLoading.value = false;
      isInitialized.value = true;
      return;
    }

    isLoading.value = true;
    final result = await _loadNextPage(generation);
    if (_disposed || generation != _generation) return;
    isLoading.value = false;
    isInitialized.value = true;
    if (result.items.isNotEmpty) {
      items
        ..clear()
        ..addAll(result.items);
    } else if (result.error == null) {
      items.clear();
    }
    unsupported.value = result.unsupportedOnly;
    if (result.error != null) {
      if (items.isEmpty) {
        error.value = result.error!;
      } else {
        loadMoreError.value = result.error!;
      }
    }
    hasMore.value = result.hasMore && error.value.isEmpty;
  }

  /// 滚动到底部时加载下一页。
  Future<void> loadMore() async {
    if (_disposed ||
        isLoading.value ||
        isLoadingMore.value ||
        !hasMore.value ||
        loadMoreError.isNotEmpty) {
      return;
    }
    final generation = _generation;
    isLoadingMore.value = true;
    final result = await _loadNextPage(generation);
    if (_disposed || generation != _generation) return;
    isLoadingMore.value = false;
    if (result.items.isNotEmpty) items.addAll(result.items);
    unsupported.value = result.unsupportedOnly;
    if (result.error != null) loadMoreError.value = result.error!;
    hasMore.value = result.hasMore;
  }

  /// 首页首屏失败后点重试。
  Future<void> retryInitial() async {
    if (_disposed || isLoading.value) return;
    await reload();
  }

  /// 加载更多失败后点重试：保留已加载条目，只重试失败来源。
  Future<void> retryLoadMore() async {
    if (_disposed || isLoadingMore.value) return;
    loadMoreError.value = '';
    for (final source in _sources) {
      source.failed = false;
    }
    if (!hasMore.value) hasMore.value = _hasRemaining();
    await loadMore();
  }

  /// 根据当前节点模式构造推荐来源：本机模式含本机与远程节点，远程模式仅远程节点。
  List<_SourceState> _buildSources() {
    final nodeService = viewModel.nodeSettingsService;
    final result = <_SourceState>[];
    if (!nodeService.isRemoteMode) {
      result.add(_SourceState(isLocal: true, nodeId: ''));
    }
    for (final node in nodeService.dataRemoteNodes) {
      result.add(_SourceState(isLocal: false, nodeId: node.id));
    }
    return result;
  }

  /// 从各来源按分数归并出下一页条目，并记录失败来源与不支持状态。
  Future<_LoadPageResult> _loadNextPage(int generation) async {
    for (final source in _sources) {
      source.failed = false;
    }
    final page = <NovelRecommendationEntry>[];
    String? lastError;

    while (page.length < pageSize) {
      if (_disposed || generation != _generation) {
        return _LoadPageResult(
          items: const <NovelRecommendationEntry>[],
          hasMore: hasMore.value,
          unsupportedOnly: unsupported.value,
        );
      }
      // 先清掉各来源缓冲里已展示过的书籍，避免旧条目占住队头阻塞后续分页。
      for (final source in _sources) {
        if (source.buffer.isEmpty) continue;
        source.buffer.removeWhere(
          (entry) => _seenBookIds.contains(
            _recommendationBookId(entry.novel.id),
          ),
        );
      }
      // 每个仍有下一页的来源都必须先备好队头，否则会把 A 源的下一页
      // 排到 B 源已缓存的低分条目前面，破坏全局分数顺序。
      for (final source in _sources) {
        if (source.buffer.isEmpty &&
            source.hasMore &&
            !source.unsupported &&
            !source.failed) {
          final fetchError = await _fillSource(source, generation);
          if (_disposed || generation != _generation) {
            return _LoadPageResult(
              items: const <NovelRecommendationEntry>[],
              hasMore: hasMore.value,
              unsupportedOnly: unsupported.value,
            );
          }
          if (fetchError != null) {
            source.failed = true;
            // 本机模式只展示本机来源错误，远程节点断开提示统一过滤。
            if (NodeAlertPolicy.allowsSourceError(
              viewModel.nodeSettingsService,
              isRemoteSource: !source.isLocal,
            )) {
              lastError ??= fetchError;
            }
          }
        }
      }

      _SourceState? bestSource;
      NovelRecommendationEntry? bestEntry;
      for (final source in _sources) {
        if (source.buffer.isEmpty) continue;
        final head = source.buffer.first;
        if (bestEntry == null || _compareEntry(head, bestEntry) < 0) {
          bestSource = source;
          bestEntry = head;
        }
      }
      if (bestSource == null || bestEntry == null) {
        // 去重清空缓冲但来源仍有下一页时继续拉取，直到凑满本页或全部耗尽。
        if (_sources.any(
          (source) => source.hasMore && !source.unsupported && !source.failed,
        )) {
          continue;
        }
        break;
      }
      final entry = bestSource.buffer.removeAt(0);
      // 按书籍 ID 去重：跨来源同一本书只保留排序更靠前的一条，稳定保序。
      if (!_seenBookIds.add(_recommendationBookId(entry.novel.id))) continue;
      page.add(entry);
    }

    final unsupportedOnly =
        items.isEmpty &&
        page.isEmpty &&
        _sources.isNotEmpty &&
        _sources.every((source) => source.unsupported);
    return _LoadPageResult(
      items: page,
      hasMore: _hasRemaining(),
      unsupportedOnly: unsupportedOnly,
      error: lastError,
    );
  }

  /// 为单个来源补充至少一条可用条目，处理分页、去重与旧节点不支持降级。
  Future<String?> _fillSource(_SourceState source, int generation) async {
    var attempts = 0;
    while (source.buffer.isEmpty &&
        source.hasMore &&
        !source.unsupported &&
        attempts < 3) {
      attempts++;
      try {
        final page = source.isLocal
            ? await _service.fetchLocal(offset: source.offset, limit: pageSize)
            : await _service.fetchFromNode(
                nodeId: source.nodeId,
                offset: source.offset,
                limit: pageSize,
              );
        if (_disposed || generation != _generation) return null;
        if (page.items.isEmpty) {
          source.hasMore = false;
          return null;
        }
        final index = _ensureBookIndex();
        for (final item in page.items) {
          final syntheticId = source.isLocal
              ? item.novelId
              : 'remote:${source.nodeId}:${item.novelId}';
          // 去重统一在归并输出时按书籍 ID 处理，避免跨来源取数顺序影响分数排序。
          final novel = index[syntheticId];
          if (novel == null) continue;
          source.buffer.add(
            NovelRecommendationEntry(
              novel: novel,
              score: item.score,
              reason: item.reason,
            ),
          );
        }
        source.offset += page.items.length;
        source.hasMore = page.hasMore && page.items.isNotEmpty;
        source.buffer.sort(_compareEntry);
      } on Object catch (e) {
        if (_isUnsupportedActionError(e)) {
          // 旧节点不认识新 action：该来源置空，绝不回退本机代算。
          source.unsupported = true;
          source.hasMore = false;
          return null;
        }
        final message = _formatError(e);
        _recommendLogger.log(
          '获取推荐失败（${source.isLocal ? "本机" : "节点 ${source.nodeId}"}）: $message',
          name: '书库推荐',
        );
        return message;
      }
    }
    if (source.buffer.isEmpty && source.hasMore && attempts >= 3) {
      // 连续多页全是本地缺失/重复条目，停止继续请求该来源，避免滚动时放大请求。
      source.hasMore = false;
    }
    return null;
  }

  /// 判断是否还有可继续加载的条目或未耗尽的来源。
  bool _hasRemaining() {
    for (final source in _sources) {
      if (source.buffer.any(
        (entry) =>
            !_seenBookIds.contains(_recommendationBookId(entry.novel.id)),
      )) {
        return true;
      }
      if (source.hasMore && !source.unsupported) return true;
    }
    return false;
  }

  /// 推荐去重使用的书籍 ID：远程合成 ID 还原为节点侧原始 ID，保证同一本书只出现一次。
  String _recommendationBookId(String novelId) {
    final remote = parseRemoteNovelId(novelId);
    return remote?.rawId ?? novelId;
  }

  /// 构建并缓存合成 id 到书籍元数据的索引。
  Map<String, NovelMetadata> _ensureBookIndex() {
    final cached = _bookIndex;
    if (cached != null) return cached;
    final map = <String, NovelMetadata>{};
    for (final novel in viewModel.novels) {
      map[novel.id] = novel;
    }
    for (final novel in viewModel.remoteNovels) {
      map[novel.id] = novel;
    }
    _bookIndex = map;
    return map;
  }

  /// 按分数降序、id 升序比较推荐条目，保证排序稳定。
  int _compareEntry(
    NovelRecommendationEntry a,
    NovelRecommendationEntry b,
  ) {
    final byScore = b.score.compareTo(a.score);
    if (byScore != 0) return byScore;
    return a.novel.id.compareTo(b.novel.id);
  }

  /// 判断错误是否表示节点不支持推荐 action。
  bool _isUnsupportedActionError(Object error) {
    final message = _formatError(error).toLowerCase();
    return message.contains('不支持的动作') ||
        message.contains('unknown action') ||
        message.contains('暂不支持');
  }

  /// 提取 StateError 的 message，其余错误转为字符串。
  String _formatError(Object error) {
    if (error is StateError) return error.message;
    return error.toString();
  }

  /// 释放监听、定时器与缓存，并使在途请求失效。
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _reloadDebounce?.cancel();
    _reloadDebounce = null;
    _novelsWorker?.dispose();
    _remoteNovelsWorker?.dispose();
    _activeNodeWorker?.dispose();
    _novelsWorker = null;
    _remoteNovelsWorker = null;
    _activeNodeWorker = null;
    _sources.clear();
    _seenBookIds.clear();
    _bookIndex = null;
  }
}
