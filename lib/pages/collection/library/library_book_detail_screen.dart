import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/widgets/novel_text_cover.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/pages/collection/library/components/library_book_card.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

/// 打书籍详情页。
void openLibraryBookDetail(BuildContext context, NovelMetadata novel) {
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
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final details = await _detailsService.fetch(widget.novel);
      if (!mounted) return;
      setState(() {
        _details = details;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  NovelLibraryViewModel get _libraryViewModel =>
      Get.isRegistered<NovelLibraryViewModel>()
      ? Get.find<NovelLibraryViewModel>()
      : Get.put(NovelLibraryViewModel());

  Future<void> _openReader({int? chapterIndex}) async {
    await openLibraryNovel(
      context,
      _libraryViewModel,
      widget.novel,
      initialChapterIndex: chapterIndex,
    );
    if (!mounted) return;
    await _load();
  }

  int _resumeChapterIndex() {
    final chapters = _details?.chapters ?? const <NovelChapterSummary>[];
    if (chapters.isEmpty) return 0;
    final progress = widget.novel.progress.clamp(0.0, 1.0);
    if (progress <= 0) return 0;
    return (progress * chapters.length)
        .floor()
        .clamp(0, chapters.length - 1);
  }

  String _resumeChapterLabel() {
    final chapters = _details?.chapters ?? const <NovelChapterSummary>[];
    if (chapters.isEmpty) return '阅读';
    final index = _resumeChapterIndex();
    final title = chapters[index].title.trim();
    return '阅读 ${title.isEmpty ? '第${index + 1}章' : title}';
  }

  int _effectiveReadingSeconds(NovelDetailsData? details) {
    final persisted = details?.readingSeconds ?? 0;
    final cached = _statsService?.secondsOf(widget.novel.id) ?? 0;
    return persisted > cached ? persisted : cached;
  }

  @override
  Widget build(BuildContext context) {
    final cover = _coverImage(widget.novel);
    return Scaffold(
      backgroundColor: const Color(0xFF0E0F15),
      body: Stack(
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
                  Colors.black.withValues(alpha: 0.28),
                  const Color(0xFF101219).withValues(alpha: 0.82),
                  const Color(0xFF0D0F16).withValues(alpha: 0.96),
                ],
                stops: const [0, 0.52, 1],
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                _buildTopBar(context),
                Expanded(child: _buildContent(context)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace12,
        vertical: m.kSpace8,
      ),
      child: Row(
        children: [
          _GlassIconButton(
            key: const ValueKey('detail-back'),
            icon: StrokeIcons.arrowBack,
            tooltip: '返回',
            onTap: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/collection/library');
              }
            },
          ),
          SizedBox(width: m.kSpace8),
          Expanded(
            child: Text(
              '书籍详情',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize17,
                weight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
          if (widget.novel.isFavorite)
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: m.kSpace10,
                vertical: m.kSpace6,
              ),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.14),
                borderRadius: m.radiusPill,
                border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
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
                      color: Colors.white.withValues(alpha: 0.9),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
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
                color: Colors.white70,
              ),
              SizedBox(height: AppTheme.metrics.kSpace12),
              Text(
                '加载书籍详情失败\n$_error',
                textAlign: TextAlign.center,
                style: AppTextStyles.role(
                  context,
                  fontSize: AppTheme.metrics.fontSize14,
                  color: Colors.white70,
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
                  OutlinedButton(
                    onPressed: () {
                      if (context.canPop()) {
                        context.pop();
                      } else {
                        context.go('/collection/library');
                      }
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white38),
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
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            isWide ? scaleW(40) : m.kSpace16,
            m.kSpace8,
            isWide ? scaleW(40) : m.kSpace16,
            m.kSpace40,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildHeroCard(context, details, isWide: isWide),
                  SizedBox(height: m.kSpace16),
                  _buildStatsGrid(context, details, constraints.maxWidth),
                  SizedBox(height: m.kSpace16),
                  _buildInfoCard(context, details),
                  if (details.epub != null && !details.epub!.isEmpty) ...[
                    SizedBox(height: m.kSpace16),
                    _buildEpubCard(context, details.epub!),
                  ],
                  SizedBox(height: m.kSpace16),
                  _buildChaptersCard(context, details),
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
    required bool isWide,
  }) {
    final m = AppTheme.metrics;
    final novel = widget.novel;
    final author = (novel.author ?? '').trim();
    final cover = _coverImage(novel);
    final coverWidth = isWide ? scaleW(220) : scaleW(144);
    final coverCard = Container(
      width: coverWidth,
      decoration: BoxDecoration(
        borderRadius: m.radius16,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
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
            color: Colors.white,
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
                color: Colors.white.withValues(alpha: 0.8),
              ),
            ),
            _ChipLabel(text: novel.format.name.toUpperCase()),
            Obx(() {
              _effectiveReadingSeconds(details);
              return _ChipLabel(
                text: readingStatusLabel(novel.progress),
                color: novel.progress >= 0.98
                    ? const Color(0xFF58D6A0)
                    : const Color(0xFFB79CFF),
              );
            }),
            if (novel.tags.isNotEmpty)
              for (final tag in novel.tags.take(4)) _ChipLabel(text: tag),
          ],
        ),
        SizedBox(height: m.kSpace16),
        Wrap(
          alignment: isWide ? WrapAlignment.start : WrapAlignment.center,
          spacing: m.kSpace12,
          runSpacing: m.kSpace8,
          children: [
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
            OutlinedButton.icon(
              key: const ValueKey('detail-resume-reading'),
              onPressed: () =>
                  _openReader(chapterIndex: _resumeChapterIndex()),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: BorderSide(color: Colors.white.withValues(alpha: 0.32)),
                padding: EdgeInsets.symmetric(
                  horizontal: m.kSpace16,
                  vertical: m.kSpace12,
                ),
              ),
              icon: DrawIcon(StrokeIcons.book, size: m.kSpace18),
              label: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: scaleW(220)),
                child: Text(
                  _resumeChapterLabel(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      ],
    );
    return _FrostedPanel(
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
              children: [
                coverCard,
                SizedBox(height: m.kSpace16),
                info,
              ],
            ),
    );
  }

  Widget _buildStatsGrid(
    BuildContext context,
    NovelDetailsData details,
    double maxWidth,
  ) {
    final m = AppTheme.metrics;
    final columns = maxWidth >= 900
        ? 4
        : maxWidth >= 560
        ? 3
        : 2;
    final spacing = m.kSpace12;
    final itemWidth = (maxWidth - spacing * (columns - 1)) / columns;
    final stats = <({String label, Widget value, StrokeIcon icon})>[
      (
        label: '阅读时长',
        icon: StrokeIcons.schedule,
        value: Obx(
          () => Text(
            formatReadingDuration(_effectiveReadingSeconds(details)),
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize18,
              weight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
        ),
      ),
      (
        label: '阅读状态',
        icon: StrokeIcons.autoStories,
        value: Text(
          readingStatusLabel(widget.novel.progress),
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize18,
            weight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
      (
        label: '字数',
        icon: StrokeIcons.list,
        value: Text(
          _formatWordCount(details.wordCount),
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize18,
            weight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
      (
        label: '章节数',
        icon: StrokeIcons.menuBook,
        value: Text(
          '${details.chapterCount} 章',
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize18,
            weight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
      (
        label: '文件大小',
        icon: StrokeIcons.insertDriveFile,
        value: Text(
          _formatBytes(widget.novel.fileSize),
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize18,
            weight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
      (
        label: '阅读进度',
        icon: StrokeIcons.bookmark,
        value: Text(
          '${(widget.novel.progress.clamp(0.0, 1.0) * 100).toStringAsFixed(0)}%',
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize18,
            weight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
    ];
    return Wrap(
      spacing: spacing,
      runSpacing: spacing,
      children: [
        for (final stat in stats)
          SizedBox(
            width: itemWidth,
            child: _FrostedPanel(
              padding: EdgeInsets.all(m.kSpace14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      DrawIcon(
                        stat.icon,
                        size: m.kSpace16,
                        color: Colors.white.withValues(alpha: 0.58),
                      ),
                      SizedBox(width: m.kSpace6),
                      Text(
                        stat.label,
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize12,
                          color: Colors.white.withValues(alpha: 0.62),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: m.kSpace8),
                  stat.value,
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildInfoCard(BuildContext context, NovelDetailsData details) {
    final m = AppTheme.metrics;
    final novel = widget.novel;
    final rows = <(String, String)>[
      ('作者', (novel.author ?? '').trim().isEmpty ? '未知' : novel.author!.trim()),
      ('格式', novel.format.name.toUpperCase()),
      ('文件大小', _formatBytes(novel.fileSize)),
      ('字数', _formatWordCount(details.wordCount)),
      ('章节', '${details.chapterCount} 章'),
      ('文件路径', novel.filePath),
      ('添加时间', _formatDate(novel.addedAt.toInt())),
      if (novel.lastReadAt != null)
        ('最后阅读', _formatDate(novel.lastReadAt!.toInt())),
      if (novel.tags.isNotEmpty) ('标签', novel.tags.join(' · ')),
      if ((novel.notes ?? '').trim().isNotEmpty)
        ('笔记', novel.notes!.trim()),
    ];
    return _FrostedPanel(
      padding: EdgeInsets.all(m.kSpace18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionTitle(title: '书籍信息', icon: StrokeIcons.infoOutline),
          SizedBox(height: m.kSpace12),
          for (var i = 0; i < rows.length; i++)
            Padding(
              padding: EdgeInsets.symmetric(vertical: m.kSpace6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: scaleW(76),
                    child: Text(
                      rows[i].$1,
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize13,
                        color: Colors.white.withValues(alpha: 0.56),
                      ),
                    ),
                  ),
                  Expanded(
                    child: SelectableText(
                      rows[i].$2,
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize13,
                        color: Colors.white.withValues(alpha: 0.9),
                        height: 1.45,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEpubCard(BuildContext context, NovelEpubExtras epub) {
    final m = AppTheme.metrics;
    final rows = <(String, String)>[
      if (epub.publisher != null) ('出版社', epub.publisher!),
      if (epub.language != null) ('语言', epub.language!),
      if (epub.publishedDate != null) ('出版日期', epub.publishedDate!),
      if (epub.series != null) ('系列', epub.series!),
      if (epub.identifier != null) ('标识 / ISBN', epub.identifier!),
      if (epub.subjects.isNotEmpty) ('主题', epub.subjects.join(' · ')),
    ];
    return _FrostedPanel(
      padding: EdgeInsets.all(m.kSpace18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionTitle(title: '出版信息', icon: StrokeIcons.menuBook),
          SizedBox(height: m.kSpace12),
          for (final row in rows)
            Padding(
              padding: EdgeInsets.symmetric(vertical: m.kSpace6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: scaleW(86),
                    child: Text(
                      row.$1,
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize13,
                        color: Colors.white.withValues(alpha: 0.56),
                      ),
                    ),
                  ),
                  Expanded(
                    child: SelectableText(
                      row.$2,
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize13,
                        color: Colors.white.withValues(alpha: 0.9),
                        height: 1.45,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (epub.description != null) ...[
            SizedBox(height: m.kSpace10),
            Text(
              '内容简介',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize13,
                weight: FontWeight.w600,
                color: Colors.white.withValues(alpha: 0.78),
              ),
            ),
            SizedBox(height: m.kSpace6),
            PrivateText(
              epub.description!,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize13,
                color: Colors.white.withValues(alpha: 0.86),
                height: 1.6,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildChaptersCard(BuildContext context, NovelDetailsData details) {
    final m = AppTheme.metrics;
    final chapters = details.chapters;
    final currentIndex = _resumeChapterIndex();
    return _FrostedPanel(
      padding: EdgeInsets.all(m.kSpace18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionTitle(
            title: '章节目录',
            trailing: '共 ${details.chapterCount} 章',
            icon: StrokeIcons.menuBook,
          ),
          SizedBox(height: m.kSpace12),
          if (chapters.isEmpty)
            Text(
              '暂未解析到章节信息',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize13,
                color: Colors.white.withValues(alpha: 0.62),
              ),
            )
          else
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: scaleH(320)),
              child: ListView.separated(
                key: const ValueKey('detail-chapter-list'),
                shrinkWrap: true,
                physics: const BouncingScrollPhysics(),
                itemCount: chapters.length,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  color: Colors.white.withValues(alpha: 0.08),
                ),
                itemBuilder: (context, index) {
                  final chapter = chapters[index];
                  final isCurrent = chapter.index == currentIndex;
                  return InkWell(
                    borderRadius: m.radius8,
                    onTap: () => _openReader(chapterIndex: chapter.index),
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: m.kSpace6,
                        vertical: m.kSpace10,
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: scaleW(34),
                            child: Text(
                              '${chapter.index + 1}',
                              style: AppTextStyles.role(
                                context,
                                fontSize: m.fontSize12,
                                color: isCurrent
                                    ? const Color(0xFFB79CFF)
                                    : Colors.white.withValues(alpha: 0.4),
                                weight: isCurrent
                                    ? FontWeight.w700
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                          Expanded(
                            child: PrivateText(
                              chapter.title.trim().isEmpty
                                  ? '第 ${chapter.index + 1} 章'
                                  : chapter.title.trim(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.role(
                                context,
                                fontSize: m.fontSize13,
                                color: isCurrent
                                    ? const Color(0xFFCDBBFF)
                                    : Colors.white.withValues(alpha: 0.86),
                                weight: isCurrent
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                          if (isCurrent)
                            Padding(
                              padding: EdgeInsets.only(left: m.kSpace6),
                              child: DrawIcon(
                                StrokeIcons.bookmark,
                                size: m.kSpace14,
                                color: const Color(0xFFB79CFF),
                              ),
                            ),
                          DrawIcon(
                            StrokeIcons.chevronRight,
                            size: m.kSpace16,
                            color: Colors.white.withValues(alpha: 0.32),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          if (details.chapterCount > chapters.length) ...[
            SizedBox(height: m.kSpace8),
            Text(
              '仅展示前 ${chapters.length} 章，阅读器内可查看全部章节',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: Colors.white.withValues(alpha: 0.5),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget? _coverImage(NovelMetadata novel) {
    final raw = (novel.coverPath ?? '').trim();
    if (raw.isEmpty) return null;
    Widget fallback(BuildContext context, Object error, StackTrace? stack) =>
        NovelTextCover(title: novel.title, fontSize: 42);
    if (raw.startsWith('data:image')) {
      try {
        final comma = raw.indexOf(',');
        if (comma > 0) {
          final bytes = base64Decode(raw.substring(comma + 1));
          return Image.memory(
            bytes,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: fallback,
          );
        }
      } catch (_) {
        return null;
      }
    }
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      return Image.network(
        raw,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: fallback,
      );
    }
    final file = File(raw);
    if (!file.existsSync()) return null;
    return Image.file(
      file,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: fallback,
    );
  }

  String _formatWordCount(int count) {
    if (count <= 0) return '未统计';
    if (count >= 10000) return '${(count / 10000).toStringAsFixed(1)} 万字';
    return '$count 字';
  }

  String _formatBytes(BigInt bytes) {
    final value = bytes.toDouble();
    if (value <= 0) return '未知';
    if (value < 1024) return '${value.toInt()} B';
    if (value < 1024 * 1024) return '${(value / 1024).toStringAsFixed(1)} KB';
    return '${(value / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  String _formatDate(int millis) {
    final time = DateTime.fromMillisecondsSinceEpoch(millis);
    String two(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
  }
}

class _FrostedPanel extends StatelessWidget {
  const _FrostedPanel({required this.child, required this.padding});

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return ClipRRect(
      borderRadius: m.radius20,
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.075),
            borderRadius: m.radius20,
            border: Border.all(color: Colors.white.withValues(alpha: 0.13)),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _GlassIconButton extends StatelessWidget {
  const _GlassIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    required this.tooltip,
  });

  final StrokeIcon icon;
  final VoidCallback onTap;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white.withValues(alpha: 0.1),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.all(m.kSpace10),
            child: DrawIcon(icon, size: m.kSpace18, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

class _ChipLabel extends StatelessWidget {
  const _ChipLabel({required this.text, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final tint = color ?? Colors.white;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: m.kSpace10, vertical: m.kSpace4),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: color == null ? 0.12 : 0.18),
        borderRadius: m.radiusPill,
        border: Border.all(color: tint.withValues(alpha: 0.22)),
      ),
      child: Text(
        text,
        style: AppTextStyles.role(
          context,
          fontSize: m.fontSize11,
          weight: FontWeight.w600,
          color: tint.withValues(alpha: 0.92),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    required this.title,
    required this.icon,
    this.trailing,
  });

  final String title;
  final StrokeIcon icon;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Row(
      children: [
        DrawIcon(icon, size: m.kSpace18, color: const Color(0xFFB79CFF)),
        SizedBox(width: m.kSpace8),
        Expanded(
          child: Text(
            title,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize15,
              weight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ),
        if (trailing != null)
          Text(
            trailing!,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              color: Colors.white.withValues(alpha: 0.52),
            ),
          ),
      ],
    );
  }
}
