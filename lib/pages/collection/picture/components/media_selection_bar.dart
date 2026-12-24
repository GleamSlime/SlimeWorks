import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';

class MediaSelectionBar extends StatelessWidget {
  const MediaSelectionBar({
    super.key,
    required this.selectedCount,
    required this.onDelete,
    required this.onCancel,
    this.onSelectUnfavorited,
  });

  final int selectedCount;
  final VoidCallback onDelete;
  final VoidCallback onCancel;

  /// 可选：一键选中当前文件夹内未收藏的集合（仅浏览层提供）
  final VoidCallback? onSelectUnfavorited;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: AppGlass.blurSoft, sigmaY: AppGlass.blurSoft),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: appMetrics.kSpace16,
            vertical: appMetrics.kSpace12,
          ),
          decoration: BoxDecoration(
            color: s.surface.withValues(alpha: 0.85),
            border: Border(
              top: BorderSide(
                color: s.accent.withValues(alpha: 0.2),
              ),
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: appMetrics.kSpace10,
                  vertical: appMetrics.kSpace4,
                ),
                decoration: BoxDecoration(
                  color: s.accent.withValues(alpha: 0.12),
                  borderRadius: appMetrics.radius999,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DrawIcon(StrokeIcons.checkCircleOutline,
                      size: scaleW(16),
                      color: s.accent,
                    ),
                    SizedBox(width: appMetrics.kSpace4),
                    Text(
                      '已选择 $selectedCount 个项目',
                      style: AppTextStyles.role(context,
                        fontSize: appMetrics.fontSize13,
                        color: s.accent,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              if (onSelectUnfavorited != null) ...[
                TextButton(
                  onPressed: onSelectUnfavorited,
                  child: const Text('选择未收藏集合'),
                ),
                SizedBox(width: appMetrics.kSpace8),
              ],
              TextButton(onPressed: onCancel, child: const Text('取消选择')),
              SizedBox(width: appMetrics.kSpace8),
              AnimatedButton(
                onTap: onDelete,
                icon: StrokeIcons.deleteOutline,
                label: '移出媒体库',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
