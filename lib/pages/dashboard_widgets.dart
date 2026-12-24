part of 'dashboard_screen.dart';

/// 概览页指标/特性数据构建与卡片、迷你折线组件。
extension _DashboardMetricBuilders on _DashboardScreenState {
  Map<String, _MetricData> _buildMetricData(BuildContext context) {
    final viz = AppVizSet.of(context);
    final snapshot = _metricsService.lastSnapshot;

    String fmtPercent(List<double> h) {
      if (h.isEmpty) return '--';
      return '${h.reduce(math.max).toStringAsFixed(1)}%';
    }

    String fmtPercentVal(List<double> h) {
      if (h.isEmpty) return '--';
      return '${h.reduce(math.min).toStringAsFixed(1)}%';
    }

    String fmtPercentAvg(List<double> h) {
      if (h.isEmpty) return '--';
      return '${(h.reduce((a, b) => a + b) / h.length).toStringAsFixed(1)}%';
    }

    String fmtSpeedVal(double kbps) {
      if (kbps >= 1024) return '${(kbps / 1024).toStringAsFixed(2)} MB/s';
      return '${kbps.toStringAsFixed(0)} KB/s';
    }

    String fmtSpeedPeak(List<double> h) {
      if (h.isEmpty) return '--';
      return fmtSpeedVal(h.reduce(math.max));
    }

    String fmtSpeedValley(List<double> h) {
      if (h.isEmpty) return '--';
      return fmtSpeedVal(h.reduce(math.min));
    }

    String fmtSpeedAvg(List<double> h) {
      if (h.isEmpty) return '--';
      return fmtSpeedVal(h.reduce((a, b) => a + b) / h.length);
    }

    String fmtMemVal(double mb) {
      if (mb >= 1024) return '${(mb / 1024).toStringAsFixed(2)} GB';
      return '${mb.toStringAsFixed(0)} MB';
    }

    String fmtMemPeak(List<double> h) {
      if (h.isEmpty) return '--';
      return fmtMemVal(h.reduce(math.max));
    }

    String fmtMemValley(List<double> h) {
      if (h.isEmpty) return '--';
      return fmtMemVal(h.reduce(math.min));
    }

    String fmtMemAvg(List<double> h) {
      if (h.isEmpty) return '--';
      return fmtMemVal(h.reduce((a, b) => a + b) / h.length);
    }

    final nodeSettings = getIt<NodeSettingsService>();
    final showNodeRequests = nodeSettings.isRemoteMode || nodeSettings.localNodeEnabled.value;
    final nodeStatsUnavailable = showNodeRequests && !_metricsService.nodeStatsSupported;
    final metricsById = <String, _MetricData>{
      DashboardWidgets.cpu: _MetricData(
        id: DashboardWidgets.cpu,
        icon: StrokeIcons.memory,
        title: 'CPU',
        value: snapshot == null || _metricsService.hasError
            ? '--'
            : '${snapshot.cpuUsagePercent.toStringAsFixed(1)}%',
        history: List<double>.from(_metricsService.cpuHistory),
        viz: viz.sky,
        peak: fmtPercent(_metricsService.cpuHistory),
        valley: fmtPercentVal(_metricsService.cpuHistory),
        average: fmtPercentAvg(_metricsService.cpuHistory),
      ),
      DashboardWidgets.memory: _MetricData(
        id: DashboardWidgets.memory,
        icon: StrokeIcons.storage,
        title: '内存',
        value: snapshot == null || _metricsService.hasError ? '--' : _formatMemory(snapshot),
        history: List<double>.from(_metricsService.memHistory),
        viz: viz.amber,
        peak: fmtMemPeak(_metricsService.memHistory),
        valley: fmtMemValley(_metricsService.memHistory),
        average: fmtMemAvg(_metricsService.memHistory),
      ),
      DashboardWidgets.rx: _MetricData(
        id: DashboardWidgets.rx,
        icon: StrokeIcons.download,
        title: '下行',
        value: snapshot == null || _metricsService.hasError || nodeStatsUnavailable
            ? '--'
            : _formatSpeed(_metricsService.appRxKbps),
        history: List<double>.from(_metricsService.rxHistory),
        viz: viz.mint,
        peak: fmtSpeedPeak(_metricsService.rxHistory),
        valley: fmtSpeedValley(_metricsService.rxHistory),
        average: fmtSpeedAvg(_metricsService.rxHistory),
      ),
      DashboardWidgets.tx: _MetricData(
        id: DashboardWidgets.tx,
        icon: StrokeIcons.upload,
        title: '上行',
        value: snapshot == null || _metricsService.hasError || nodeStatsUnavailable
            ? '--'
            : _formatSpeed(_metricsService.appTxKbps),
        history: List<double>.from(_metricsService.txHistory),
        viz: viz.lilac,
        peak: fmtSpeedPeak(_metricsService.txHistory),
        valley: fmtSpeedValley(_metricsService.txHistory),
        average: fmtSpeedAvg(_metricsService.txHistory),
      ),
      if (showNodeRequests)
        DashboardWidgets.nodeRequests: _MetricData(
          id: DashboardWidgets.nodeRequests,
          icon: StrokeIcons.hub,
          title: '节点请求',
          value: _metricsService.hasError || nodeStatsUnavailable
              ? '--'
              : _metricsService.nodeRequestCount.toString(),
          history: List<double>.from(_metricsService.reqHistory),
          viz: viz.sea,
        ),
    };
    return metricsById;
  }

