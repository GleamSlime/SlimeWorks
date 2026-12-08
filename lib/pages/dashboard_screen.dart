import 'package:material_ui/material_ui.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:get/get.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/system_metrics_service.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_rust/rust/api/system_metrics.dart' as rust_sys;
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_viz.dart';
import 'package:slime_works/core/widgets/app_card.dart';

/// 概览页面
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> with TickerProviderStateMixin {
  final SystemMetricsService _metricsService = getIt<SystemMetricsService>();

  late final AnimationController _entranceController;
  late final List<Animation<double>> _cardAnimations;

  @override
  void initState() {
    super.initState();
    _entranceController = AnimationController(
      vsync: this,
      duration: AppMotion.cascade,
    );

    _cardAnimations = List.generate(11, (index) {
      final start = (index * 0.06).clamp(0.0, 0.7);
      return CurvedAnimation(
        parent: _entranceController,
        curve: Interval(
          start,
          (start + 0.3).clamp(0.0, 1.0),
          curve: AppMotion.decelerate,
        ),
      );
    });

    // 系统指标由 SystemMetricsService 按秒采集并 notifyListeners，
    // 这里不再用每秒全页 setState 重建整棵 dashboard 树（避免每秒一次全量 rebuild 拖住主线程）。
    // 指标区通过 ListenableBuilder 只订阅指标变化自身重建，功能模块/头部保持静态。

    Future.delayed(AppMotion.fast, () {
      if (mounted) _entranceController.forward();
    });
  }

  @override
  void dispose() {
    _entranceController.dispose();
    super.dispose();
  }

  String _formatMemory(rust_sys.SystemResourceSnapshot snapshot) {
    return '${snapshot.memoryUsedMb} MB';
  }

  String _formatSpeed(double kbps) {
    if (kbps >= 1024) {
      return '${(kbps / 1024).toStringAsFixed(2)} MB/s';
    }
    return '${kbps.toStringAsFixed(0)} KB/s';
  }

  @override
  Widget build(BuildContext context) {
    return ScreenChrome(
      data: const ScreenChromeData(title: '概览'),
      child: SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.symmetric(
                horizontal: AppTheme.metrics.kSpace20,
                vertical: AppTheme.metrics.kSpace16,
              ),
              sliver: SliverToBoxAdapter(child: _buildHeader(context)),
            ),
            SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace20),
              sliver: SliverToBoxAdapter(
                // 只订阅 SystemMetricsService 的按秒通知，指标变化时仅重建指标区，
                // 不再拖动整棵 dashboard 树重建。
                child: ListenableBuilder(
                  listenable: _metricsService,
                  builder: (context, _) => _buildMetricSection(context),
                ),
              ),
            ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                AppTheme.metrics.kSpace20,
                AppTheme.metrics.kSpace24,
                AppTheme.metrics.kSpace20,
                AppTheme.metrics.kSpace24,
              ),
              sliver: SliverToBoxAdapter(child: _buildSectionLabel(context, '功能模块')),
            ),
            SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace20),
              sliver: Obx(() {
                final features = _buildFeatures(context);
                return SliverGrid(
                  delegate: SliverChildBuilderDelegate((context, index) {
                    return _buildFeatureItem(context, index, features);
                  }, childCount: features.length),
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: scaleW(320),
                    mainAxisSpacing: AppTheme.metrics.kSpace16,
                    crossAxisSpacing: AppTheme.metrics.kSpace16,
                    mainAxisExtent: scaleW(200).clamp(160.0, 260.0),
                  ),
                );
              }),
            ),
            SliverToBoxAdapter(child: SizedBox(height: AppTheme.metrics.kSpace40)),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final s = AppSemantic.of(context);
    final anim = _cardAnimations[0];
    return AnimatedBuilder(
      animation: anim,
      builder: (context, _) {
        return Opacity(
          opacity: anim.value.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, scaleW(20) * (1 - anim.value)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(height: AppTheme.metrics.kSpace12),
                // 标题不再做渐变：主色换成近黑之后渐变两端同色，ShaderMask 只剩
                // 一层无意义的蒙版开销，直接落到主文字色。
                Text(
                  '工坊系统',
                  style: AppTextStyles.role(
                    context,
                    fontSize: AppTheme.metrics.fontSize32,
                    weight: FontWeight.w600,
                    color: s.textPrimary,
                    height: 1.25,
                    letterSpacing: -0.5,
                  ),
                ),
                SizedBox(height: AppTheme.metrics.kSpace6),
                // 中文不做正向字距：拉丁字母拉开是排版惯例，CJK 拉开只会散。
                Text('实时监控 · 模块管理 · 一站式工具', style: AppTextStyles.body(context)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSectionLabel(BuildContext context, String label) {
    final s = AppSemantic.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: AppTheme.metrics.kSpace12),
      child: Row(
        children: [
          Container(
            width: scaleW(3),
            height: scaleW(16),
            decoration: BoxDecoration(
              color: s.accent,
              borderRadius: BorderRadius.circular(scaleW(2)),
            ),
          ),
          SizedBox(width: AppTheme.metrics.kSpace8),
          Text(label, style: AppTextStyles.sectionTitle(context)),
        ],
      ),
    );
  }

  Widget _buildMetricSection(BuildContext context) {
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

    final metrics = [
      _MetricData(
        icon: StrokeIcons.memory,
        title: 'CPU',
        value: snapshot == null ? '--' : '${snapshot.cpuUsagePercent.toStringAsFixed(1)}%',
        history: List<double>.from(_metricsService.cpuHistory),
        viz: viz.sky,
        peak: fmtPercent(_metricsService.cpuHistory),
        valley: fmtPercentVal(_metricsService.cpuHistory),
        average: fmtPercentAvg(_metricsService.cpuHistory),
      ),
      _MetricData(
        icon: StrokeIcons.storage,
        title: '内存',
        value: snapshot == null ? '--' : _formatMemory(snapshot),
        history: List<double>.from(_metricsService.memHistory),
        viz: viz.amber,
        peak: fmtMemPeak(_metricsService.memHistory),
        valley: fmtMemValley(_metricsService.memHistory),
        average: fmtMemAvg(_metricsService.memHistory),
      ),
      _MetricData(
        icon: StrokeIcons.download,
        title: '下行',
        value: snapshot == null ? '--' : _formatSpeed(_metricsService.appRxKbps),
        history: List<double>.from(_metricsService.rxHistory),
        viz: viz.mint,
        peak: fmtSpeedPeak(_metricsService.rxHistory),
        valley: fmtSpeedValley(_metricsService.rxHistory),
        average: fmtSpeedAvg(_metricsService.rxHistory),
      ),
      _MetricData(
        icon: StrokeIcons.upload,
        title: '上行',
        value: snapshot == null ? '--' : _formatSpeed(_metricsService.appTxKbps),
        history: List<double>.from(_metricsService.txHistory),
        viz: viz.lilac,
        peak: fmtSpeedPeak(_metricsService.txHistory),
        valley: fmtSpeedValley(_metricsService.txHistory),
        average: fmtSpeedAvg(_metricsService.txHistory),
      ),
    ];

    if (_metricsService.isLocalServerRunning) {
      metrics.add(
        _MetricData(
          icon: StrokeIcons.hub,
          title: '节点请求',
          value: _metricsService.nodeRequestCount.toString(),
          history: List<double>.from(_metricsService.reqHistory),
          viz: viz.sea,
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final spacing = AppTheme.metrics.kSpace12;
        final columns = dashboardMetricColumns(constraints.maxWidth);
        final cardWidth = dashboardMetricCardWidth(constraints.maxWidth, columns, spacing);

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (int i = 0; i < metrics.length; i++)
              _buildMetricCard(context, metrics[i], i, cardWidth),
          ],
        );
      },
    );
  }

  Widget _buildMetricCard(
    BuildContext context,
    _MetricData data,
    int animIndex,
    double cardWidth,
  ) {
    final anim = _cardAnimations[(animIndex + 1).clamp(0, _cardAnimations.length - 1)];

    return AnimatedBuilder(
      animation: anim,
      builder: (context, _) {
        return Opacity(
          opacity: anim.value.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, scaleW(16) * (1 - anim.value)),
            child: _MetricCardWidget(width: cardWidth, data: data),
          ),
        );
      },
    );
  }

  /// 功能模块卡片；远程模式下过滤掉没有节点侧实现的入口。
  List<_FeatureData> _buildFeatures(BuildContext context) {
    final viz = AppVizSet.of(context);
    final all = <_FeatureData>[
      _FeatureData(
        icon: StrokeIcons.accountTree,
        title: '数据捕获',
        description: '强大的数据采集和流量处理中心',
        viz: viz.sky,
        remoteUnsupported: true,
        onTap: () => const CaptureRoute().go(context),
      ),
      _FeatureData(
        icon: StrokeIcons.waterDrop,
        title: '流水账',
        description: '智能账单与资产收支流水概览',
        viz: viz.lagoon,
        onTap: () => const LedgerRoute().go(context),
      ),
      _FeatureData(
        icon: StrokeIcons.cloud,
        title: '阿里云',
        description: '动态域名解析与云服务状态监控',
        viz: viz.amber,
        onTap: () => const AliyunDdnsRoute().go(context),
      ),
      _FeatureData(
        icon: StrokeIcons.buildCircle,
        title: '工具箱',
        description: '压缩解压与多格式解密实用工具',
        viz: viz.lilac,
        remoteUnsupported: true,
        onTap: () => const ToolsRoute().go(context),
      ),
      _FeatureData(
        icon: StrokeIcons.videoLibrary,
        title: '媒体库',
        description: '本地及远程媒体资产分类归档',
        viz: viz.coral,
        onTap: () => const CollectionPictureRoute().go(context),
      ),
      _FeatureData(
        icon: StrokeIcons.lan,
        title: '局域网传输',
        description: '多端近场极速发现与双向流转',
        viz: viz.mint,
        remoteUnsupported: true,
        onTap: () => const LanTransferRoute().go(context),
      ),
    ];
    if (!getIt<NodeSettingsService>().isRemoteMode) {
      return all;
    }
    return all.where((feature) => !feature.remoteUnsupported).toList();
  }

  Widget _buildFeatureItem(BuildContext context, int index, List<_FeatureData> features) {
    final feature = features[index];
    final anim = _cardAnimations[(index + 5).clamp(0, _cardAnimations.length - 1)];

    return AnimatedBuilder(
      animation: anim,
      builder: (context, _) {
        return Opacity(
          opacity: anim.value.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, scaleW(20) * (1 - anim.value)),
            child: _FeatureCardWidget(feature: feature),
          ),
        );
      },
    );
  }
}

