import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/theme/app_viz.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/pages/power_stats/power_stats_theme.dart';

/// 功率趋势的一个采样桶（与 Rust TrendBucket 对齐）
class MjTrendPoint {
  final String label;
  final int timestamp;
  final double avgPower;
  final double maxPower;
  final double minPower;
  final double energyKwh;

  const MjTrendPoint({
    required this.label,
    required this.timestamp,
    required this.avgPower,
    required this.maxPower,
    required this.minPower,
    required this.energyKwh,
  });

  factory MjTrendPoint.fromMap(Map<String, dynamic> m) => MjTrendPoint(
    label: m['label'] as String? ?? '',
    timestamp: (m['timestamp'] as num?)?.toInt() ?? 0,
    avgPower: (m['avg_power'] as num?)?.toDouble() ?? 0,
    maxPower: (m['max_power'] as num?)?.toDouble() ?? 0,
    minPower: (m['min_power'] as num?)?.toDouble() ?? 0,
    energyKwh: (m['energy_kwh'] as num?)?.toDouble() ?? 0,
  );
}

/// 用电量统计的一个桶（与 Rust EnergyBucket 对齐）
class MjEnergyPoint {
  final String label;
  final int timestamp;
  final double energyKwh;
  final double avgPower;
  final double maxPower;

  const MjEnergyPoint({
    required this.label,
    required this.timestamp,
    required this.energyKwh,
    required this.avgPower,
    required this.maxPower,
  });

  factory MjEnergyPoint.fromMap(Map<String, dynamic> m) => MjEnergyPoint(
    label: m['label'] as String? ?? '',
    timestamp: (m['timestamp'] as num?)?.toInt() ?? 0,
    energyKwh: (m['energy_kwh'] as num?)?.toDouble() ?? 0,
    avgPower: (m['avg_power'] as num?)?.toDouble() ?? 0,
    maxPower: (m['max_power'] as num?)?.toDouble() ?? 0,
  );

  DateTime get time => DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
}

/// 自适应有效位：数字越大位数越少
String mjFormatNum(double v, {int maxFix = 2}) {
  final a = v.abs();
  if (a >= 1000) return v.toStringAsFixed(0);
  if (a >= 100) return v.toStringAsFixed(maxFix > 1 ? 1 : maxFix);
  if (a >= 1) return v.toStringAsFixed(maxFix);
  return v.toStringAsFixed(math.max(maxFix, 2));
}

const List<String> _weekCn = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

/// 悬浮提示里的时间标注：周维度补上周几
String mjTooltipLabel(String label, int timestamp) {
  if (timestamp <= 0) return label;
  final t = DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
  return '$label · ${_weekCn[t.weekday - 1]}';
}

// ── 功率趋势：均值折线 + 峰谷带 ─────────────────────────────────────────────

class MjTrendChart extends StatefulWidget {
  const MjTrendChart({
    super.key,
    required this.points,
    this.color,
    this.height,
    this.trigger,
    this.unit = 'W',
  });

  final List<MjTrendPoint> points;
  final Color? color;
  final double? height;

  /// 变化即整条重播入场（换设备/换区间），轮询补点不触发
  final Object? trigger;
  final String unit;

  @override
  State<MjTrendChart> createState() => _MjTrendChartState();
}

