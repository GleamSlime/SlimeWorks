import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/services/novel_book_cache_service.dart';
import 'package:slime_works/core/services/novel_cover_cache_service.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/utils/novel_cover_cache_paths.dart';
import 'package:slime_works/core/widgets/novel_cover_image.dart';
import 'package:slime_works/core/widgets/novel_text_cover.dart';
import 'package:slime_works/pages/collection/library/components/library_book_card.dart';
import 'package:slime_works/pages/collection/library/components/library_book_detail_sections.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

/// 解析书籍详情页的全局背景图源；无封面返回空串。
String _novelBackgroundSource(NovelMetadata novel) {
  if ((novel.coverPath ?? '').trim().isEmpty) return '';
  return NovelCoverCacheService.instance.resolveCoverSource(
        novel,
        kNovelCoverDetailWidth,
      ) ??
      '';
}

/// 把当前书籍封面写入应用全局背景图，供侧栏、appbar 与正文一起透出。
void _setGlobalNovelBackground(NovelMetadata novel) {
  if (!GetIt.I.isRegistered<DesktopScreenProvider>()) return;
  final provider = GetIt.I<DesktopScreenProvider>();
  final path = _novelBackgroundSource(novel);
  if (provider.globalBackgroundPath.value != path) {
    provider.globalBackgroundPath.value = path;
  }
}

/// 打书籍详情页。
void openLibraryBookDetail(BuildContext context, NovelMetadata novel) {
  _setGlobalNovelBackground(novel);
  CollectionLibraryBookDetailRoute($extra: novel).push<void>(context);
}

/// 书籍详情页：高斯模糊封面背景 + 磨砂信息卡片，展示阅读统计、元数据与章节目录。
class LibraryBookDetailScreen extends StatefulWidget {
  const LibraryBookDetailScreen({super.key, required this.novel});

  final NovelMetadata novel;

  @override
  State<LibraryBookDetailScreen> createState() =>
      _LibraryBookDetailScreenState();
}

class _LibraryBookDetailScreenState extends State<LibraryBookDetailScreen> {
  NovelDetailsData? _details;
  String? _error;
  bool _loading = true;
  String _appliedBackgroundPath = '';
  NovelMetadata? _cachedNovel;
  bool _cacheUnusable = false;

  NovelDetailsService get _detailsService =>
      GetIt.I.isRegistered<NovelDetailsService>()
      ? GetIt.I<NovelDetailsService>()
      : NovelDetailsService();

  NovelReadingStatsService? get _statsService =>
      GetIt.I.isRegistered<NovelReadingStatsService>()
      ? GetIt.I<NovelReadingStatsService>()
      : null;

  @override
  void initState() {
    super.initState();
    _syncGlobalBackground();
    unawaited(bookCacheService.ensureLoaded());
    _load();
  }

  /// 同步当前书籍的全局背景图；重复赋值会触发无意义重建，先比对路径。
  void _syncGlobalBackground() {
    if (!GetIt.I.isRegistered<DesktopScreenProvider>()) return;
    final provider = GetIt.I<DesktopScreenProvider>();
    final path = _novelBackgroundSource(_liveNovel);
    if (provider.globalBackgroundPath.value != path) {
      provider.globalBackgroundPath.value = path;
    }
    _appliedBackgroundPath = path;
  }

  @override
  void dispose() {
    final applied = _appliedBackgroundPath;
    // 路由树卸载发生在退场动画结束后，这里直接清理且只清理仍属于本页的值。
    if (applied.isNotEmpty && GetIt.I.isRegistered<DesktopScreenProvider>()) {
      final provider = GetIt.I<DesktopScreenProvider>();
      if (provider.globalBackgroundPath.value == applied) {
        provider.globalBackgroundPath.value = '';
      }
    }
    super.dispose();
  }

  Future<void> _cacheNovel(NovelMetadata novel) async {
    try {
      await bookCacheService.cacheBook(novel);
    } catch (e) {
      if (!mounted) return;
      AppFeedback.error('缓存失败：$e');
    }
  }

