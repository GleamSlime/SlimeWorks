import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_semantics.dart';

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
    builder: (context) => ReaderMorePanel(
      title: title,
      author: author,
      coverPath: coverPath,
      coverFromFile: coverFromFile,
      actions: actions,
      onBookInfo: onBookInfo,
      paperColor: paperColor,
    ),
  );
}

class ReaderMorePanel extends StatelessWidget {
  // 对照 RK MoreScreen 的局部尺寸，不改动全局主题比例。
  static const _textPrimary = Color(0xFF333333);
  static const _textSecondary = Color(0xFF999999);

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
    final semantic = AppSemantic.light;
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
                const Padding(
                  padding: EdgeInsets.only(top: 16, bottom: 12),
                  child: Divider(
                    height: 1,
                    thickness: 0.5,
                    color: Color(0x1A000000),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (final action in actions) _buildAction(action),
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
              child: SizedBox(width: 80, height: 110, child: _buildCover()),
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
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                      color: _textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    author ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: _textSecondary),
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

  Widget _buildCover() {
    final path = coverPath;
    if (path != null && path.isNotEmpty) {
      if (path.startsWith('http://') || path.startsWith('https://')) {
        return Image.network(
          path,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _buildPlaceholder(),
        );
      }
      if (path.startsWith('data:image/')) {
        final separator = path.indexOf(',');
        if (separator > 0) {
          try {
            return Image.memory(
              base64Decode(path.substring(separator + 1)),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => _buildPlaceholder(),
            );
          } on FormatException {
            return _buildPlaceholder();
          }
        }
      }
      if (coverFromFile) {
        return Image.file(
          File(path),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _buildPlaceholder(),
        );
      }
    }
    return _buildPlaceholder();
  }

  Widget _buildPlaceholder() => const ColoredBox(
    color: Color(0xFFE8F5E9),
    child: Center(child: Icon(Icons.book, size: 40, color: Color(0xFF81C784))),
  );

  Widget _buildAction(ReaderMoreAction action) {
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
                  color: const Color(0x0D000000),
                  borderRadius: BorderRadius.circular(32),
                ),
                alignment: Alignment.center,
                child: action.icon,
              ),
              const SizedBox(height: 6),
              Text(
                action.label,
                style: const TextStyle(fontSize: 12, color: _textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
