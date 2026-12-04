import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/theme/app_theme.dart';

/// 波形进度条组件
///
/// 显示音频波形图，已播放部分高亮，点击可跳转播放位置
class WaveformSeekBar extends StatelessWidget {
  /// 波形数据（0.0~1.0 振幅数组）
  final List<double> waveform;

  /// 当前播放位置（毫秒）
  final int positionMs;

  /// 总时长（毫秒）
  final int durationMs;

  /// 点击跳转回调
  final ValueChanged<int> onSeek;

  /// 已播放部分颜色
  ///
  /// 必填：波形条可能压在任意底上（封面图 / 深色舞台 / 亮色面板），
  /// 组件本身无从判断，给不了安全默认值，由调用方按所在的那一层媒体档传。
  final Color activeColor;

  /// 未播放部分颜色（同样必填，理由同上）
  final Color inactiveColor;

  /// 是否正在加载
  final bool isLoading;

  /// 波形条之间的间距
  final double barGap;

  /// 波形条圆角
  final double barRadius;

  /// 区域高度；不给就用 kSpace48 这一档
  final double? height;

  const WaveformSeekBar({
    super.key,
    required this.waveform,
    required this.positionMs,
    required this.durationMs,
    required this.onSeek,
    required this.activeColor,
    required this.inactiveColor,
    this.isLoading = false,
    this.barGap = 2.0,
    this.barRadius = 2.0,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final h = height ?? m.kSpace48;
    if (isLoading) {
      return SizedBox(
        height: h,
        child: Center(
          child: SizedBox(
            width: m.iconSize20,
            height: m.iconSize20,
            // 转圈跟着波形自己的配色走：默认会拿主题的强调色，
            // 压在深色封面上时亮色模式下几乎看不见。
            child: CircularProgressIndicator(strokeWidth: AppTheme.metrics.strokeRegular, color: activeColor),
          ),
        ),
      );
    }

    if (waveform.isEmpty) {
      return const SizedBox.shrink();
    }

    // 计算播放进度比例
    final progress = durationMs > 0 ? positionMs / durationMs : 0.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        // 先按可用宽度降采样：手机竖屏只有三百多像素，1200 根波形挤进来时
        // 单根宽度会小于 1px，若再 clamp 到最小宽度就会整排溢出右侧、也点不到。
        // 每根至少留 ~1.2px 画，超出的采样点按组取峰值合并。
        final maxBars = math.max(1, (width / 1.2).floor());
        final step = math.max(1, (waveform.length / maxBars).ceil());
        final sampled = <double>[];
        for (var i = 0; i < waveform.length; i += step) {
          final end = math.min(i + step, waveform.length);
          var peak = 0.0;
          for (var j = i; j < end; j++) {
            if (waveform[j] > peak) peak = waveform[j];
          }
          sampled.add(peak);
        }
        final totalBars = sampled.length;
        // 间距同样自适应：保证算出来的 barWidth 非负，间距最多占单格的 40%
        final slot = totalBars > 0 ? width / totalBars : width;
        final adaptiveGap = (slot * 0.4)
            .clamp(0.0, totalBars > 500 ? 0.5 : (totalBars > 200 ? 1.0 : barGap));
        final barWidth =
            (width - math.max(0, totalBars - 1) * adaptiveGap) / totalBars;

        return MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
          onHorizontalDragUpdate: (details) {
            _handleSeek(details.localPosition.dx, width);
          },
          onTapDown: (details) {
            _handleSeek(details.localPosition.dx, width);
          },
          child: CustomPaint(
            size: Size(width, h),
            painter: _WaveformPainter(
              waveform: sampled,
              progress: progress,
              activeColor: activeColor,
              inactiveColor: inactiveColor,
              barWidth: barWidth.clamp(0.3, 8.0),
              barGap: adaptiveGap,
              barRadius: barRadius.clamp(0.0, barWidth / 2),
            ),
          ),
        ),
        );
      },
    );
  }

  void _handleSeek(double dx, double width) {
    final ratio = (dx / width).clamp(0.0, 1.0);
    final seekMs = (ratio * durationMs).round();
    onSeek(seekMs);
  }
}

class _WaveformPainter extends CustomPainter {
  final List<double> waveform;
  final double progress;
  final Color activeColor;
  final Color inactiveColor;
  final double barWidth;
  final double barGap;
  final double barRadius;

  _WaveformPainter({
    required this.waveform,
    required this.progress,
    required this.activeColor,
    required this.inactiveColor,
    required this.barWidth,
    required this.barGap,
    required this.barRadius,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final totalBars = waveform.length;
    if (totalBars == 0) return;

    final height = size.height;
    final activeBarCount = (progress * totalBars).round();

    for (int i = 0; i < totalBars; i++) {
      // 最低高度与动态范围由数据侧统一决定（Rust 的 dB 映射已保证不会贴到 0），
      // 这里只做防御性收敛。不能在这里再抬下界：那会把安静段整体垫高、
      // 拉平本就不大的差异，正是"显得都差不多"的另一半成因。
      final amplitude = waveform[i].clamp(0.0, 1.0);
      final barHeight = height * amplitude;
      final x = i * (barWidth + barGap);
      final y = (height - barHeight) / 2;

      final isActive = i < activeBarCount;
      final paint = Paint()
        ..color = isActive ? activeColor : inactiveColor
        ..style = PaintingStyle.fill;

      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y, barWidth, barHeight),
        Radius.circular(barRadius),
      );

      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.waveform != waveform;
  }
}