  AppViz _insightViz(BuildContext context, String id) {
    final viz = AppVizSet.of(context);
    return switch (id) {
      DashboardWidgets.ledgerInsight => viz.lagoon,
      DashboardWidgets.powerInsight => viz.amber,
      _ => viz.sky,
    };
  }

  _FeatureData _featureData(BuildContext context, DashboardWidgetDefinition definition) {
    final viz = AppVizSet.of(context);
    final identity = switch (definition.id) {
      DashboardWidgets.capture => viz.sky,
      DashboardWidgets.ledger => viz.lagoon,
      DashboardWidgets.aliyun => viz.amber,
      DashboardWidgets.tools => viz.lilac,
      DashboardWidgets.media => viz.coral,
      DashboardWidgets.lanTransfer => viz.mint,
      DashboardWidgets.powerStats => viz.amber,
      DashboardWidgets.mijia => viz.mint,
      DashboardWidgets.game => viz.lilac,
      DashboardWidgets.manga => viz.coral,
      DashboardWidgets.music => viz.sky,
      _ => viz.sea,
    };
    return _FeatureData(
      icon: definition.displayIcon,
      title: definition.displayTitle,
      description: definition.description,
      viz: identity,
      onTap: _editing ? null : () => _openWidget(context, definition),
    );
  }

  void _openWidget(BuildContext context, DashboardWidgetDefinition definition) {
    if (_editing || definition.location.isEmpty) return;
    context.go(definition.location);
  }
}

class _MetricData {
  final String id;
  final StrokeIcon icon;
  final String title;
  final String value;
  final List<double> history;
  final AppViz viz;
  final String? peak;
  final String? valley;
  final String? average;

  const _MetricData({
    required this.id,
    required this.icon,
    required this.title,
    required this.value,
    required this.history,
    required this.viz,
    this.peak,
    this.valley,
    this.average,
  });
}

class _FeatureData {
  final StrokeIcon icon;
  final String title;
  final String description;
  final AppViz viz;
  final VoidCallback? onTap;

  const _FeatureData({
    required this.icon,
    required this.title,
    required this.description,
    required this.viz,
    this.onTap,
  });
}

/// 概览指标卡列数：宽窗四张并排，窄窗保持两列。
///
/// 只按可用内容宽度分档，不看窗口像素，避免侧栏展开后同一窗口误判。
int dashboardMetricColumns(double availableWidth) => availableWidth >= 960 ? 4 : 2;

/// 指标卡宽度：平分本行，不再用 300px 封顶把宽窗右侧留空。
double dashboardMetricCardWidth(double availableWidth, int columns, double spacing) {
  final usable = availableWidth - spacing * (columns - 1);
  return usable / columns;
}

class _MetricCardWidget extends StatefulWidget {
  final double width;
  final _MetricData data;
  final DashboardCardPlacement placement;

  const _MetricCardWidget({required this.width, required this.data, required this.placement});

  @override
  State<_MetricCardWidget> createState() => _MetricCardWidgetState();
}

