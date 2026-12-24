import 'package:get/get.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/utils/format.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';

/// 详情页半透明磨砂面板。
class LibraryDetailFrostedPanel extends StatelessWidget {
  const LibraryDetailFrostedPanel({
    super.key,
    required this.child,
    required this.padding,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    // 背景本身已是高斯模糊封面，面板再叠 BackdropFilter 会在详情页形成
    // 多个全宽模糊层；改用半透明表面色即可保持磨砂观感并显著降低绘制开销。
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        // 面板底色跟随主题表面色，避免亮色主题仍是固定深色玻璃。
        color: s.surface.withValues(alpha: s.isDark ? 0.42 : 0.74),
        borderRadius: m.radius20,
        border: Border.all(color: s.glassBorder),
      ),
      child: child,
    );
  }
}

/// 详情页顶栏磨砂圆形图标按钮。
class LibraryDetailGlassIconButton extends StatelessWidget {
  const LibraryDetailGlassIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    required this.tooltip,
    this.iconColor,
  });

  final StrokeIcon icon;
  final VoidCallback onTap;
  final String tooltip;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: s.surface.withValues(alpha: s.isDark ? 0.42 : 0.74),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.all(m.kSpace10),
            child: DrawIcon(
              icon,
              size: m.kSpace18,
              color: iconColor ?? s.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

/// 详情页标签胶囊。
class LibraryDetailChipLabel extends StatelessWidget {
  const LibraryDetailChipLabel({super.key, required this.text, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final tint = color ?? AppSemantic.of(context).textPrimary;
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
    final s = AppSemantic.of(context);
    return Row(
      children: [
        DrawIcon(icon, size: m.kSpace18, color: s.accent),
        SizedBox(width: m.kSpace8),
        Expanded(
          child: Text(
            title,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize15,
              weight: FontWeight.w600,
              color: s.textPrimary,
            ),
          ),
        ),
        if (trailing != null)
          Text(
            trailing!,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              color: s.textSecondary,
            ),
          ),
      ],
    );
  }
}

