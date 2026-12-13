import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_theme.dart';

/// 绘制书库框选矩形。
class LibrarySelectionBoxPainter extends CustomPainter {
  LibrarySelectionBoxPainter({
    required this.start,
    required this.end,
    required this.color,
    required this.borderColor,
  });

  final Offset start;
  final Offset end;
  final Color color;
  final Color borderColor;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromPoints(start, end);

    // 填充
    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    canvas.drawRect(rect, fillPaint);

    // 边框
    final borderPaint = Paint()
      ..color = borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = AppTheme.metrics.strokeRegular;
    canvas.drawRect(rect, borderPaint);
  }

  @override
  bool shouldRepaint(covariant LibrarySelectionBoxPainter oldDelegate) {
    return oldDelegate.start != start || oldDelegate.end != end;
  }
}
