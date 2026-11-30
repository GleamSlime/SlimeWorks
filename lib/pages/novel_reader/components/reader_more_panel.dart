import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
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
    builder: (_) => ReaderPaperTheme(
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
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      child: ColoredBox(
        color: paperColor,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 20, 12, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildBookCard(context, semantic),
                Padding(
                  padding: const EdgeInsets.only(top: 16, bottom: 12),
                  child: Divider(
                    height: 1,
                    thickness: 0.5,
                    color: semantic.hairline,
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (final action in actions)
                      _buildAction(action, semantic),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBookCard(BuildContext context, AppSemantic s) {
    return InkWell(
      onTap: onBookInfo,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(width: 80, height: 110, child: _buildCover(s)),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                      color: s.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    author ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: s.textSecondary),
                  ),
                  if (onBookInfo != null) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Text(
                          '书籍详情',
                          style: TextStyle(fontSize: 12, color: s.accent),
                        ),
                        Icon(Icons.chevron_right, size: 16, color: s.accent),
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
    child: Center(child: Icon(Icons.book, size: 40, color: s.textTertiary)),
  );

  Widget _buildAction(ReaderMoreAction action, AppSemantic s) {
    return InkWell(
      onTap: action.onTap,
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: 100,
        child: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: s.surfaceHover,
                  borderRadius: BorderRadius.circular(32),
                ),
                alignment: Alignment.center,
                child: action.icon,
              ),
              const SizedBox(height: 6),
              Text(
                action.label,
                style: TextStyle(fontSize: 12, color: s.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
