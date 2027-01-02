import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/core/theme/app_theme.dart';

/// 预览区提示条（解码失败 / 不支持的类型）。
class ClipboardPreviewBanner extends StatelessWidget {
  const ClipboardPreviewBanner({
    super.key,
    required this.text,
    required this.color,
    required this.background,
    required this.border,
    required this.icon,
  });

  final String text;
  final Color color;
  final Color background;
  final Color border;
  final StrokeIcon icon;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace10,
        vertical: m.kSpace8,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: m.radius8,
        border: Border.all(color: border, width: m.strokeHairline),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DrawIcon(icon, size: m.iconSize16, color: color),
          SizedBox(width: m.kSpace8),
          Expanded(
            child: Text(
              text,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: color,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