  /// 再次点击已下载按钮释放缓存文件，恢复到未下载状态。
  Future<void> _releaseCachedNovel(NovelMetadata novel) async {
    try {
      await bookCacheService.remove(novel.id);
    } catch (e) {
      if (!mounted) return;
      AppFeedback.error('释放缓存失败：$e');
    }
  }

  /// 详情页下载按钮：未下载 / 下载中 / 已下载三态与缓存服务同步。
  Widget _buildDownloadButton(BuildContext context, NovelMetadata novel) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final service = bookCacheService;
    return Obx(() {
      final task = service.taskOf(novel.id);
      if (task != null) {
        final progress = task.progress;
        final label = progress == null
            ? '下载中…'
            : '下载中 ${(progress * 100).round()}%';
        return OutlinedButton.icon(
          key: const ValueKey('detail-download'),
          onPressed: null,
          style: OutlinedButton.styleFrom(
            foregroundColor: s.textPrimary,
            side: BorderSide(color: s.borderStrong),
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace16,
              vertical: m.kSpace12,
            ),
          ),
          icon: SizedBox(
            width: m.kSpace16,
            height: m.kSpace16,
            child: CircularProgressIndicator(strokeWidth: 2, color: s.accent),
          ),
          label: Text(label),
        );
      }
      if (service.isCached(novel.id)) {
        return OutlinedButton.icon(
          key: const ValueKey('detail-download'),
          onPressed: () => _releaseCachedNovel(novel),
          style: OutlinedButton.styleFrom(
            foregroundColor: s.accentText,
            side: BorderSide(color: s.accent.withValues(alpha: 0.5)),
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace16,
              vertical: m.kSpace12,
            ),
          ),
          icon: DrawIcon(
            StrokeIcons.downloadDone,
            size: m.kSpace18,
            color: s.accentText,
          ),
          label: const Text('已下载'),
        );
      }
      return OutlinedButton.icon(
        key: const ValueKey('detail-download'),
        onPressed: () => _cacheNovel(novel),
        style: OutlinedButton.styleFrom(
          foregroundColor: s.textPrimary,
          side: BorderSide(color: s.borderStrong),
          padding: EdgeInsets.symmetric(
            horizontal: m.kSpace16,
            vertical: m.kSpace12,
          ),
        ),
        icon: DrawIcon(StrokeIcons.download, size: m.kSpace18),
        label: const Text('下载'),
      );
    });
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _cacheUnusable = false;
    });
    try {
      var target = widget.novel;
      _cachedNovel = null;
      // 已缓存远程书优先本地缓存元数据，离线/节点熔断时不再请求节点。
      if (parseRemoteNovelId(widget.novel.id) != null) {
        final cache = bookCacheService;
        await cache.ensureLoaded();
        final cached = cache.cachedBooks[widget.novel.id];
        if (cached != null) {
          await cache.validateUsable(cached);
          final localNovel = cache.localMetadataFor(cached);
          _cachedNovel = localNovel;
          target = localNovel;
        }
      }
      final details = await _detailsService.fetch(target);
      if (!mounted) return;
      _syncGlobalBackground();
      setState(() {
        _details = details;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      _cachedNovel = null;
      setState(() {
        _error = e.toString();
        _loading = false;
        _cacheUnusable = e is BookCacheException;
      });
    }
  }

  /// 缓存确实不可用时重新下载并重跑详情加载。
  Future<void> _redownloadCachedNovel() async {
    final cache = bookCacheService;
    final source = cache.cachedBooks[widget.novel.id]?.novel ?? widget.novel;
    setState(() {
      _loading = true;
      _error = null;
      _cacheUnusable = false;
    });
    try {
      await cache.remove(widget.novel.id);
      await cache.cacheBook(source);
      if (!mounted) return;
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '重新下载失败：$e';
        _loading = false;
        _cacheUnusable = true;
      });
    }
  }

  NovelLibraryViewModel get _libraryViewModel =>
      Get.isRegistered<NovelLibraryViewModel>()
      ? Get.find<NovelLibraryViewModel>()
      : Get.put(NovelLibraryViewModel());

  /// 已缓存书籍优先本地缓存元数据，其余以书库 VM 实时元数据为准。
  NovelMetadata get _liveNovel {
    final cached = _cachedNovel;
    if (cached != null) return cached;
    if (!Get.isRegistered<NovelLibraryViewModel>()) return widget.novel;
    return Get.find<NovelLibraryViewModel>().novelById(widget.novel.id) ??
        widget.novel;
  }

  Future<void> _openReader({int? chapterIndex}) async {
    await openLibraryNovel(
      context,
      _libraryViewModel,
      _liveNovel,
      initialChapterIndex: chapterIndex,
    );
    if (!mounted) return;
    await _load();
  }

  /// 是否读过：有进度或已有最后阅读时间，两者皆无才视为未读。
  bool _hasRead(NovelMetadata novel) =>
      novel.progress > 0 || novel.lastReadAt != null;

  int _resumeChapterIndex(NovelMetadata novel) {
    final chapters = _details?.chapters ?? const <NovelChapterSummary>[];
    if (chapters.isEmpty) return 0;
    final progress = novel.progress.clamp(0.0, 1.0);
    if (progress <= 0) return 0;
    return (progress * chapters.length)
        .floor()
        .clamp(0, chapters.length - 1);
  }

  String _resumeChapterLabel(NovelMetadata novel) {
    final chapters = _details?.chapters ?? const <NovelChapterSummary>[];
    if (chapters.isEmpty) return '阅读';
    final index = _resumeChapterIndex(novel);
    final title = chapters[index].title.trim();
    return '阅读 ${title.isEmpty ? '第${index + 1}章' : title}';
  }

  int _effectiveReadingSeconds(NovelDetailsData? details) {
    final persisted = details?.readingSeconds ?? 0;
    final cached = _statsService?.secondsOf(widget.novel.id) ?? 0;
    return persisted > cached ? persisted : cached;
  }

  void _goBack(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/collection/library');
    }
  }

  Widget? _favoriteBadge(BuildContext context, NovelMetadata novel) {
    if (!novel.isFavorite) return null;
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace10,
        vertical: m.kSpace6,
      ),
      decoration: BoxDecoration(
        color: s.surface.withValues(alpha: s.isDark ? 0.42 : 0.74),
        borderRadius: m.radiusPill,
        border: Border.all(color: s.glassBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DrawIcon(
            StrokeIcons.favorite,
            size: m.kSpace14,
            color: const Color(0xFFFF7A9A),
          ),
          SizedBox(width: m.kSpace4),
          Text(
            '已收藏',
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              color: s.textPrimary,
            ),
          ),
        ],
      ),
    );
  }

  ScreenChromeData _buildChromeData(BuildContext context, NovelMetadata novel) {
    final badge = _favoriteBadge(context, novel);
    return ScreenChromeData(
      title: '书籍详情',
      enableMobileImmersiveMode: true,
      leading: IconButton(
        key: const ValueKey('detail-back'),
        tooltip: '返回',
        icon: DrawIcon(StrokeIcons.arrowBack),
        onPressed: () => _goBack(context),
      ),
      actions: badge == null ? const <Widget>[] : <Widget>[badge],
    );
  }

  @override
  Widget build(BuildContext context) {
    final novel = _liveNovel;
    final localChrome = useLocalScreenChrome();
    final s = AppSemantic.of(context);
    // 背景图由应用全局外壳统一绘制（侧栏 + appbar + 正文共用），
    // 页面只铺一层轻量可读性渐变，不能再盖实心底或再画一张局部背景。
    final backdrop = s.canvas;
    return ScreenChrome(
      data: _buildChromeData(context, novel),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    backdrop.withValues(alpha: 0.08),
                    backdrop.withValues(alpha: 0.28),
                    backdrop.withValues(alpha: 0.48),
                  ],
                  stops: const [0, 0.52, 1],
                ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  if (localChrome) _buildTopBar(context, novel),
                  Expanded(child: _buildContent(context, novel)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(BuildContext context, NovelMetadata novel) {
    final m = AppTheme.metrics;
    final badge = _favoriteBadge(context, novel);
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace12,
        vertical: m.kSpace8,
      ),
      child: Row(
        children: [
          LibraryDetailGlassIconButton(
            key: const ValueKey('detail-back'),
            icon: StrokeIcons.arrowBack,
            tooltip: '返回',
            onTap: () => _goBack(context),
          ),
          SizedBox(width: m.kSpace8),
          Expanded(
            child: Text(
              '书籍详情',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize17,
                weight: FontWeight.w600,
                color: AppSemantic.of(context).textPrimary,
              ),
            ),
          ),
          ?badge,
        ],
      ),
    );
  }

  Widget _buildContent(BuildContext context, NovelMetadata novel) {
    final semantic = AppSemantic.of(context);
    if (_loading) {
      return Center(
        child: CircularProgressIndicator(color: semantic.textSecondary),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(AppTheme.metrics.kSpace24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DrawIcon(
                StrokeIcons.errorOutline,
                size: AppTheme.metrics.iconSize64,
                color: semantic.textSecondary,
              ),
              SizedBox(height: AppTheme.metrics.kSpace12),
              Text(
                '加载书籍详情失败\n$_error',
                textAlign: TextAlign.center,
                style: AppTextStyles.role(
                  context,
                  fontSize: AppTheme.metrics.fontSize14,
                  color: semantic.textSecondary,
                ),
              ),
              SizedBox(height: AppTheme.metrics.kSpace16),
              Wrap(
                spacing: AppTheme.metrics.kSpace12,
                children: [
                  ElevatedButton(
                    key: const ValueKey('detail-retry'),
                    onPressed: _load,
                    child: const Text('重试'),
                  ),
                  if (_cacheUnusable)
                    FilledButton(
                      key: const ValueKey('detail-redownload'),
                      onPressed: _redownloadCachedNovel,
                      child: const Text('重新下载'),
                    ),
                  OutlinedButton(
                    onPressed: () {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go('/collection/library');
                      }
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: semantic.textPrimary,
                      side: BorderSide(color: semantic.borderStrong),
                    ),
                    child: const Text('返回书库'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    final details = _details;
    if (details == null) return const SizedBox.shrink();
    final m = AppTheme.metrics;
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 900;
        final horizontalPadding = isWide ? scaleW(40) : m.kSpace16;
        // 实际可用内容宽度（扣掉左右 padding 并限制最大宽度），
        // 网格列宽必须按它计算，不能直接用 constraints.maxWidth。
        final contentWidth = (constraints.maxWidth - horizontalPadding * 2)
            .clamp(0.0, 1120.0)
            .toDouble();
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            m.kSpace8,
            horizontalPadding,
            m.kSpace40,
          ),
          child: Center(
            child: SizedBox(
              width: contentWidth,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeroCard(
                    context,
                    details,
                    novel: novel,
                    isWide: isWide,
                    availableWidth: contentWidth,
                  ),
                  SizedBox(height: m.kSpace16),
                  buildLibraryBookDetailStatsGrid(
                    context,
                    novel: novel,
                    details: details,
                    maxWidth: contentWidth,
                    readingSeconds: () => _effectiveReadingSeconds(details),
                  ),
                  SizedBox(height: m.kSpace16),
                  buildLibraryBookDetailInfoCard(
                    context,
                    novel: novel,
                    details: details,
                  ),
                  if (details.epub != null && !details.epub!.isEmpty) ...[
                    SizedBox(height: m.kSpace16),
                    buildLibraryBookDetailEpubCard(context, details.epub!),
                  ],
                  SizedBox(height: m.kSpace16),
                  buildLibraryBookDetailChaptersCard(
                    context,
                    details: details,
                    currentChapterIndex: _resumeChapterIndex(novel),
                    onChapterTap: (index) => _openReader(chapterIndex: index),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeroCard(
    BuildContext context,
    NovelDetailsData details, {
    required NovelMetadata novel,
    required bool isWide,
    required double availableWidth,
  }) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final author = (novel.author ?? '').trim();
    final cover = _coverImage(novel);
    final coverWidth = isWide
        ? scaleW(220)
        : (availableWidth * 0.42)
              .clamp(scaleW(104), scaleW(168))
              .toDouble();
    final coverCard = Container(
      width: coverWidth,
      decoration: BoxDecoration(
        borderRadius: m.radius16,
        boxShadow: [
          BoxShadow(
            color: s.shadowKey,
            blurRadius: 26,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: m.radius16,
        child: AspectRatio(
          aspectRatio: 2 / 3,
          child: cover ?? NovelTextCover(title: novel.title, fontSize: 42),
        ),
      ),
    );
    final info = Column(
      crossAxisAlignment: isWide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Text(
          novel.title,
          textAlign: isWide ? TextAlign.start : TextAlign.center,
          style: AppTextStyles.role(
            context,
            fontSize: isWide ? m.fontSize24 : m.fontSize20,
            weight: FontWeight.w700,
            color: s.textPrimary,
            height: 1.2,
          ),
        ),
        SizedBox(height: m.kSpace8),
        Wrap(
          alignment: isWide ? WrapAlignment.start : WrapAlignment.center,
          spacing: m.kSpace8,
          runSpacing: m.kSpace6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              author.isEmpty ? '未知作者' : author,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize14,
                color: s.textSecondary,
              ),
            ),
            LibraryDetailChipLabel(text: novel.format.name.toUpperCase()),
            Obx(() {
              _effectiveReadingSeconds(details);
              return LibraryDetailChipLabel(
                text: readingStatusLabel(novel.progress),
                color: novel.progress >= 0.98
                    ? s.success.color
                    : s.accentText,
              );
            }),
            if (novel.tags.isNotEmpty)
              for (final tag in novel.tags.take(4))
                LibraryDetailChipLabel(text: tag),
          ],
        ),
        SizedBox(height: m.kSpace16),
        Wrap(
          alignment: isWide ? WrapAlignment.start : WrapAlignment.center,
          spacing: m.kSpace12,
          runSpacing: m.kSpace8,
          children: [
            // 开始阅读与继续阅读是同一个入口：未读显示「开始阅读」，读过显示最后章节名。
            if (_hasRead(novel))
              OutlinedButton.icon(
                key: const ValueKey('detail-resume-reading'),
                onPressed: () => _openReader(
                  chapterIndex: _resumeChapterIndex(novel),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: s.textPrimary,
                  side: BorderSide(color: s.borderStrong),
                  padding: EdgeInsets.symmetric(
                    horizontal: m.kSpace16,
                    vertical: m.kSpace12,
                  ),
                ),
                icon: DrawIcon(StrokeIcons.book, size: m.kSpace18),
                label: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: scaleW(220)),
                  child: Text(
                    _resumeChapterLabel(novel),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              )
            else
              FilledButton.icon(
                key: const ValueKey('detail-start-reading'),
                onPressed: () => _openReader(chapterIndex: 0),
                style: FilledButton.styleFrom(
                  padding: EdgeInsets.symmetric(
                    horizontal: m.kSpace18,
                    vertical: m.kSpace12,
                  ),
                ),
                icon: DrawIcon(StrokeIcons.menuBook, size: m.kSpace18),
                label: const Text('开始阅读'),
              ),
            _buildDownloadButton(context, novel),
          ],
        ),
      ],
    );
    return LibraryDetailFrostedPanel(
      key: const ValueKey('detail-hero-card'),
      padding: EdgeInsets.all(isWide ? m.kSpace24 : m.kSpace16),
      child: isWide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                coverCard,
                SizedBox(width: m.kSpace24),
                Expanded(child: info),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(child: coverCard),
                SizedBox(height: m.kSpace16),
                info,
              ],
            ),
    );
  }

  Widget? _coverImage(NovelMetadata novel) {
    if ((novel.coverPath ?? '').trim().isEmpty) return null;
    // 详情页使用 480 档位缩略图（与列表 240 档位分开缓存），回退源封面由组件内部处理
    return NovelCoverImage(
      novel: novel,
      coverWidth: kNovelCoverDetailWidth,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      fallbackBuilder: (context) =>
          NovelTextCover(title: novel.title, fontSize: 42),
    );
  }

}