class _MetricCardWidgetState extends State<_MetricCardWidget> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final viz = widget.data.viz;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: AppMotion.base,
        curve: AppMotion.standard,
        transform: Matrix4.translationValues(0, _hovered ? -2.0 : 0, 0),
        width: widget.width,
        height: widget.placement.height,
        padding: EdgeInsets.all(m.kSpace14),
        // 卡片不再半透明叠背景模糊：实色表面 + 1px 描边 + 中性抬升就是它全部的
        // 高度信息，身份色只留在图标底和折线图上。
        decoration: AppCard.glassDecoration(
          context,
          borderRadius: m.radiusCard,
          borderColor: _hovered ? s.borderStrong : null,
          lifted: _hovered,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                // 图标盒整体走宽度族：卡片宽是被 clamp 死的宽度族量，图标若吃字号族
                // 就会在用户字号 >1 时把这一行顶破（历史上侧栏图标条的同一条坑）。
                Container(
                  width: scaleW(28),
                  height: scaleW(28),
                  decoration: BoxDecoration(
                    // 水洗底 + 同色图标，替代整块渐变实底：渐变是旧语言的招牌
                    color: viz.base.withValues(alpha: s.isDark ? 0.18 : 0.12),
                    borderRadius: m.radiusControl,
                  ),
                  child: Center(
                    child: DrawIcon(widget.data.icon, size: scaleW(16), color: viz.base),
                  ),
                ),
                SizedBox(width: m.kSpace10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.data.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize12,
                          weight: FontWeight.w500,
                          color: s.textSecondary,
                        ),
                      ),
                      SizedBox(height: m.kSpace2),
                      Text(
                        widget.data.value,
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize13,
                          weight: FontWeight.w600,
                          color: s.textSecondary,
                        ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (widget.placement.showMetricStats &&
                    (widget.data.peak != null ||
                        widget.data.valley != null ||
                        widget.data.average != null))
                  ConstrainedBox(
                    // 行尾这簇附属内容必须封顶：字号比例拉满时它自己就能吃掉整行，
                    // 上限取宽度族，跟行宽同比。
                    constraints: BoxConstraints(maxWidth: m.kSpace80),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (widget.data.peak != null) _statLine(context, '↑ ${widget.data.peak}'),
                        if (widget.data.valley != null)
                          _statLine(context, '↓ ${widget.data.valley}'),
                        if (widget.data.average != null)
                          _statLine(context, '≈ ${widget.data.average}'),
                      ],
                    ),
                  ),
              ],
            ),
            if (widget.placement.showHistory) ...[
              SizedBox(height: m.kSpace10),
              Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: SizedBox(
                    height: widget.placement.height >= 300 ? 104 : scaleW(40).clamp(32.0, 52.0),
                    child: _SparklineChart(data: List<double>.from(widget.data.history), viz: viz),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 峰值/谷值/均值这三行是次要中的次要，但要读得出来，不能用透明黑叠透明黑
  Widget _statLine(BuildContext context, String text) {
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyles.role(
        context,
        fontSize: AppTheme.metrics.fontSize9,
        weight: FontWeight.w600,
        color: AppSemantic.of(context).textTertiary,
        letterSpacing: 0.6,
      ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
    );
  }
}

/// 指标卡片显示/移除（滚动离开或被删掉）时通知概览页更新 get_system_metrics 需求。
class _MetricDemandScope extends StatefulWidget {
  const _MetricDemandScope({required this.onActiveChanged, required this.child});

  final ValueChanged<bool> onActiveChanged;
  final Widget child;

  @override
  State<_MetricDemandScope> createState() => _MetricDemandScopeState();
}

class _MetricDemandScopeState extends State<_MetricDemandScope> {
  @override
  void initState() {
    super.initState();
    widget.onActiveChanged(true);
  }

  @override
  void dispose() {
    widget.onActiveChanged(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _FeatureCardWidget extends StatefulWidget {
  final _FeatureData feature;
  final DashboardCardPlacement placement;

  const _FeatureCardWidget({required this.feature, required this.placement});

  @override
  State<_FeatureCardWidget> createState() => _FeatureCardWidgetState();
}

class _FeatureCardWidgetState extends State<_FeatureCardWidget> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final viz = widget.feature.viz;
    // 功能卡是纵向结构：空间不足时压缩图标和间距；说明与“进入”的
    // 显隐统一由 placement 按实际宽高决定，避免同一规则出现第二份阈值。
    final dense = widget.placement.minimal || widget.placement.height < 200;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.feature.onTap,
        child: AnimatedContainer(
          duration: AppMotion.base,
          curve: AppMotion.standard,
          transform: Matrix4.translationValues(0, _hovered ? -2.0 : 0, 0),
          width: widget.placement.width,
          height: widget.placement.height,
          padding: EdgeInsets.all(dense ? m.kSpace12 : m.kSpace16),
          decoration: AppCard.glassDecoration(
            context,
            borderRadius: m.radiusCard,
            borderColor: _hovered ? s.borderStrong : null,
            lifted: _hovered,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedContainer(
                duration: AppMotion.base,
                curve: AppMotion.standard,
                // 同指标卡：图标盒是宽度族，不能跟用户的字号比例一起长
                width: dense ? scaleW(32) : scaleW(40),
                height: dense ? scaleW(32) : scaleW(40),
                decoration: BoxDecoration(
                  color: viz.base.withValues(alpha: s.isDark ? 0.18 : 0.12),
                  borderRadius: m.radiusControl,
                ),
                child: Center(
                  child: DrawIcon(widget.feature.icon, size: scaleW(24), color: viz.base),
                ),
              ),
              SizedBox(height: dense ? m.kSpace8 : m.kSpace12),
              Text(
                widget.feature.title,
                style: AppTextStyles.sectionTitle(context),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (widget.placement.showDescription) ...[
                SizedBox(height: m.kSpace6),
                Expanded(
                  child: Text(
                    widget.feature.description,
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize13,
                      color: s.textSecondary,
                      height: 1.4,
                    ),
                    maxLines: widget.placement.height >= 300 ? 5 : 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ] else
                const Spacer(),
              // 「进入」是可点标签，走强调色而不是卡片身份色：
              // 淡紫/浅海蓝压在白卡上只有 1.9:1，读不出"这行能点"
              if (widget.placement.showFooter)
                Row(
                  children: [
                    Text(
                      '进入',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        weight: FontWeight.w600,
                        color: s.accent,
                      ),
                    ),
                    SizedBox(width: m.kSpace4),
                    AnimatedSlide(
                      duration: AppMotion.base,
                      curve: AppMotion.standard,
                      offset: Offset(_hovered ? 0.15 : 0.0, 0),
                      child: DrawIcon(
                        StrokeIcons.arrowForward,
                        size: m.iconSize16,
                        color: s.accent,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 迷你折线图（Sparkline），通过 [CustomPainter] 绘制渐变填充面积图。
class _SparklineChart extends StatelessWidget {
  const _SparklineChart({required this.data, required this.viz});

  final List<double> data;
  final AppViz viz;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _SparklinePainter(data: data, viz: viz),
      child: const SizedBox.expand(),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  _SparklinePainter({required this.data, required this.viz});

  final List<double> data;
  final AppViz viz;

  @override
  void paint(Canvas canvas, Size size) {
    if (data.length < 2) return;

    final maxVal = data.reduce(math.max);
    final scale = maxVal > 0 ? maxVal : 1.0;
    final chartHeight = size.height * 0.85;
    final bottomPadding = size.height * 0.15;

    final glowPaint = Paint()
      ..color = viz.base.withValues(alpha: 0.15)
      // 折线光晕宽度比六档描边粗，随几何保留
      ..strokeWidth = 6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

    final linePaint = Paint()
      ..shader = LinearGradient(
        colors: viz.gradient,
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
      ).createShader(Offset.zero & size)
      ..strokeWidth = AppTheme.metrics.strokeRegular
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [viz.base.withValues(alpha: 0.25), viz.to.withValues(alpha: 0.02)],
      ).createShader(Offset.zero & size)
      ..style = PaintingStyle.fill;

    final points = <Offset>[];
    final step = size.width / (data.length - 1);

    for (int i = 0; i < data.length; i++) {
      final x = i * step;
      final normalizedVal = (data[i] / scale).clamp(0.0, 1.0);
      final y = size.height - bottomPadding - normalizedVal * chartHeight;
      points.add(Offset(x, y));
    }

    final linePath = _buildSmoothPath(points);
    final fillPath = Path.from(linePath);
    fillPath.lineTo(points.last.dx, size.height);
    fillPath.lineTo(points.first.dx, size.height);
    fillPath.close();

    canvas.drawPath(fillPath, fillPaint);
    canvas.drawPath(linePath, glowPaint);
    canvas.drawPath(linePath, linePaint);

    if (points.isNotEmpty) {
      final lastPoint = points.last;
      final dotPaint = Paint()..color = viz.base;
      final dotGlow = Paint()
        ..color = viz.base.withValues(alpha: 0.3)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
      canvas.drawCircle(lastPoint, 4, dotGlow);
      canvas.drawCircle(lastPoint, 2.5, dotPaint);
    }
  }

  Path _buildSmoothPath(List<Offset> points) {
    final path = Path();
    if (points.isEmpty) return path;

    path.moveTo(points.first.dx, points.first.dy);

    if (points.length == 2) {
      path.lineTo(points.last.dx, points.last.dy);
      return path;
    }

    for (int i = 0; i < points.length - 1; i++) {
      final p0 = i > 0 ? points[i - 1] : points[i];
      final p1 = points[i];
      final p2 = points[i + 1];
      final p3 = i < points.length - 2 ? points[i + 2] : points[i + 1];

      final cp1x = p1.dx + (p2.dx - p0.dx) / 6;
      final cp1y = p1.dy + (p2.dy - p0.dy) / 6;
      final cp2x = p2.dx - (p3.dx - p1.dx) / 6;
      final cp2y = p2.dy - (p3.dy - p1.dy) / 6;

      path.cubicTo(cp1x, cp1y, cp2x, cp2y, p2.dx, p2.dy);
    }

    return path;
  }

  @override
  bool shouldRepaint(_SparklinePainter old) =>
      old.data != data || old.viz.base != viz.base || old.viz.to != viz.to;
}
