import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/services/novel_book_cache_service.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/utils/novel_cover_cache_paths.dart';
import 'package:slime_works/core/widgets/novel_cover_image.dart';
import 'package:slime_works/core/widgets/novel_text_cover.dart';
import 'package:slime_works/core/widgets/expandable_card_route.dart';
import 'package:slime_works/pages/collection/library/components/library_book_card.dart';
import 'package:slime_works/pages/collection/library/components/library_book_detail_sections.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

/// 下载完成图标：下载箭头 + 勾，顶栏仅用单个图标表达已缓存状态。
const _downloadDoneIcon = StrokeIcon(
  name: 'detail-download-done',
  paths: [
    StrokePath('M4 17v2a2 2 0 0 0 2 2h8'),
    StrokePath('M7 11l4 4l4 -4'),
    StrokePath('M11 4l0 9'),
    StrokePath('M15 17l2 2l4 -4'),
  ],
);

/// 打书籍详情页。
void openLibraryBookDetail(BuildContext context, NovelMetadata novel) {
  ExpandableCardOrigin.bind(novel.id);
  CollectionLibraryBookDetailRoute($extra: novel).push<void>(context);
}

/// 书籍详情页：高斯模糊封面背景 + 磨砂信息卡片，展示阅读统计、元数据与章节目录。
class LibraryBookDetailScreen extends StatefulWidget {
  const LibraryBookDetailScreen({super.key, required this.novel});

  final NovelMetadata novel;

  @override
  State<LibraryBookDetailScreen> createState() => _LibraryBookDetailScreenState();
}

class _LibraryBookDetailScreenState extends State<LibraryBookDetailScreen> {
  NovelDetailsData? _details;
  String? _error;
  bool _loading = true;
  NovelMetadata? _cachedNovel;
  bool _cacheUnusable = false;

  NovelDetailsService get _detailsService => GetIt.I.isRegistered<NovelDetailsService>()
      ? GetIt.I<NovelDetailsService>()
      : NovelDetailsService();

  NovelReadingStatsService? get _statsService =>
      GetIt.I.isRegistered<NovelReadingStatsService>() ? GetIt.I<NovelReadingStatsService>() : null;

