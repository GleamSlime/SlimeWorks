library;

/// Manga 收藏夹 ViewModel

import 'dart:convert';

import 'package:get/get.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/manga_error_text.dart';
import 'package:slime_works/core/services/manga_service.dart';
import 'package:slime_works/core/viewmodels/base_viewmodel.dart';
import 'package:slime_works/pages/manga/models/manga_models.dart';

/// 收藏夹状态管理
class MangaFavouritesViewModel extends BaseViewModel {
  final MangaService _service = getIt<MangaService>();

  /// 收藏漫画列表
  final RxList<MangaComic> comics = <MangaComic>[].obs;

  /// 分页信息
  final Rx<MangaPagination?> pagination = Rx<MangaPagination?>(null);

  /// 是否正在加载更多
  final RxBool isLoadingMore = false.obs;

  /// 首屏/刷新与分页失败分开保存，避免基类消费 errorMessage 后错误详情消失。
  final RxnString refreshError = RxnString();
  final RxnString loadMoreError = RxnString();

  int _currentPage = 1;
  final Rx<MangaSortOrder> _sort = MangaSortOrder.dateDescending.obs;
  bool _isRefreshing = false;
  int _generation = 0;

  MangaSortOrder get sort => _sort.value;

  bool _pageStateRestored = false;

  void restorePageState(Map<String, Object?> filters) {
    if (_pageStateRestored) return;
    _pageStateRestored = true;
    final order = filters['sort'];
    if (order is String) {
      _sort.value = MangaSortOrder.values
          .where((value) => value.name == order || value.value == order)
          .firstOrNull ?? _sort.value;
    }
  }

  Map<String, Object?> exportPageState() => {'sort': _sort.value.name};

  @override
  Future<void> onInitAsync() async {
    await super.onInitAsync();
    await reload();
  }

  /// 刷新收藏列表（可更换排序方式）
  ///
  /// 刻意不叫 refresh：GetxController.update() 内部就是调 refresh() 通知监听者，
  /// 覆写同名方法会让 update() 走成"重新联网拉一遍"，界面永远收不到错误态/加载态。
  Future<void> reload({MangaSortOrder? sort}) async {
    if (_isRefreshing) return;
    final nextSort = sort ?? _sort.value;
    final sortChanged = nextSort != _sort.value;
    _isRefreshing = true;
    final generation = ++_generation;
    _sort.value = nextSort;
    if (sortChanged) _currentPage = 1;
    refreshError.value = null;
    loadMoreError.value = null;
    if (sortChanged) {
      // 排序变了，旧顺序的数据不能在新请求期间继续冒充当前结果。
      comics.clear();
      pagination.value = null;
    }
    isLoadingMore.value = false;
    clearError();
    setLoading(true);
    try {
      final result = await _service.getFavourites(page: 1, sort: _sort.value);
      if (generation != _generation) return;
      comics.assignAll(result.comics);
      pagination.value = result.pagination;
      _currentPage = 1;
      clearError();
    } catch (e) {
      if (generation != _generation) return;
      final message = MangaErrorText.describe(e);
      refreshError.value = message;
      setError(message);
    } finally {
      if (generation == _generation) {
        setLoading(false);
        _isRefreshing = false;
      }
    }
  }

  /// 加载下一页收藏；失败后页码不前进，可由底部按钮直接重试。
  Future<void> loadMore() async {
    final p = pagination.value;
    if (p == null ||
        _currentPage >= p.pages ||
        isLoadingMore.value ||
        _isRefreshing) {
      return;
    }

    final generation = _generation;
    final pageToLoad = _currentPage + 1;
    isLoadingMore.value = true;
    loadMoreError.value = null;
    try {
      final result = await _service.getFavourites(
        page: pageToLoad,
        sort: _sort.value,
      );
      if (generation != _generation) return;
      comics.addAll(result.comics);
      pagination.value = result.pagination;
      _currentPage = pageToLoad;
    } catch (e) {
      if (generation == _generation) {
        loadMoreError.value = MangaErrorText.describe(e);
      }
    } finally {
      if (generation == _generation) isLoadingMore.value = false;
    }
  }

  /// 是否还有更多收藏
  bool get hasMore {
    final p = pagination.value;
    return p != null && _currentPage < p.pages;
  }

  /// 导出字段版本标识，便于后续备份文件识别。
  static const String exportSchema = 'slimeworks.manga.favourites/v1';

  Map<String, dynamic> _comicToBackupJson(MangaComic comic) {
    return {
      'id': comic.id,
      'title': comic.title,
      'author': comic.author,
      'chinese_team': comic.chineseTeam,
      'description': comic.description,
      'thumb': {
        'original_name': comic.thumb.originalName,
        'path': comic.thumb.path,
        'file_server': comic.thumb.fileServer,
      },
      'categories': comic.categories,
      'tags': comic.tags,
      'eps_count': comic.epsCount,
      'pages_count': comic.pagesCount,
      'likes_count': comic.likesCount,
      'views_count': comic.viewsCount,
      'comments_count': comic.commentsCount,
      'finished': comic.finished,
      'created_at': comic.createdAt,
      'updated_at': comic.updatedAt,
      'share_id': comic.shareId,
    };
  }

  /// 把当前已加载的收藏序列化为 JSON 备份文本。
  String exportJson({DateTime? now}) {
    return const JsonEncoder.withIndent('  ').convert({
      'schema': exportSchema,
      'exported_at': (now ?? DateTime.now()).toUtc().toIso8601String(),
      'count': comics.length,
      'comics': comics.map(_comicToBackupJson).toList(),
    });
  }

  /// 把当前已加载的收藏序列化为 CSV 文本。
  String exportCsv() {
    const header = [
      'id',
      'title',
      'author',
      'chinese_team',
      'categories',
      'tags',
      'eps_count',
      'pages_count',
      'likes_count',
      'views_count',
      'finished',
      'thumb_url',
      'updated_at',
      'description',
    ];
    String escape(Object? value) {
      final text = (value ?? '').toString().replaceAll('"', '""');
      return text.contains(',') ||
              text.contains('"') ||
              text.contains('\n') ||
              text.contains('\r')
          ? '"$text"'
          : text;
    }

    final buffer = StringBuffer(header.join(','));
    for (final comic in comics) {
      buffer
        ..write('\n')
        ..write([
          comic.id,
          comic.title,
          comic.author ?? '',
          comic.chineseTeam ?? '',
          comic.categories.join('|'),
          comic.tags.join('|'),
          comic.epsCount,
          comic.pagesCount,
          comic.likesCount,
          comic.viewsCount,
          comic.finished ? 'true' : 'false',
          comic.thumb.fullUrl,
          comic.updatedAt ?? '',
          comic.description ?? '',
        ].map(escape).join(','));
    }
    return buffer.toString();
  }
}