class _MjTrendChartState extends State<MjTrendChart>
    with SingleTickerProviderStateMixin {
  late final AnimationController _reveal;
  int _hoverIndex = -1;

  @override
  void initState() {
    super.initState();
    _reveal = AnimationController(
      vsync: this,
      duration: AppMotion.entrance,
      value: 1,
    );
    _reveal.forward(from: 0);
  }

  @override
  void didUpdateWidget(MjTrendChart old) {
    super.didUpdateWidget(old);
    final changed = old.trigger != widget.trigger ||
        old.points.length != widget.points.length;
    if (changed && widget.points.isNotEmpty) {
      _reveal.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  void _onHover(Offset local, Size size) {
    if (widget.points.isEmpty) return;
    final m = AppTheme.metrics;
    final padLeft = m.kSpace40;
    final padRight = m.kSpace14;
    final plotW = size.width - padLeft - padRight;
    if (plotW <= 0) return;
    final n = widget.points.length;
    final step = n == 1 ? plotW : plotW / (n - 1);
    final idx = (((local.dx - padLeft) / step).round()).clamp(0, n - 1);
    if (idx != _hoverIndex) setState(() => _hoverIndex = idx);
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final p = PowerStatsPalette.of(context);
    final viz = AppVizSet.of(context);
    final line = widget.color ?? viz.sky.base;
    final height = widget.height ?? scaleW(200);

    if (widget.points.isEmpty) {
      return SizedBox(
        height: height,
        child: Center(
          child: Text(
            '暂无采样，先点「抓取」积累数据',
            style: TextStyle(fontSize: m.fontSize12, color: p.ink.withAlpha(110)),
          ),
        ),
      );
    }

    final hovered = _hoverIndex >= 0 && _hoverIndex < widget.points.length
        ? widget.points[_hoverIndex]
        : null;

    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, box) {
          final size = Size(box.maxWidth, box.maxHeight);
          return GestureDetector(
            onPanDown: (d) => _onHover(d.localPosition, size),
            onPanUpdate: (d) => _onHover(d.localPosition, size),
            onPanEnd: (_) => setState(() => _hoverIndex = -1),
            child: MouseRegion(
              onHover: (e) => _onHover(e.localPosition, size),
              onExit: (_) => setState(() => _hoverIndex = -1),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: AnimatedBuilder(
                      animation: _reveal,
                      builder: (context, _) => CustomPaint(
                        painter: _TrendPainter(
                          points: widget.points,
                          progress: AppMotion.decelerate.transform(_reveal.value),
                          color: line,
                          ink: p.ink,
                          hoverIndex: _hoverIndex,
                          unit: widget.unit,
                        ),
                      ),
                    ),
                  ),
                  if (hovered != null)
                    Positioned(
                      left: _tooltipLeft(size, m),
                      top: m.kSpace6,
                      child: _MjTooltip(
                        title: mjTooltipLabel(hovered.label, hovered.timestamp),
                        lines: [
                          '均值 ${mjFormatNum(hovered.avgPower)} ${widget.unit}',
                          '峰值 ${mjFormatNum(hovered.maxPower)} ${widget.unit}',
                          '谷值 ${mjFormatNum(hovered.minPower)} ${widget.unit}',
                          '电量 ${hovered.energyKwh.toStringAsFixed(3)} kWh',
                        ],
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  double _tooltipLeft(Size size, ThemeMetrics m) {
    final n = widget.points.length;
    final plotW = size.width - m.kSpace40 - m.kSpace14;
    final step = n == 1 ? 0.0 : plotW / (n - 1);
    final x = m.kSpace40 + step * _hoverIndex;
    return (x - scaleW(74)).clamp(m.kSpace4, math.max(m.kSpace4, size.width - scaleW(156)));
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter({
    required this.points,
    required this.progress,
    required this.color,
    required this.ink,
    required this.hoverIndex,
    required this.unit,
  });

  final List<MjTrendPoint> points;
  final double progress;
  final Color color;
  final Color ink;
  final int hoverIndex;
  final String unit;

  @override
  void paint(Canvas canvas, Size size) {
    final m = AppTheme.metrics;
    final padLeft = m.kSpace40;
    final padRight = m.kSpace14;
    final padTop = m.kSpace12;
    final padBottom = scaleW(22);
    final plotW = size.width - padLeft - padRight;
    final plotH = size.height - padTop - padBottom;
    if (plotW <= 0 || plotH <= 0 || points.isEmpty) return;

    double maxV = 0;
    for (final pt in points) {
      maxV = math.max(maxV, pt.maxPower);
    }
    maxV = maxV <= 0 ? 1 : maxV * 1.15;

    final n = points.length;
    final step = n == 1 ? plotW : plotW / (n - 1);
    double xAt(int i) => padLeft + step * i;
    double yAt(double v) => padTop + plotH * (1 - (v / maxV).clamp(0.0, 1.0));

    // 横向网格 + 纵轴刻度（三档）
    final gridPaint = Paint()
      ..color = ink.withAlpha(24)
      ..strokeWidth = AppTheme.metrics.strokeHairline;
    final tickText = TextPainter(textDirection: TextDirection.ltr);
    for (var i = 0; i <= 2; i++) {
      final v = maxV * i / 2;
      final y = yAt(v);
      canvas.drawLine(Offset(padLeft, y), Offset(size.width - padRight, y), gridPaint);
      tickText.text = TextSpan(
        text: v.round().toString(),
        style: TextStyle(fontSize: m.fontSize10, color: ink.withAlpha(110)),
      );
      tickText.layout();
      tickText.paint(canvas, Offset(padLeft - tickText.width - m.kSpace6, y - tickText.height / 2));
    }

    // 裁剪到入场进度：从左往右"长"出来
    canvas.save();
    canvas.clipRect(
      Rect.fromLTRB(0, 0, padLeft + plotW * progress + 1, size.height),
    );

    // 峰谷带
    final band = Path();
    for (var i = 0; i < n; i++) {
      final x = xAt(i);
      if (i == 0) {
        band.moveTo(x, yAt(points[i].maxPower));
      } else {
        band.lineTo(x, yAt(points[i].maxPower));
      }
    }
    for (var i = n - 1; i >= 0; i--) {
      band.lineTo(xAt(i), yAt(points[i].minPower));
    }
    band.close();
    canvas.drawPath(
      band,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, padTop),
          Offset(0, padTop + plotH),
          [color.withAlpha(56), color.withAlpha(14)],
        ),
    );

    // 均值折线 + 渐变填充
    final line = Path();
    final area = Path();
    for (var i = 0; i < n; i++) {
      final x = xAt(i);
      final y = yAt(points[i].avgPower);
      if (i == 0) {
        line.moveTo(x, y);
        area.moveTo(x, padTop + plotH);
        area.lineTo(x, y);
      } else {
        line.lineTo(x, y);
        area.lineTo(x, y);
      }
    }
    area.lineTo(xAt(n - 1), padTop + plotH);
    area.close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, padTop),
          Offset(0, padTop + plotH),
          [color.withAlpha(64), color.withAlpha(6)],
        ),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = AppTheme.metrics.strokeBold
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();

    // 横轴标签：只画头/中/尾三根，避免密集重叠
    final labelIdx = {0, n == 1 ? 0 : (n / 2).round(), n - 1};
    for (final i in labelIdx) {
      if (i >= n) continue;
      final tp = TextPainter(textDirection: TextDirection.ltr)
        ..text = TextSpan(
          text: points[i].label,
          style: TextStyle(fontSize: m.fontSize10, color: ink.withAlpha(110)),
        )
        ..layout();
      final x = (xAt(i) - tp.width / 2).clamp(0.0, size.width - tp.width);
      tp.paint(canvas, Offset(x, size.height - tp.height - m.kSpace2));
    }

    // 悬浮十字线
    if (hoverIndex >= 0 && hoverIndex < n) {
      final x = xAt(hoverIndex);
      canvas.drawLine(
        Offset(x, padTop),
        Offset(x, padTop + plotH),
        Paint()
          ..color = ink.withAlpha(70)
          ..strokeWidth = AppTheme.metrics.strokeHairline,
      );
      final y = yAt(points[hoverIndex].avgPower);
      canvas.drawCircle(
        Offset(x, y),
        scaleW(3.4),
        Paint()..color = color,
      );
      canvas.drawCircle(
        Offset(x, y),
        scaleW(3.4),
        Paint()
          ..color = Colors.white.withAlpha(160)
          ..style = PaintingStyle.stroke
          ..strokeWidth = AppTheme.metrics.strokeHairline,
      );
    }
  }

  @override
  bool shouldRepaint(_TrendPainter old) =>
      old.progress != progress ||
      old.hoverIndex != hoverIndex ||
      old.points != points ||
      old.color != color;
}

// ── 用电量柱状：自然桶（小时/天/月）────────────────────────────────────────

class MjEnergyBars extends StatefulWidget {
  const MjEnergyBars({
    super.key,
    required this.points,
    this.height,
    this.trigger,
    this.highlightIndex = -1,
    this.onSelected,
    this.labelEvery,
  });

  final List<MjEnergyPoint> points;
  final double? height;
  final Object? trigger;

  /// 峰时段：最高那根加重一档
  final int highlightIndex;
  final ValueChanged<int>? onSelected;

  /// 标签抽样间隔（30 天只标每 5 天一根）
  final int? labelEvery;

  @override
  State<MjEnergyBars> createState() => _MjEnergyBarsState();
}

class _MjEnergyBarsState extends State<MjEnergyBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _grow;
  int _tapIndex = -1;

  @override
  void initState() {
    super.initState();
    _grow = AnimationController(
      vsync: this,
      duration: AppMotion.entrance,
    )..forward();
  }

  @override
  void didUpdateWidget(MjEnergyBars old) {
    super.didUpdateWidget(old);
    if (old.trigger != widget.trigger || old.points.length != widget.points.length) {
      _grow.forward(from: 0);
      _tapIndex = -1;
    }
  }

  @override
  void dispose() {
    _grow.dispose();
    super.dispose();
  }

  void _onTapDown(Offset local, Size size) {
    if (widget.points.isEmpty || widget.onSelected == null) return;
    final m = AppTheme.metrics;
    final plotW = size.width - m.kSpace40 - m.kSpace10;
    final n = widget.points.length;
    final slot = plotW / n;
    final idx = (((local.dx - m.kSpace40) / slot).floor()).clamp(0, n - 1);
    setState(() => _tapIndex = idx);
    widget.onSelected!(idx);
  }
  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final p = PowerStatsPalette.of(context);
    final viz = AppVizSet.of(context);
    final height = widget.height ?? scaleW(180);
    if (widget.points.isEmpty) {
      return SizedBox(
        height: height,
        child: Center(
          child: Text(
            '该时段还没有可计算的用电量',
            style: TextStyle(fontSize: m.fontSize12, color: p.ink.withAlpha(110)),
          ),
        ),
      );
    }
    final sel = _tapIndex >= 0 && _tapIndex < widget.points.length
        ? widget.points[_tapIndex]
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (sel != null)
          Padding(
            padding: EdgeInsets.only(left: m.kSpace4, bottom: m.kSpace6),
            child: Text(
              '${mjTooltipLabel(sel.label, sel.timestamp)} · ${sel.energyKwh.toStringAsFixed(3)} kWh'
              '（均 ${mjFormatNum(sel.avgPower)} W / 峰 ${mjFormatNum(sel.maxPower)} W）',
              style: TextStyle(fontSize: m.fontSize11, color: viz.mint.base),
            ),
          ),
        SizedBox(
          height: sel == null ? height : height - m.kSpace20,
          child: LayoutBuilder(
            builder: (context, box) {
              final size = Size(box.maxWidth, box.maxHeight);
              return GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTapDown: (d) => _onTapDown(d.localPosition, size),
                child: AnimatedBuilder(
                  animation: _grow,
                  builder: (context, _) => CustomPaint(
                    painter: _BarsPainter(
                      points: widget.points,
                      progress: AppMotion.decelerate.transform(_grow.value),
                      base: viz.mint.base,
                      to: viz.mint.to,
                      ink: p.ink,
                      highlight: widget.highlightIndex,
                      selected: _tapIndex,
                      labelEvery: widget.labelEvery ?? 1,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter({
    required this.points,
    required this.progress,
    required this.base,
    required this.to,
    required this.ink,
    required this.highlight,
    required this.selected,
    required this.labelEvery,
  });

  final List<MjEnergyPoint> points;
  final double progress;
  final Color base;
  final Color to;
  final Color ink;
  final int highlight;
  final int selected;
  final int labelEvery;

  @override
  void paint(Canvas canvas, Size size) {
    final m = AppTheme.metrics;
    final padLeft = m.kSpace40;
    final padRight = m.kSpace10;
    final padTop = m.kSpace12;
    final padBottom = scaleW(22);
    final plotW = size.width - padLeft - padRight;
    final plotH = size.height - padTop - padBottom;
    if (plotW <= 0 || plotH <= 0 || points.isEmpty) return;

    double maxV = 0;
    for (final pt in points) {
      maxV = math.max(maxV, pt.energyKwh);
    }
    maxV = maxV <= 0 ? 1 : maxV * 1.12;

    final n = points.length;
    final slot = plotW / n;
    final barW = math.min(slot * 0.62, scaleW(26));

    // 峰值参考线：最高那档单独画一条虚线，米家没有这个对比锚点
    final peakY = padTop + plotH * (1 - (maxV / 1.12) / maxV);
    final dash = Paint()
      ..color = base.withAlpha(90)
      ..strokeWidth = AppTheme.metrics.strokeHairline;
    for (var x = padLeft; x < size.width - padRight; x += scaleW(7)) {
      canvas.drawLine(Offset(x, peakY), Offset(math.min(x + scaleW(3.4), size.width - padRight), peakY), dash);
    }

    for (var i = 0; i < n; i++) {
      final pt = points[i];
      final h = (plotH * (pt.energyKwh / maxV)).clamp(0.0, plotH) * progress;
      final x = padLeft + slot * i + (slot - barW) / 2;
      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(x, padTop + plotH - h, barW, h),
        topLeft: Radius.circular(barW / 2.6),
        topRight: Radius.circular(barW / 2.6),
      );
      final isTop = i == highlight;
      final paint = Paint()
        ..shader = ui.Gradient.linear(
          Offset(x, padTop + plotH - h),
          Offset(x, padTop + plotH),
          [isTop ? to : base, base.withAlpha(isTop ? 220 : 140)],
        );
      canvas.drawRRect(rect, paint);
      if (i == selected) {
        canvas.drawRRect(
          rect.inflate(scaleW(1.6)),
          Paint()
            ..color = ink.withAlpha(90)
            ..style = PaintingStyle.stroke
            ..strokeWidth = AppTheme.metrics.strokeHairline,
        );
      }
    }

    // 横轴标签抽样
    final tp = TextPainter(textDirection: TextDirection.ltr);
    final every = labelEvery < 1 ? 1 : labelEvery;
    for (var i = 0; i < n; i++) {
      final last = i == n - 1;
      if (i % every != 0 && !last) continue;
      tp.text = TextSpan(
        text: points[i].label,
        style: TextStyle(fontSize: m.fontSize10, color: ink.withAlpha(110)),
      );
      tp.layout();
      final x = (padLeft + slot * i + slot / 2 - tp.width / 2)
          .clamp(0.0, size.width - tp.width);
      tp.paint(canvas, Offset(x, size.height - tp.height - m.kSpace2));
    }

    // 纵轴顶格数值
    final top = TextPainter(textDirection: TextDirection.ltr)
      ..text = TextSpan(
        text: mjFormatNum(maxV / 1.12),
        style: TextStyle(fontSize: m.fontSize10, color: ink.withAlpha(110)),
      )
      ..layout();
    top.paint(canvas, Offset(padLeft - top.width - m.kSpace6, padTop - top.height / 2));
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.progress != progress ||
      old.selected != selected ||
      old.points != points ||
      old.highlight != highlight;
}

// ── 悬浮提示小块 ────────────────────────────────────────────────────────────

class _MjTooltip extends StatelessWidget {
  const _MjTooltip({required this.title, required this.lines});

  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final p = PowerStatsPalette.of(context);
    return IgnorePointer(
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: m.kSpace10,
          vertical: m.kSpace6,
        ),
        decoration: BoxDecoration(
          // 深底反白的小票：玻璃面上再叠一层浅色卡会糊成一片
          color: p.ink.withAlpha(224),
          borderRadius: m.radius8,
          boxShadow: [
            BoxShadow(
              color: p.ink.withAlpha(46),
              blurRadius: m.kSpace10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: m.fontSize11,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            for (final l in lines)
              Text(
                l,
                style: TextStyle(
                  fontSize: m.fontSize11,
                  color: Colors.white.withAlpha(225),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
