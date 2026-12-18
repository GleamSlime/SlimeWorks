import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/widgets/novel_text_cover.dart';

/// 首页区块容器：图标 + 标题/副标题 + 内容。
class LibraryHomeSection extends StatelessWidget {
  const LibraryHomeSection({
    super.key,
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

/// 首页空状态提示。
class LibraryHomeEmptyHint extends StatelessWidget {
  const LibraryHomeEmptyHint({
    super.key,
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
