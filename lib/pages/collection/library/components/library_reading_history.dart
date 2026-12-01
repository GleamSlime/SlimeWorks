import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/widgets/novel_text_cover.dart';
import 'package:slime_works/src/rust/api/novel_reader.dart';

/// 书库列表顶部的「阅读历史」入口。
///
/// 只在存在阅读记录时显示，避免空入口占位；数量徽标即历史书籍数。
class LibraryReadingHistoryEntry extends StatelessWidget {
  final int count;
  final VoidCallback onTap;

  const LibraryReadingHistoryEntry({
    super.key,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: appMetrics.radius8,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: appMetrics.kSpace8,
            vertical: appMetrics.kSpace4,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DrawIcon(
                StrokeIcons.history,
                size: appMetrics.iconSize16,
                color: s.accent,
              ),
              SizedBox(width: appMetrics.kSpace4),
              Text(
                '阅读历史',
                style: AppTextStyles.role(
                  context,
                  fontSize: appMetrics.fontSize12,
                  weight: FontWeight.w500,
                  color: s.accent,
                ),
              ),
              SizedBox(width: appMetrics.kSpace4),
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: appMetrics.kSpace6,
                  vertical: 1,
                ),
                decoration: BoxDecoration(
                  color: s.accent.withAlpha(24),
                  borderRadius: appMetrics.radius999,
                ),
                child: Text(
                  '$count',
                  style: AppTextStyles.role(
                    context,
                    fontSize: appMetrics.fontSize11,
                    weight: FontWeight.w500,
                    color: s.accent,
                  ),
                ),
              ),
              DrawIcon(
                StrokeIcons.chevronRight,
                size: appMetrics.fontSize12,
                color: s.accent,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 阅读历史列表弹层。
///
/// 打开书籍时 `Navigator.pop(context, novel)` 把选中书回传给调用方，
/// 由调用方统一走 openLibraryNovel（本机/远程分支与进度恢复都在那里）。
class LibraryReadingHistoryDialog extends StatelessWidget {
  final List<NovelMetadata> novels;

  const LibraryReadingHistoryDialog({super.key, required this.novels});

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return Dialog(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: appMetrics.radius16),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: scaleW(460),
          maxHeight: scaleH(620),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                appMetrics.kSpace16,
                appMetrics.kSpace12,
                appMetrics.kSpace8,
                appMetrics.kSpace8,
              ),
              child: Row(
                children: [
                  DrawIcon(
                    StrokeIcons.history,
                    size: appMetrics.iconSize20,
                    color: s.accent,
                  ),
                  SizedBox(width: appMetrics.kSpace8),
                  Text('阅读历史', style: AppTextStyles.sectionTitle(context)),
                  const Spacer(),
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: Padding(
                      padding: EdgeInsets.all(appMetrics.kSpace8),
                      child: DrawIcon(
                        StrokeIcons.close,
                        size: appMetrics.iconSize16,
                        color: s.textTertiary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: s.hairline),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: EdgeInsets.symmetric(vertical: appMetrics.kSpace4),
                itemCount: novels.length,
                separatorBuilder: (context, index) => Divider(
                  height: 1,
                  indent: appMetrics.kSpace16,
                  endIndent: appMetrics.kSpace16,
                  color: s.hairline.withAlpha(140),
                ),
                itemBuilder: (context, index) =>
                    _ReadingHistoryTile(novel: novels[index]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReadingHistoryTile extends StatelessWidget {
  final NovelMetadata novel;

  const _ReadingHistoryTile({required this.novel});

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final progress = novel.progress.clamp(0.0, 1.0);
    final lastReadAt = novel.lastReadAt?.toInt();
    final subtitleParts = <String>[
      if ((novel.author ?? '').trim().isNotEmpty) novel.author!.trim(),
      progress > 0 ? '已读 ${(progress * 100).round()}%' : '刚开始读',
      if (lastReadAt != null) _formatLastRead(lastReadAt),
    ];

    return InkWell(
      onTap: () => Navigator.of(context).pop(novel),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: appMetrics.kSpace16,
          vertical: appMetrics.kSpace8,
        ),
        child: Row(
          children: [
            SizedBox(
              width: scaleW(44),
              height: scaleW(60),
              child: ClipRRect(
                borderRadius: appMetrics.radius4,
                child: _HistoryCover(novel: novel),
              ),
            ),
            SizedBox(width: appMetrics.kSpace12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    novel.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.role(
                      context,
                      fontSize: appMetrics.fontSize14,
                      weight: FontWeight.w600,
                      color: s.textPrimary,
                    ),
                  ),
                  SizedBox(height: appMetrics.kSpace4),
                  Text(
                    subtitleParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.role(
                      context,
                      fontSize: appMetrics.fontSize12,
                      color: s.textTertiary,
                    ),
                  ),
                  if (progress > 0)
                    Padding(
                      padding: EdgeInsets.only(top: appMetrics.kSpace6),
                      child: ClipRRect(
                        borderRadius: appMetrics.radius999,
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 3,
                          backgroundColor: s.hairline,
                          valueColor: AlwaysStoppedAnimation<Color>(s.accent),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(width: appMetrics.kSpace8),
            DrawIcon(
              StrokeIcons.chevronRight,
              size: appMetrics.fontSize16,
              color: s.textTertiary,
            ),
          ],
        ),
      ),
    );
  }

  /// lastReadAt 为 epoch 秒（本机 FRB 与节点接口同一口径）
  static String _formatLastRead(int seconds) {
    final dt = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(dt.year, dt.month, dt.day);
    final days = today.difference(day).inDays;
    String two(int value) => value.toString().padLeft(2, '0');
    if (days <= 0) return '今天 ${two(dt.hour)}:${two(dt.minute)}';
    if (days == 1) return '昨天 ${two(dt.hour)}:${two(dt.minute)}';
    if (days < 7) return '$days 天前';
    return '${dt.year}-${two(dt.month)}-${two(dt.day)}';
  }
}

/// 历史缩略封面：伪封面 > 隐私模糊 > 真实封面 > 文字封面，
/// 与书库网格的封面规则保持一致，避免在安静模式下漏出真实封面。
class _HistoryCover extends StatelessWidget {
  final NovelMetadata novel;

  const _HistoryCover({required this.novel});

  @override
  Widget build(BuildContext context) {
    final prefs = getIt.isRegistered<MediaPrefsService>()
        ? getIt<MediaPrefsService>()
        : null;
    if (prefs?.fakeCover.value ?? false) {
      return const FakeCover();
    }
    final privacyOn = prefs?.privacyMode.value ?? false;
    final blurSigma = prefs?.privacyBlurSigma.value ?? 15.0;

    Widget cover = _buildRealCover(context);
    if (privacyOn) {
      cover = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: cover,
      );
    }
    return cover;
  }

  Widget _buildRealCover(BuildContext context) {
    final path = novel.coverPath;
    final fallback = NovelTextCover(
      title: novel.title,
      fontSize: scaleW(20),
    );
    if (path == null || path.isEmpty) return fallback;
    if (path.startsWith('data:image/')) {
      final commaIndex = path.indexOf(',');
      if (commaIndex <= 0 || commaIndex >= path.length - 1) return fallback;
      try {
        final bytes = base64Decode(path.substring(commaIndex + 1));
        return Image.memory(
          bytes,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => fallback,
        );
      } catch (_) {
        return fallback;
      }
    }
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return Image.network(
        path,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => fallback,
      );
    }
    final file = File(path);
    if (file.existsSync()) {
      return Image.file(
        file,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stackTrace) => fallback,
      );
    }
    return fallback;
  }
}