class _MetricData {
  final StrokeIcon icon;
  final String title;
  final String value;
  final List<double> history;
  final AppViz viz;
  final String? peak;
  final String? valley;
  final String? average;

  const _MetricData({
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

  /// 远程节点模式下不可用：入口连同卡片一起隐藏，避免点进去读到本机数据
  final bool remoteUnsupported;

  const _FeatureData({
    required this.icon,
    required this.title,
    required this.description,
    required this.viz,
    this.onTap,
    this.remoteUnsupported = false,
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

  const _MetricCardWidget({required this.width, required this.data});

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
                if (widget.data.peak != null ||
                    widget.data.valley != null ||
                    widget.data.average != null)
                  ConstrainedBox(
                    // 行尾这簇附属内容必须封顶：字号比例拉满时它自己就能吃掉整行，
                    // 上限取宽度族，跟行宽同比。
                    constraints: BoxConstraints(maxWidth: m.kSpace80),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (widget.data.peak != null) _statLine(context, '↑ ${widget.data.peak}'),
                        if (widget.data.valley != null) _statLine(context, '↓ ${widget.data.valley}'),
                        if (widget.data.average != null) _statLine(
                          context,
                          '≈ ${widget.data.average}',
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            SizedBox(height: m.kSpace10),
            SizedBox(
              height: scaleW(40).clamp(32.0, 52.0),
              child: _SparklineChart(data: List<double>.from(widget.data.history), viz: viz),
            ),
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

class _FeatureCardWidget extends StatefulWidget {
  final _FeatureData feature;

  const _FeatureCardWidget({required this.feature});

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
          padding: EdgeInsets.all(m.kSpace20),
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
                width: scaleW(44),
                height: scaleW(44),
                decoration: BoxDecoration(
                  color: viz.base.withValues(alpha: s.isDark ? 0.18 : 0.12),
                  borderRadius: m.radiusControl,
                ),
                child: Center(
                  child: DrawIcon(widget.feature.icon, size: scaleW(24), color: viz.base),
                ),
              ),
              SizedBox(height: m.kSpace16),
              Text(
                widget.feature.title,
                style: AppTextStyles.sectionTitle(context),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              SizedBox(height: m.kSpace6),
              // 用 Flexible 包裹，允许描述文本在卡片高度紧张时收缩，避免 sub-pixel 溢出
              Flexible(
                child: Text(
                  widget.feature.description,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize13,
                    color: s.textSecondary,
                    height: 1.4,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Spacer(),
              // 「进入」是可点标签，走强调色而不是卡片身份色：
              // 淡紫/浅海蓝压在白卡上只有 1.9:1，读不出"这行能点"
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
                    child: DrawIcon(StrokeIcons.arrowForward, size: m.iconSize16, color: s.accent),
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
        colors: [
          viz.base.withValues(alpha: 0.25),
          viz.to.withValues(alpha: 0.02),
        ],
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
