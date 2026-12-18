import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/novel_text_cover.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/pages/collection/library/library_book_detail_screen.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

/// 书库根页签：首页 / 全部书籍。
class LibraryRootTabs extends StatelessWidget {
  const LibraryRootTabs({
    super.key,
    required this.index,
    required this.onChanged,
  });

  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        m.kSpace16,
        m.kSpace12,
        m.kSpace16,
        m.kSpace4,
      ),
      child: Container(
        padding: EdgeInsets.all(m.kSpace4),
        decoration: BoxDecoration(
          color: s.surfaceRaised.withValues(alpha: 0.72),
          borderRadius: m.radiusPill,
          border: Border.all(color: s.border.withValues(alpha: 0.6)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _LibraryTabButton(
              label: '首页',
              icon: StrokeIcons.home,
              selected: index == 0,
              onTap: () => onChanged(0),
            ),
            _LibraryTabButton(
              label: '全部书籍',
              icon: StrokeIcons.libraryBooks,
              selected: index == 1,
              onTap: () => onChanged(1),
            ),
          ],
        ),
      ),
    );
  }
}

class _LibraryTabButton extends StatelessWidget {
  const _LibraryTabButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final StrokeIcon icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: selected ? s.accentSolid : Colors.transparent,
        borderRadius: m.radiusPill,
        boxShadow: selected
            ? [
                BoxShadow(
                  color: s.accent.withValues(alpha: 0.26),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: InkWell(
        borderRadius: m.radiusPill,
        onTap: selected ? null : onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: m.kSpace16,
            vertical: m.kSpace8,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DrawIcon(
                icon,
                size: m.kSpace16,
                color: selected ? s.accentOn : s.textSecondary,
              ),
              SizedBox(width: m.kSpace6),
              Text(
                label,
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize14,
                  weight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? s.accentOn : s.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 书库首页：展示最近阅读与阅读时间最长的书籍。
class LibraryHomeView extends StatelessWidget {
  const LibraryHomeView({
    super.key,
    required this.viewModel,
    required this.onBrowseAll,
    required this.onRefresh,
  });

  final NovelLibraryViewModel viewModel;
  final VoidCallback onBrowseAll;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final stats = GetIt.I.isRegistered<NovelReadingStatsService>()
        ? GetIt.I<NovelReadingStatsService>()
        : null;
    return Obx(() {
      final allBooks = <NovelMetadata>[
        ...viewModel.novels,
        ...viewModel.remoteNovels,
      ];
      final recent = viewModel.readingHistory.take(8).toList(growable: false);
      int secondsFor(String id) => stats?.secondsOf(id) ?? 0;
      final mostRead = allBooks
          .where((book) => secondsFor(book.id) > 0)
          .toList(growable: false)
        ..sort(
          (a, b) => secondsFor(b.id).compareTo(secondsFor(a.id)),
        );
      final topRead = mostRead.take(8).toList(growable: false);
      final readCount = allBooks
          .where((book) => book.progress > 0)
          .length;
      var totalSeconds = 0;
      for (final book in allBooks) {
        totalSeconds += secondsFor(book.id);
      }
      final m = AppTheme.metrics;
      return AppPullRefresh(
        onRefresh: onRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          // 与网格视图共用安全区口径：避开顶栏、悬浮底栏与底部安全区。
          padding: mobileContentPadding(
            context,
            EdgeInsets.fromLTRB(
              m.kSpace16,
              m.kSpace8,
              m.kSpace16,
              m.kSpace32,
            ),
          ),
          children: [
            _HomeOverviewCard(
              totalBooks: allBooks.length,
              readBooks: readCount,
              totalDuration: formatReadingDuration(totalSeconds),
              onBrowseAll: onBrowseAll,
            ),
            SizedBox(height: m.kSpace24),
            _HomeSection(
              title: '最近阅读',
              subtitle: recent.isEmpty ? null : '继续上次停下的章节',
              icon: StrokeIcons.history,
              child: recent.isEmpty
                  ? _HomeEmptyHint(
                      icon: StrokeIcons.autoStories,
                      text: allBooks.isEmpty
                          ? '书库还是空的，先去导入几本书吧'
                          : '还没有阅读记录，打开一本书开始阅读吧',
                      actionLabel: allBooks.isEmpty ? '前往全部书籍' : null,
                      onAction: allBooks.isEmpty ? onBrowseAll : null,
                    )
                  : _HorizontalBookStrip(
                      children: [
                        for (var i = 0; i < recent.length; i++)
                          _RecentBookCard(
                            novel: recent[i],
                            rank: null,
                            onTap: () => openLibraryBookDetail(
                              context,
                              recent[i],
                            ),
                          ),
                      ],
                    ),
            ),
            SizedBox(height: m.kSpace24),
            _HomeSection(
              title: '阅读时间最长',
              subtitle: topRead.isEmpty ? null : '陪伴你最多的故事',
              icon: StrokeIcons.schedule,
              child: topRead.isEmpty
                  ? _HomeEmptyHint(
                      icon: StrokeIcons.timer,
                      text: allBooks.isEmpty
                          ? '导入书籍后这里会记录你的阅读时长'
                          : '开始阅读后，这里会按累计阅读时长为你排名',
                    )
                  : _HorizontalBookStrip(
                      children: [
                        for (var i = 0; i < topRead.length; i++)
                          _RecentBookCard(
                            novel: topRead[i],
                            rank: i + 1,
                            readingSeconds: secondsFor(topRead[i].id),
                            onTap: () => openLibraryBookDetail(
                              context,
                              topRead[i],
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      );
    });
  }
}

class _HomeOverviewCard extends StatelessWidget {
  const _HomeOverviewCard({
    required this.totalBooks,
    required this.readBooks,
    required this.totalDuration,
    required this.onBrowseAll,
  });

  final int totalBooks;
  final int readBooks;
  final String totalDuration;
  final VoidCallback onBrowseAll;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      padding: EdgeInsets.all(m.kSpace20),
      decoration: BoxDecoration(
        borderRadius: m.radius24,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            s.accent,
            Color.lerp(s.accent, const Color(0xFF7C5CFF), 0.62)!,
            Color.lerp(s.accent, const Color(0xFF2A1B4D), 0.72)!,
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: s.accent.withValues(alpha: 0.28),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned(
            right: -scaleW(26),
            top: -scaleH(34),
            child: Container(
              width: scaleW(150),
              height: scaleW(150),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
          ),
          Positioned(
            right: scaleW(42),
            bottom: -scaleH(58),
            child: Container(
              width: scaleW(110),
              height: scaleW(110),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.06),
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '我的书库',
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize22,
                            weight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        SizedBox(height: m.kSpace4),
                        Text(
                          '每一次翻页，都在积累属于你的阅读时光',
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize13,
                            color: Colors.white.withValues(alpha: 0.78),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: m.kSpace12),
                  OutlinedButton.icon(
                    key: const ValueKey('library-home-browse-all'),
                    onPressed: onBrowseAll,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.42),
                      ),
                      padding: EdgeInsets.symmetric(
                        horizontal: m.kSpace12,
                        vertical: m.kSpace8,
                      ),
                    ),
                    icon: DrawIcon(
                      StrokeIcons.libraryBooks,
                      size: m.kSpace16,
                      color: Colors.white,
                    ),
                    label: const Text('全部书籍'),
                  ),
                ],
              ),
              SizedBox(height: m.kSpace20),
              Wrap(
                spacing: m.kSpace12,
                runSpacing: m.kSpace8,
                children: [
                  _OverviewStat(label: '藏书', value: '$totalBooks 本'),
                  _OverviewStat(label: '已开始阅读', value: '$readBooks 本'),
                  _OverviewStat(label: '累计阅读', value: totalDuration),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OverviewStat extends StatelessWidget {
  const _OverviewStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace12,
        vertical: m.kSpace8,
      ),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: m.radius12,
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              color: Colors.white.withValues(alpha: 0.72),
            ),
          ),
          SizedBox(width: m.kSpace8),
          Text(
            value,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize14,
              weight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeSection extends StatelessWidget {
  const _HomeSection({
    required this.title,
    required this.icon,
    required this.child,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final StrokeIcon icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: m.kSpace32,
              height: m.kSpace32,
              decoration: BoxDecoration(
                color: s.accent.withValues(alpha: 0.12),
                borderRadius: m.radius10,
              ),
              child: Center(
                child: DrawIcon(icon, size: m.kSpace18, color: s.accent),
              ),
            ),
            SizedBox(width: m.kSpace10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize17,
                      weight: FontWeight.w600,
                      color: s.textPrimary,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        color: s.textTertiary,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        SizedBox(height: m.kSpace12),
        child,
      ],
    );
  }
}

class _HorizontalBookStrip extends StatelessWidget {
  const _HorizontalBookStrip({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: scaleH(250),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: children.length,
        separatorBuilder: (_, _) => SizedBox(width: AppTheme.metrics.kSpace12),
        itemBuilder: (context, index) => children[index],
      ),
    );
  }
}

class _RecentBookCard extends StatelessWidget {
  const _RecentBookCard({
    required this.novel,
    required this.onTap,
    this.rank,
    this.readingSeconds,
  });

  final NovelMetadata novel;
  final VoidCallback onTap;
  final int? rank;
  final int? readingSeconds;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final width = scaleW(132);
    final subtitle = rank != null
        ? formatReadingDuration(readingSeconds ?? 0)
        : (novel.lastReadAt != null
              ? _relativeTime(novel.lastReadAt!.toInt())
              : readingStatusLabel(novel.progress));
    final progress = novel.progress.clamp(0.0, 1.0);
    return SizedBox(
      width: width,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: m.radius16,
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  ClipRRect(
                    borderRadius: m.radius12,
                    child: AspectRatio(
                      aspectRatio: 2 / 3,
                      child: _HomeBookCover(novel: novel),
                    ),
                  ),
                  if (rank != null)
                    Positioned(
                      left: m.kSpace6,
                      top: m.kSpace6,
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: m.kSpace8,
                          vertical: m.kSpace2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.62),
                          borderRadius: m.radiusPill,
                        ),
                        child: Text(
                          '#$rank',
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize11,
                            weight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  if (novel.progress > 0)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: ClipRRect(
                        borderRadius: BorderRadius.vertical(
                          bottom: Radius.circular(m.kSpace12),
                        ),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 4,
                          backgroundColor: Colors.black.withValues(alpha: 0.35),
                          valueColor: AlwaysStoppedAnimation<Color>(s.accent),
                        ),
                      ),
                    ),
                ],
              ),
              SizedBox(height: m.kSpace8),
              PrivateText(
                novel.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize13,
                  weight: FontWeight.w600,
                  color: s.textPrimary,
                  height: 1.25,
                ),
              ),
              SizedBox(height: m.kSpace2),
              PrivateText(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize11,
                  color: rank != null ? s.accent : s.textTertiary,
                  weight: rank != null ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _relativeTime(int millis) {
    final time = DateTime.fromMillisecondsSinceEpoch(millis);
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return '刚刚阅读';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
    if (diff.inDays < 1) return '${diff.inHours} 小时前';
    if (diff.inDays < 30) return '${diff.inDays} 天前';
    return '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';
  }
}

class _HomeEmptyHint extends StatelessWidget {
  const _HomeEmptyHint({
    required this.icon,
    required this.text,
    this.actionLabel,
    this.onAction,
  });

  final StrokeIcon icon;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace16,
        vertical: m.kSpace24,
      ),
      decoration: BoxDecoration(
        color: s.surface,
        borderRadius: m.radius16,
        border: Border.all(color: s.border.withValues(alpha: 0.7)),
      ),
      child: Column(
        children: [
          DrawIcon(icon, size: m.kSpace24, color: s.textTertiary),
          SizedBox(height: m.kSpace8),
          Text(
            text,
            textAlign: TextAlign.center,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize13,
              color: s.textSecondary,
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            SizedBox(height: m.kSpace12),
            OutlinedButton(
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

/// 首页与详情页共用封面：支持 data URI / http(s) / 本地文件。
class LibraryHomeCover extends StatelessWidget {
  const LibraryHomeCover({super.key, required this.novel});

  final NovelMetadata novel;

  @override
  Widget build(BuildContext context) {
    return _HomeBookCover(novel: novel);
  }
}

class _HomeBookCover extends StatelessWidget {
  const _HomeBookCover({required this.novel});

  final NovelMetadata novel;

  @override
  Widget build(BuildContext context) {
    final raw = (novel.coverPath ?? '').trim();
    if (raw.isEmpty) {
      return NovelTextCover(title: novel.title, fontSize: scaleW(30));
    }
    Widget errorBuilder(BuildContext context, Object error, StackTrace? stack) {
      return NovelTextCover(title: novel.title, fontSize: scaleW(30));
    }

    if (raw.startsWith('data:image')) {
      try {
        final comma = raw.indexOf(',');
        if (comma > 0) {
          final bytes = base64Decode(raw.substring(comma + 1));
          return Image.memory(
            bytes,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: errorBuilder,
          );
        }
      } catch (_) {
        return NovelTextCover(title: novel.title, fontSize: scaleW(30));
      }
    }
    if (raw.startsWith('http://') || raw.startsWith('https://')) {
      return Image.network(
        raw,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: errorBuilder,
      );
    }
    final file = File(raw);
    if (file.existsSync()) {
      return Image.file(
        file,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: errorBuilder,
      );
    }
    return NovelTextCover(title: novel.title, fontSize: scaleW(30));
  }
}