  @override
  void initState() {
    super.initState();
    unawaited(bookCacheService.ensureLoaded());
    _load();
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

  /// 顶栏下载按钮：未下载 / 下载中 / 已下载三态与缓存服务同步。
  Widget _buildDownloadAction(BuildContext context, NovelMetadata novel) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final service = bookCacheService;
    return Obx(() {
      final task = service.taskOf(novel.id);
      if (task != null) {
        final progress = task.progress;
        final label = progress == null ? '下载中…' : '下载中 ${(progress * 100).round()}%';
        return Tooltip(
          message: label,
          child: Container(
            key: const ValueKey('detail-download'),
            padding: EdgeInsets.all(m.kSpace10),
            decoration: BoxDecoration(
              color: s.surface.withValues(alpha: s.isDark ? 0.42 : 0.74),
              shape: BoxShape.circle,
            ),
            child: SizedBox(
              width: m.kSpace18,
              height: m.kSpace18,
              child: CircularProgressIndicator(
                strokeWidth: m.strokeRegular,
                color: s.accent,
              ),
            ),
          ),
        );
      }
      if (service.isCached(novel.id)) {
        return LibraryDetailGlassIconButton(
          key: const ValueKey('detail-download'),
          icon: _downloadDoneIcon,
          iconColor: s.accent,
          tooltip: '已下载，点击释放缓存',
          onTap: () => _releaseCachedNovel(novel),
        );
      }
      return LibraryDetailGlassIconButton(
        key: const ValueKey('detail-download'),
        icon: StrokeIcons.download,
        tooltip: '下载并缓存书籍',
        onTap: () => _cacheNovel(novel),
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
    // 优先使用书库实时元数据：旧的缓存元数据封面可能指向已删除的缓存文件，
    // 直接拿它重下会让新缓存继续缺封面。
    final live = Get.isRegistered<NovelLibraryViewModel>()
        ? Get.find<NovelLibraryViewModel>().novelById(widget.novel.id)
        : null;
    final source =
        live ?? cache.cachedBooks[widget.novel.id]?.novel ?? widget.novel;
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

  NovelLibraryViewModel get _libraryViewModel => Get.isRegistered<NovelLibraryViewModel>()
      ? Get.find<NovelLibraryViewModel>()
      : Get.put(NovelLibraryViewModel());

  /// 已缓存书籍优先本地缓存元数据，其余以书库 VM 实时元数据为准。
  NovelMetadata get _liveNovel {
    final cached = _cachedNovel;
    if (cached != null) return cached;
    if (!Get.isRegistered<NovelLibraryViewModel>()) return widget.novel;
    return Get.find<NovelLibraryViewModel>().novelById(widget.novel.id) ?? widget.novel;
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
  bool _hasRead(NovelMetadata novel) => novel.progress > 0 || novel.lastReadAt != null;

  int _resumeChapterIndex(NovelMetadata novel) {
    final chapters = _details?.chapters ?? const <NovelChapterSummary>[];
    if (chapters.isEmpty) return 0;
    final progress = novel.progress.clamp(0.0, 1.0);
    if (progress <= 0) return 0;
    return (progress * chapters.length).floor().clamp(0, chapters.length - 1);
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
      padding: EdgeInsets.symmetric(horizontal: m.kSpace10, vertical: m.kSpace6),
      decoration: BoxDecoration(
        color: s.surface.withValues(alpha: s.isDark ? 0.42 : 0.74),
        borderRadius: m.radiusPill,
        border: Border.all(color: s.glassBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DrawIcon(StrokeIcons.favorite, size: m.kSpace14, color: const Color(0xFFFF7A9A)),
          SizedBox(width: m.kSpace4),
          Text(
            '已收藏',
            style: AppTextStyles.role(context, fontSize: m.fontSize12, color: s.textPrimary),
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
      actions: <Widget>[
        ?badge,
        SizedBox(width: AppTheme.metrics.kSpace8),
        _buildDownloadAction(context, novel),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final novel = _liveNovel;
    final cover = _coverImage(novel);
    final localChrome = useLocalScreenChrome();
    final s = AppSemantic.of(context);

    // 全局背景图仍供侧栏/顶栏共用；正文内再铺封面模糊层，保证详情页
    // 在全局底色较实或封面未命中时也能看到原本的封面 + 高斯模糊 + 主题色渐变。
    final backdrop = s.canvas;
    return ScreenChrome(
      data: _buildChromeData(context, novel),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (cover != null)
                    ImageFiltered(
                      imageFilter: ui.ImageFilter.blur(sigmaX: 46, sigmaY: 46),
                      child: Transform.scale(scale: 1.22, child: cover),
                    ),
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
                ],
              ),
            ),
            Stack(
              children: [
                ShaderMask(
                  shaderCallback: (bounds) => LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.white, Colors.white, Colors.transparent],
                    stops: const [0.02, 0.1, 0.91, 0.99],
                  ).createShader(bounds),
                  blendMode: BlendMode.dstIn,
                  child: _buildContent(context, novel),
                ),
                if (localChrome)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: SafeArea(child: _buildTopBar(context, novel)),
                  ),
              ],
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
      padding: EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace8),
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
          SizedBox(width: m.kSpace8),
          _buildDownloadAction(context, novel),
        ],
      ),
    );
  }

  Widget _buildContent(BuildContext context, NovelMetadata novel) {
    final m = AppTheme.metrics;
    final semantic = AppSemantic.of(context);
    if (_loading) {
      // 首次打开时详情数据（统计/章节）还在加载：封面、标题、作者只依赖
      // 点击传入的 metadata，先渲染 hero 卡让页面立即有内容，数据区用
      // 一枚轻量 spinner 占位。整页转圈会让"背景有了但中间在 loading"。
      return LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 900;
          final horizontalPadding = isWide ? scaleW(40) : m.kSpace16;
          final contentWidth =
              (constraints.maxWidth - horizontalPadding * 2)
                  .clamp(0.0, 1120.0)
                  .toDouble();
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              horizontalPadding,
              m.kSpace64,
              horizontalPadding,
              m.kSpace40,
            ),
            child: SafeArea(
              child: Center(
                child: SizedBox(
                  width: contentWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildHeroCard(
                        context,
                        null,
                        novel: novel,
                        isWide: isWide,
                        availableWidth: contentWidth,
                      ),
                      SizedBox(height: m.kSpace24),
                      Center(
                        child: SizedBox(
                          width: m.kSpace20,
                          height: m.kSpace20,
                          child: CircularProgressIndicator(
                            strokeWidth: m.strokeRegular,
                            color: semantic.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: EdgeInsets.only(left: m.pageHorizontalPadding, right: m.pageHorizontalPadding),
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
                    AnimatedButton(
                      key: const ValueKey('detail-redownload'),
                      onTap: _redownloadCachedNovel,
                      label: '重新下载',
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
          controller: ExpandablePullScope.maybeControllerOf(context),
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            m.kSpace64,
            horizontalPadding,
            m.kSpace40,
          ),
          child: SafeArea(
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
                    buildLibraryBookDetailInfoCard(context, novel: novel, details: details),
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
          ),
        );
      },
    );
  }

  Widget _buildHeroCard(
    BuildContext context,
    NovelDetailsData? details, {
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
        : (availableWidth * 0.42).clamp(scaleW(104), scaleW(168)).toDouble();
    final coverCard = Container(
      width: coverWidth,
      decoration: BoxDecoration(
        borderRadius: m.radius16,
        boxShadow: [BoxShadow(color: s.shadowKey, blurRadius: 26, offset: const Offset(0, 14))],
      ),
      child: ClipRRect(
        borderRadius: m.radius16,
        child: AspectRatio(
          aspectRatio: 2 / 3,
          child: cover ?? NovelTextCover(title: novel.title, fontSize: scaleS(42)),
        ),
      ),
    );
    final info = Column(
      crossAxisAlignment: isWide ? CrossAxisAlignment.start : CrossAxisAlignment.center,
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
              style: AppTextStyles.role(context, fontSize: m.fontSize14, color: s.textSecondary),
            ),
            LibraryDetailChipLabel(text: novel.format.name.toUpperCase()),
            Obx(() {
              _effectiveReadingSeconds(details);
              return LibraryDetailChipLabel(
                text: readingStatusLabel(novel.progress),
                color: novel.progress >= 0.98 ? s.success.color : s.accentText,
              );
            }),
            if (novel.tags.isNotEmpty)
              for (final tag in novel.tags.take(4)) LibraryDetailChipLabel(text: tag),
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
                onPressed: () => _openReader(chapterIndex: _resumeChapterIndex(novel)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: s.textPrimary,
                  side: BorderSide(color: s.borderStrong),
                  padding: EdgeInsets.symmetric(horizontal: m.kSpace16, vertical: m.kSpace12),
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
              AnimatedButton(
                key: const ValueKey('detail-start-reading'),
                onTap: () => _openReader(chapterIndex: 0),
                padding: EdgeInsets.symmetric(horizontal: m.kSpace18, vertical: m.kSpace12),
                icon: StrokeIcons.menuBook,
                iconSize: m.kSpace18,
                label: '开始阅读',
              ),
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
    // 详情页使用 480 档位缩略图（与列表 240 档位分开缓存），回退源封面由组件内部处理。
    // 首次打开时 480 档多半还没生成、会回退原图全尺寸解码，封面和模糊背景
    // 都要空等数秒——先用列表档（来源卡片刚展示过、已解码缓存）垫底秒出，
    // 真实档位首帧到达后交叉淡入替换。
    return NovelCoverImage(
      novel: novel,
      coverWidth: kNovelCoverDetailWidth,
      handoffWidth: kNovelCoverListWidth,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      fallbackBuilder: (context) => NovelTextCover(title: novel.title, fontSize: scaleS(42)),
    );
  }
}
