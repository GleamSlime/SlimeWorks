import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/index.dart';

/// 底部居中悬浮「清除搜索结果」按钮（相似查找激活时显示，点击清除筛选）。
///
/// 返回 null 表示相似查找未激活，无需渲染；非 null 结果是 [Positioned]，
/// 必须放在 [Stack] 里使用。
Widget? buildSimilarClearOverlay(
  BuildContext context, {
  required String query,
  required VoidCallback onClear,
}) {
  if (query.trim().isEmpty) return null;
  final s = AppSemantic.of(context);
  return Positioned(
    left: 0,
    right: 0,
    bottom: AppTheme.metrics.kSpace20,
    child: Center(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onClear,
          borderRadius: AppTheme.metrics.radius999,
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: AppTheme.metrics.kSpace16,
              vertical: AppTheme.metrics.kSpace8,
            ),
            decoration: BoxDecoration(
              color: s.accentContainer.withAlpha(235),
              borderRadius: AppTheme.metrics.radius999,
              boxShadow: [
                BoxShadow(
                  color: s.shadowKey,
                  blurRadius: scaleW(12),
                  offset: Offset(0, scaleW(4)),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DrawIcon(
                  StrokeIcons.close,
                  size: AppTheme.metrics.iconSize18,
                  color: s.textPrimary,
                ),
                SizedBox(width: AppTheme.metrics.kSpace6),
                Text(
                  '清除搜索结果',
                  style: AppTextStyles.role(
                    context,
                    fontSize: AppTheme.metrics.fontSize13,
                    color: s.textPrimary,
                    weight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
