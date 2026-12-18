import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart' show scaleW;

/// 任务坞最小态：空心圆环进度条，环心居中显示 N/N。
class TaskDockProgressRing extends StatelessWidget {
  const TaskDockProgressRing({
    super.key,
    required this.progress,
    required this.label,
    this.failed = false,
  });

  final double progress;
  final String label;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final color = failed ? s.danger.color : s.accent;
    return Semantics(
      button: true,
      label: '任务进度 $label',
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0, end: progress.clamp(0.0, 1.0)),
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        builder: (context, value, _) {
          return CustomPaint(
            painter: _TaskDockRingPainter(
              progress: value,
              trackColor: s.surfaceRaised,
              progressColor: color,
              strokeWidth: scaleW(4),
            ),
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(scaleW(10)),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    key: const ValueKey('task-dock-count'),
                    style: AppTextStyles.caption(context).copyWith(
                      color: failed ? s.danger.color : s.textPrimary,
                      fontWeight: FontWeight.w700,
                      height: 1,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TaskDockRingPainter extends CustomPainter {
  const _TaskDockRingPainter({
    required this.progress,
    required this.trackColor,
    required this.progressColor,
    required this.strokeWidth,
  });

  final double progress;
  final Color trackColor;
  final Color progressColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    if (radius <= 0) return;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = trackColor;
    canvas.drawCircle(center, radius, track);
    if (progress <= 0) return;
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = progressColor;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress.clamp(0.0, 1.0),
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(covariant _TaskDockRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.progressColor != progressColor ||
        oldDelegate.strokeWidth != strokeWidth;
  }
}