/// 统计卡片网格。
Widget buildLibraryBookDetailStatsGrid(
  BuildContext context, {
  required NovelMetadata novel,
  required NovelDetailsData details,
  required double maxWidth,
  required int Function() readingSeconds,
}) {
  final m = AppTheme.metrics;
  final s = AppSemantic.of(context);
  final safeWidth = maxWidth > 0 ? maxWidth : 0.0;
  final columns = safeWidth >= 900
      ? 4
      : safeWidth >= 560
      ? 3
      : 2;
  final spacing = m.kSpace12;
  final itemWidth = ((safeWidth - spacing * (columns - 1)) / columns)
      .clamp(0.0, double.infinity)
      .toDouble();
  final valueStyle = AppTextStyles.role(
    context,
    fontSize: m.fontSize18,
    weight: FontWeight.w700,
    color: s.textPrimary,
  );
  final stats = <({String label, Widget value, StrokeIcon icon})>[
    (
      label: '阅读时长',
      icon: StrokeIcons.schedule,
      value: Obx(
        () => Text(formatReadingDuration(readingSeconds()), style: valueStyle),
      ),
    ),
    (
      label: '阅读状态',
      icon: StrokeIcons.autoStories,
      value: Text(readingStatusLabel(novel.progress), style: valueStyle),
    ),
    (
      label: '字数',
      icon: StrokeIcons.list,
      value: Text(formatLibraryWordCount(details.wordCount), style: valueStyle),
    ),
    (
      label: '章节数',
      icon: StrokeIcons.menuBook,
      value: Text('${details.chapterCount} 章', style: valueStyle),
    ),
    (
      label: '文件大小',
      icon: StrokeIcons.insertDriveFile,
      value: Text(formatLibraryBytes(novel.fileSize), style: valueStyle),
    ),
    (
      label: '阅读进度',
      icon: StrokeIcons.bookmark,
      value: Text(
        '${(novel.progress.clamp(0.0, 1.0) * 100).toStringAsFixed(0)}%',
        style: valueStyle,
      ),
    ),
  ];
  return Wrap(
    spacing: spacing,
    runSpacing: spacing,
    children: [
      for (final stat in stats)
        SizedBox(
          key: ValueKey('detail-stat-${stat.label}'),
          width: itemWidth,
          child: LibraryDetailFrostedPanel(
            padding: EdgeInsets.all(m.kSpace14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    DrawIcon(
                      stat.icon,
                      size: m.kSpace16,
                      color: s.textSecondary,
                    ),
                    SizedBox(width: m.kSpace6),
                    Text(
                      stat.label,
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        color: s.textSecondary,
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

/// 书籍基本信息卡片。
Widget buildLibraryBookDetailInfoCard(
  BuildContext context, {
  required NovelMetadata novel,
  required NovelDetailsData details,
}) {
  final m = AppTheme.metrics;
  final s = AppSemantic.of(context);
  final rows = <(String, String)>[
    ('作者', (novel.author ?? '').trim().isEmpty ? '未知' : novel.author!.trim()),
    ('格式', novel.format.name.toUpperCase()),
    ('文件大小', formatLibraryBytes(novel.fileSize)),
    ('字数', formatLibraryWordCount(details.wordCount)),
    ('章节', '${details.chapterCount} 章'),
    ('文件路径', novel.filePath),
    ('添加时间', formatLibraryDate(novel.addedAt.toInt())),
    if (novel.lastReadAt != null)
      (
        '最后阅读',
        formatLibraryDate(libraryEpochMillis(novel.lastReadAt!.toInt())),
      ),
    if (novel.tags.isNotEmpty) ('标签', novel.tags.join(' · ')),
    if ((novel.notes ?? '').trim().isNotEmpty) ('笔记', novel.notes!.trim()),
  ];
  return LibraryDetailFrostedPanel(
    padding: EdgeInsets.all(m.kSpace18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionTitle(title: '书籍信息', icon: StrokeIcons.infoOutline),
        SizedBox(height: m.kSpace12),
        for (final row in rows)
          Padding(
            padding: EdgeInsets.symmetric(vertical: m.kSpace6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: scaleW(76),
                  child: Text(
                    row.$1,
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize13,
                      color: s.textSecondary,
                    ),
                  ),
                ),
                Expanded(
                  child: SelectableText(
                    row.$2,
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize13,
                      color: s.textPrimary,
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

/// EPUB 出版信息卡片。
Widget buildLibraryBookDetailEpubCard(
  BuildContext context,
  NovelEpubExtras epub,
) {
  final m = AppTheme.metrics;
  final s = AppSemantic.of(context);
  final rows = <(String, String)>[
    if (epub.publisher != null) ('出版社', epub.publisher!),
    if (epub.language != null) ('语言', epub.language!),
    if (epub.publishedDate != null) ('出版日期', epub.publishedDate!),
    if (epub.series != null) ('系列', epub.series!),
    if (epub.identifier != null) ('标识 / ISBN', epub.identifier!),
    if (epub.subjects.isNotEmpty) ('主题', epub.subjects.join(' · ')),
  ];
  return LibraryDetailFrostedPanel(
    padding: EdgeInsets.all(m.kSpace18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionTitle(title: '出版信息', icon: StrokeIcons.menuBook),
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
                      color: s.textSecondary,
                    ),
                  ),
                ),
                Expanded(
                  child: _buildEpubValue(
                    context,
                    row.$2,
                    AppTextStyles.role(
                      context,
                      fontSize: m.fontSize13,
                      color: s.textPrimary,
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
              color: s.textPrimary,
            ),
          ),
          SizedBox(height: m.kSpace6),
          if (_urlPattern.hasMatch(epub.description!))
            _LinkifiedText(
              epub.description!,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize13,
                color: s.textSecondary,
                height: 1.6,
              ),
            )
          else
            PrivateText(
              epub.description!,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize13,
                color: s.textSecondary,
                height: 1.6,
              ),
            ),
        ],
      ],
    ),
  );
}

final RegExp _urlPattern = RegExp(r'https?://[^\s<>"“”\u3000]+');

Widget _buildEpubValue(BuildContext context, String value, TextStyle style) {
  return _urlPattern.hasMatch(value)
      ? _LinkifiedText(value, style: style)
      : SelectableText(value, style: style);
}

/// 出版信息中的网址可点击并用系统浏览器打开；普通文本仍保持普通展示。
class _LinkifiedText extends StatefulWidget {
  const _LinkifiedText(this.text, {required this.style});

  final String text;
  final TextStyle style;

  @override
  State<_LinkifiedText> createState() => _LinkifiedTextState();
}

class _LinkifiedTextState extends State<_LinkifiedText> {
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  static const _trailingPunctuation = '.,;:!?)]}，。；：！？）】》';

  void _clearRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return;
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened) {
      AppFeedback.error('无法打开链接：$url');
    }
  }

  List<InlineSpan> _buildSpans(BuildContext context) {
    final s = AppSemantic.of(context);
    final linkStyle = widget.style.copyWith(
      color: s.accent,
      decoration: TextDecoration.underline,
      decorationColor: s.accent,
    );
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _urlPattern.allMatches(widget.text)) {
      var url = match.group(0)!;
      while (url.isNotEmpty && _trailingPunctuation.contains(url[url.length - 1])) {
        url = url.substring(0, url.length - 1);
      }
      if (url.isEmpty) continue;
      if (match.start > cursor) {
        spans.add(TextSpan(text: widget.text.substring(cursor, match.start)));
      }
      final recognizer = TapGestureRecognizer()..onTap = () => _openUrl(url);
      _recognizers.add(recognizer);
      spans.add(TextSpan(text: url, style: linkStyle, recognizer: recognizer));
      cursor = match.start + url.length;
    }
    if (cursor < widget.text.length) {
      spans.add(TextSpan(text: widget.text.substring(cursor)));
    }
    return spans;
  }

  @override
  void didUpdateWidget(covariant _LinkifiedText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) _clearRecognizers();
  }

  @override
  void dispose() {
    _clearRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(style: widget.style, children: _buildSpans(context)),
    );
  }
}

/// 章节目录卡片。
Widget buildLibraryBookDetailChaptersCard(
  BuildContext context, {
  required NovelDetailsData details,
  required int currentChapterIndex,
  required ValueChanged<int> onChapterTap,
}) {
  final m = AppTheme.metrics;
  final s = AppSemantic.of(context);
  final chapters = details.chapters;
  return LibraryDetailFrostedPanel(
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
              color: s.textSecondary,
            ),
          )
        else
          Builder(
            builder: (context) {
              // 固定高度 + 懒加载列表：避免长篇小说用 shrinkWrap 一次布局全部章节，
              // 详情页首帧因此卡顿（章节数可能上千）。
              final rowHeight = scaleH(40);
              final visibleRows = chapters.length.clamp(1, 8);
              final listHeight = (visibleRows * rowHeight + (visibleRows - 1))
                  .clamp(rowHeight, scaleH(320))
                  .toDouble();
              return SizedBox(
                height: listHeight,
                child: ListView.separated(
                  key: const ValueKey('detail-chapter-list'),
                  physics: const BouncingScrollPhysics(),
                  itemCount: chapters.length,
                  separatorBuilder: (_, _) => Divider(
                    height: m.strokeHairline,
                    color: s.hairline,
                  ),
                  itemBuilder: (context, index) {
                    final chapter = chapters[index];
                    final isCurrent = chapter.index == currentChapterIndex;
                    return SizedBox(
                      height: rowHeight,
                      child: InkWell(
                        borderRadius: m.radius8,
                        onTap: () => onChapterTap(chapter.index),
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: m.kSpace6,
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
                              color: isCurrent ? s.accentText : s.textTertiary,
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
                              color: isCurrent ? s.accentText : s.textPrimary,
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
                              color: s.accent,
                            ),
                          ),
                        DrawIcon(
                          StrokeIcons.chevronRight,
                          size: m.kSpace16,
                          color: s.textTertiary,
                        ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
                ),
              );
            },
          ),
        if (details.chapterCount > chapters.length) ...[
          SizedBox(height: m.kSpace8),
          Text(
            '仅展示前 ${chapters.length} 章，阅读器内可查看全部章节',
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              color: s.textSecondary,
            ),
          ),
        ],
      ],
    ),
  );
}

/// 详情页字数格式化。
String formatLibraryWordCount(int count) {
  if (count <= 0) return '未统计';
  if (count >= 10000) return '${(count / 10000).toStringAsFixed(1)} 万字';
  return '$count 字';
}

/// 详情页文件大小格式化。
String formatLibraryBytes(BigInt bytes) {
  final value = bytes.toDouble();
  if (value <= 0) return '未知';
  if (value < 1024) return '${value.toInt()} B';
  if (value < 1024 * 1024) return '${(value / 1024).toStringAsFixed(1)} KB';
  return '${(value / (1024 * 1024)).toStringAsFixed(2)} MB';
}

/// 详情页时间格式化。
String formatLibraryDate(int millis) {
  final time = DateTime.fromMillisecondsSinceEpoch(millis);
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}';
}
