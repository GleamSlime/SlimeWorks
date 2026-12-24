import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/pages/novel_reader/components/reader_theme.dart';

/// 更多面板上的单个大图标入口。
class ReaderMoreAction {
  final Widget icon;
  final String label;
  final VoidCallback onTap;

  const ReaderMoreAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });
}

/// RK 风格的紧凑底部更多面板；书籍卡片承载详情，下方固定三个已有入口。
Future<void> showReaderMorePanel(
  BuildContext context, {
  required String title,
  String? author,
  String? coverPath,
  bool coverFromFile = true,
  required List<ReaderMoreAction> actions,
  VoidCallback? onBookInfo,
  Color paperColor = AppReaderPaper.snow,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: false,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierLabel: '关闭更多功能',
    builder: (_) => ClipRRect(
      borderRadius: BorderRadius.vertical(top: Radius.circular(scaleR(20))),
      child: ReaderPaperTheme(
        paperColor: paperColor,
        child: ReaderMorePanel(
          title: title,
          author: author,
          coverPath: coverPath,
          coverFromFile: coverFromFile,
          actions: actions,
          onBookInfo: onBookInfo,
          paperColor: paperColor,
        ),
      ),
    ),
  );
}

class ReaderMorePanel extends StatelessWidget {
  final String title;
  final String? author;
  final String? coverPath;
  final bool coverFromFile;
  final List<ReaderMoreAction> actions;
  final VoidCallback? onBookInfo;
  final Color paperColor;

  const ReaderMorePanel({
    super.key,
    required this.title,
    this.author,
    this.coverPath,
    this.coverFromFile = true,
    required this.actions,
    this.onBookInfo,
    this.paperColor = AppReaderPaper.snow,
  });

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return ColoredBox(
      color: paperColor,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            m.kSpace12,
            m.kSpace20,
            m.kSpace12,
            m.kSpace8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildBookCard(context, semantic),
              Padding(
                padding: EdgeInsets.only(top: m.kSpace16, bottom: m.kSpace12),
                child: Divider(
                  height: m.kSpace1,
                  thickness: m.strokeUltraThin,
                  color: semantic.hairline,
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final action in actions) _buildAction(action, semantic),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBookCard(BuildContext context, AppSemantic s) {
    final m = AppTheme.metrics;
    return InkWell(
      onTap: onBookInfo,
      borderRadius: BorderRadius.circular(scaleR(8)),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: m.kSpace4, vertical: m.kSpace4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(scaleR(8)),
              child: SizedBox(
                width: m.kSpace80,
                height: scaleW(110),
                child: _buildCover(s),
              ),
            ),
            SizedBox(width: m.kSpace16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: m.fontSize16,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                      color: s.textPrimary,
                    ),
                  ),
                  SizedBox(height: m.kSpace8),
                  Text(
                    author ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: m.fontSize12,
                      color: s.textSecondary,
                    ),
                  ),
                  if (onBookInfo != null) ...[
                    SizedBox(height: m.kSpace12),
                    Row(
                      children: [
                        Text(
                          '书籍详情',
                          style: TextStyle(
                            fontSize: m.fontSize12,
                            color: s.accent,
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          size: m.iconSize16,
                          color: s.accent,
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCover(AppSemantic s) {
    final path = coverPath;
    if (path != null && path.isNotEmpty) {
      if (path.startsWith('http://') || path.startsWith('https://')) {
        return Image.network(
          path,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _buildPlaceholder(s),
        );
      }
      if (path.startsWith('data:image/')) {
        final separator = path.indexOf(',');
        if (separator > 0) {
          try {
            return Image.memory(
              base64Decode(path.substring(separator + 1)),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => _buildPlaceholder(s),
            );
          } on FormatException {
            return _buildPlaceholder(s);
          }
        }
      }
      if (coverFromFile) {
        return Image.file(
          File(path),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _buildPlaceholder(s),
        );
      }
    }
    return _buildPlaceholder(s);
  }

  Widget _buildPlaceholder(AppSemantic s) => ColoredBox(
    color: s.surface,
    child: Center(
      child: Icon(
        Icons.book,
        size: AppTheme.metrics.iconSize40,
        color: s.textTertiary,
      ),
    ),
  );

  Widget _buildAction(ReaderMoreAction action, AppSemantic s) {
    final m = AppTheme.metrics;
    return InkWell(
      onTap: action.onTap,
      borderRadius: BorderRadius.circular(scaleR(12)),
      child: SizedBox(
        width: scaleW(100),
        child: Padding(
          padding: EdgeInsets.only(top: m.kSpace4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: scaleW(60),
                height: scaleW(60),
                decoration: BoxDecoration(
                  color: s.surfaceHover,
                  borderRadius: BorderRadius.circular(scaleR(32)),
                ),
                alignment: Alignment.center,
                child: action.icon,
              ),
              SizedBox(height: m.kSpace6),
              Text(
                action.label,
                style: TextStyle(
                  fontSize: m.fontSize12,
                  color: s.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
