import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';

/// 音乐封面缩略图：文件存在时显示封面，否则给出主题化占位。
///
/// 底部播放栏与全局悬浮播放条共用同一套封面与占位口径，避免两处各自维护
/// 一份路径判断和占位样式。
class MusicCoverArt extends StatelessWidget {
  const MusicCoverArt({
    super.key,
    required this.coverPath,
    required this.size,
  });

  final String? coverPath;
  final double size;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final radius = AppTheme.metrics.radius6;
    final path = coverPath;
    if (path != null && path.isNotEmpty && File(path).existsSync()) {
      return ClipRRect(
        borderRadius: radius,
        child: Image.file(
          File(path),
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _buildPlaceholder(s, radius),
        ),
      );
    }
    return _buildPlaceholder(s, radius);
  }

  Widget _buildPlaceholder(AppSemantic s, BorderRadius radius) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        // 占位底必须比卡片更暗：surfaceRaised 在亮色下就是白，
        // 压在玻璃/白色播放条上等于一块看不见的空白。
        color: s.surfaceSunken,
        borderRadius: radius,
      ),
      child: DrawIcon(
        StrokeIcons.musicNote,
        size: size * 0.45,
        color: s.textTertiary,
      ),
    );
  }
}
