import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:slime_works/components/common/error_banner.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/theme/app_viz.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_switch.dart';
import 'package:slime_works/pages/mijia/components/mijia_charts.dart';
import 'package:slime_works/pages/mijia/mijia_shared.dart';
import 'package:slime_works/pages/power_stats/components/power_stats_widgets.dart';
import 'package:slime_works/pages/power_stats/power_stats_theme.dart';
import 'package:slime_works/view_models/mijia_viewmodel.dart';

/// 米家设备详情页：实时功率大数、开关、电压/电流/温度与近端功率趋势。
///
/// 与统计页分工：这里看"现在"，统计页看"历史"。数据都来自同一个共享
/// ViewModel（各页面引用计数；深链直达时由本页创建实例）。
class MijiaDeviceScreen extends StatefulWidget {
  const MijiaDeviceScreen({super.key, required this.did});

  final String did;

  @override
  State<MijiaDeviceScreen> createState() => _MijiaDeviceScreenState();
}

class _MijiaDeviceScreenState extends State<MijiaDeviceScreen>
    with SingleTickerProviderStateMixin {
  late MijiaViewModel _viewModel;

  late AnimationController _entranceController;
  late Animation<double> _entranceAnimation;

  final RxString _trendRange = 'hour'.obs;
  final RxList<MjTrendPoint> _trend = <MjTrendPoint>[].obs;
  Timer? _trendTimer;
  bool? _pageVisible;
  bool _submittingSwitch = false;

  @override
  void initState() {
    super.initState();
    // 深链直达时列表页不在栈里，由 acquireForPage 自建并记录本页持有数。
    _viewModel = MijiaViewModel.acquireForPage();

    _entranceController = AnimationController(
      vsync: this,
      duration: AppMotion.entrance,
    );
    _entranceAnimation = CurvedAnimation(
      parent: _entranceController,
      curve: AppMotion.decelerate,
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _viewModel.refreshAll();
      _entranceController.forward();
      _syncTrendTimer();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (_pageVisible == visible) return;
    _pageVisible = visible;
    _viewModel.pageVisibilityChanged(visible);
    _syncTrendTimer();
    if (visible) _loadTrend();
  }

  /// 详情页分钟级回读只在页面可见时存在，切走立即销毁定时器。
  void _syncTrendTimer() {
    if (_pageVisible == true && mounted) {
      _trendTimer ??= Timer.periodic(const Duration(minutes: 1), (_) {
        if (mounted) _loadTrend();
      });
    } else {
      _trendTimer?.cancel();
      _trendTimer = null;
    }
  }

  @override
  void dispose() {
    if (_pageVisible == true) {
      _pageVisible = false;
      _viewModel.pageVisibilityChanged(false);
    }
    _trendTimer?.cancel();
    _entranceController.dispose();
    _viewModel.releaseFromPage();
    super.dispose();
  }

  Future<void> _loadTrend() async {
    try {
      final list = await _viewModel.trend(widget.did, _trendRange.value);
      if (!mounted) return;
      _trend.value = list.map((e) => MjTrendPoint.fromMap(e)).toList();
    } catch (e) {
      // 趋势读失败不打断详情页主体，状态条已有 ErrorBanner
    }
  }

  MijiaDeviceCard? get _card {
    for (final c in _viewModel.cards) {
      if (c.did == widget.did) return c;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final isNarrow =
        PlatformUtil.isMobile || MediaQuery.of(context).size.width < 720;

    return ScreenChrome(
      data: ScreenChromeData(
        title: _card?.name ?? '设备详情',
        mobileBodyHandlesInsets: true,
        actions: [
          Obx(
            () => _viewModel.isPolling.value
                ? Padding(
                    padding: EdgeInsets.only(right: m.kSpace4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: m.iconSize12,
                          height: m.iconSize12,
                          child: CircularProgressIndicator(
                            strokeWidth: AppTheme.metrics.strokeRegular,
                          ),
                        ),
                        SizedBox(width: m.kSpace6),
                        Text(
                          '轮询中',
                          style: TextStyle(
                            fontSize: m.fontSize11,
                            color: PowerStatsPalette.of(context).ink.withAlpha(130),
                          ),
                        ),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
      child: Builder(
        builder: (bodyContext) => FadeTransition(
        opacity: _entranceAnimation,
        child: Obx(() {
          final card = _card;
          final latest = card?.latest;
          return SingleChildScrollView(
            padding: mobileContentPadding(bodyContext, EdgeInsets.all(m.kSpace16)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ErrorBanner(
                  message: _viewModel.errorMessage.value,
                  onRetry: () => _viewModel.refreshAll(),
                ),
                PsStagger(index: 0, child: _buildHero(m, card, latest, isNarrow)),
                SizedBox(height: m.kSpace12),
                PsStagger(index: 1, child: _buildMetricsGrid(m, latest, isNarrow)),
                SizedBox(height: m.kSpace12),
                PsStagger(index: 2, child: _buildTrendCard(m, isNarrow)),
                SizedBox(height: m.kSpace12),
                PsStagger(index: 3, child: _buildGotoStats(m, card)),
                SizedBox(height: m.kSpace8),
              ],
            ),
          );
        }),
      ),
      ),
    );
  }

  // ── Hero：当前功率 + 开关 ────────────────────────────────────────────────

  Widget _buildHero(
    ThemeMetrics m,
    MijiaDeviceCard? card,
    MijiaLatest? latest,
    bool isNarrow,
  ) {
    final p = PowerStatsPalette.of(context);
    final viz = AppVizSet.of(context);
    final on = latest?.switchOn ?? false;

    return PsGlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      card?.name ?? '设备不可用',
                      style: TextStyle(
                        fontSize: m.fontSize16,
                        fontWeight: FontWeight.w700,
                        color: p.ink,
                      ),
                    ),
                    SizedBox(height: m.kSpace4),
                    Text(
                      card == null
                          ? '未在当前节点找到该设备，可能已删除、换号或链接失效'
                          : '${card.model} · DID ${card.did}',
                      style: TextStyle(fontSize: m.fontSize11, color: p.ink.withAlpha(120)),
                    ),
                  ],
                ),
              ),
              if (card != null && card.supported)
                // value 已由外层 Obx 随 cards/latest 重建，这里不再套
                // 不读取任何 Rx 的 Obx，否则 GetX 会报 improper use。
                AppSwitch(
                  value: on,
                  onChanged: _submittingSwitch
                      ? null
                      : (v) async {
                          setState(() => _submittingSwitch = true);
                          try {
                            await _viewModel.setSwitch(card.did, v);
                          } catch (_) {
                            // ErrorBanner 已经说话
                          } finally {
                            if (mounted) setState(() => _submittingSwitch = false);
                          }
                        },
                ),
            ],
          ),
          SizedBox(height: m.kSpace14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              PsSectionLabel(
                latest?.isPowerFresh() == false ? '功率采样已过期' : '当前功率',
                color: viz.amber.base.withAlpha(200),
              ),
              const Spacer(),
              Text(
                latest != null && latest.isPowerFresh()
                    ? latest.powerW.toStringAsFixed(1)
                    : '—',
                style: TextStyle(
                  fontSize: scaleW(40),
                  fontWeight: FontWeight.w800,
                  color: viz.amber.base,
                  height: 1.0,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (latest?.isPowerFresh() == true) ...[
                SizedBox(width: m.kSpace6),
                Text(
                  'W',
                  style: TextStyle(fontSize: m.fontSize14, color: viz.amber.base.withAlpha(170)),
                ),
              ],
            ],
          ),
          if (latest != null) ...[
            SizedBox(height: m.kSpace8),
            Text(
              '采样于 ${mjSampleTime(latest.time)} · '
              '今日 ${mjValueOrDash(latest.todayKwh, suffix: ' kWh', maxFix: 3)} · '
              '累计 ${mjValueOrDash(latest.cumulativeKwh, suffix: ' kWh', maxFix: 2)}',
              style: TextStyle(fontSize: m.fontSize11, color: p.ink.withAlpha(120)),
            ),
          ],
        ],
      ),
    );
  }

  // ── 指标宫格：电压/电流/温度/今日/累计 ──────────────────────────────────

  Widget _buildMetricsGrid(ThemeMetrics m, MijiaLatest? latest, bool isNarrow) {
    final viz = AppVizSet.of(context);
    final items = <(StrokeIcon, String, String, Color)>[
      (StrokeIcons.electricBolt, '电压', mjValueOrDash(latest?.voltage ?? -1, suffix: ' V', maxFix: 1), viz.sky.base),
      (StrokeIcons.bolt, '电流', mjValueOrDash(latest?.currentA ?? -1, suffix: ' A', maxFix: 3), viz.lilac.base),
      (StrokeIcons.timer, '温度', mjValueOrDash(latest?.temperature ?? -1, suffix: ' ℃', maxFix: 1), viz.coral.base),
      (StrokeIcons.today, '今日电量', mjValueOrDash(latest?.todayKwh ?? -1, suffix: ' kWh', maxFix: 3), viz.mint.base),
      (StrokeIcons.dateRange, '累计电量', mjValueOrDash(latest?.cumulativeKwh ?? -1, suffix: ' kWh', maxFix: 2), viz.amber.base),
    ];

    return GridView.builder(
      shrinkWrap: true,
      // 外层滚动区已预留悬浮底栏空间，内嵌网格不能再次消费底部安全区。
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: isNarrow ? 2 : 5,
        crossAxisSpacing: m.kSpace10,
        mainAxisSpacing: m.kSpace10,
        childAspectRatio: 1.9,
      ),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final (icon, label, value, color) = items[i];
        return PsGlassCard(
          radius: m.radius14,
          padding: EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  DrawIcon(icon, size: m.iconSize12, color: color),
                  SizedBox(width: m.kSpace6),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(fontSize: m.fontSize11, color: color.withAlpha(200)),
                    ),
                  ),
                ],
              ),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: m.fontSize16,
                  fontWeight: FontWeight.w700,
                  color: color,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ── 近端功率趋势 ─────────────────────────────────────────────────────────

  Widget _buildTrendCard(ThemeMetrics m, bool isNarrow) {
    final p = PowerStatsPalette.of(context);
    final viz = AppVizSet.of(context);
    return PsGlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              DrawIcon(StrokeIcons.chartPie, size: m.iconSize14, color: p.accentDeep),
              SizedBox(width: m.kSpace8),
              Text(
                '功率趋势',
                style: TextStyle(
                  fontSize: m.fontSize15,
                  fontWeight: FontWeight.w600,
                  color: p.ink,
                ),
              ),
              const Spacer(),
              _rangeChip(m, 'hour', '近1小时'),
              SizedBox(width: m.kSpace6),
              _rangeChip(m, '1day', '今天'),
            ],
          ),
          SizedBox(height: m.kSpace12),
          Obx(() {
            // 在 Obx 内读取 RxList，否则不仅不订阅，还会触发 GetX 误用兜底页。
            final points = _trend.toList(growable: false);
            return MjTrendChart(
              points: points,
              color: viz.sky.base,
              height: isNarrow ? scaleW(180) : scaleW(220),
              trigger: '${widget.did}|$_trendRange',
            );
          }),
        ],
      ),
    );
  }

  Widget _rangeChip(ThemeMetrics m, String key, String label) {
    final p = PowerStatsPalette.of(context);
    return Obx(() {
      final selected = _trendRange.value == key;
      return Material(
        color: selected ? p.accent.withAlpha(36) : Colors.transparent,
        borderRadius: m.radius20,
        child: InkWell(
          borderRadius: m.radius20,
          onTap: () {
            if (_trendRange.value == key) return;
            _trendRange.value = key;
            _loadTrend();
          },
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: m.kSpace10, vertical: m.kSpace4),
            child: Text(
              label,
              style: TextStyle(
                fontSize: m.fontSize11,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                color: selected ? p.accent : p.ink.withAlpha(140),
              ),
            ),
          ),
        ),
      );
    });
  }

  // ── 跳转完整统计 ─────────────────────────────────────────────────────────

  Widget _buildGotoStats(ThemeMetrics m, MijiaDeviceCard? card) {
    final p = PowerStatsPalette.of(context);
    return PsGlassCard(
      onTap: () => MijiaStatsRoute(did: widget.did).push<void>(context),
      padding: EdgeInsets.symmetric(horizontal: m.kSpace14, vertical: m.kSpace12),
      child: Row(
        children: [
          DrawIcon(StrokeIcons.chartPie, size: m.iconSize16, color: p.accentDeep),
          SizedBox(width: m.kSpace10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '查看完整用电统计',
                  style: TextStyle(
                    fontSize: m.fontSize14,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                  ),
                ),
                SizedBox(height: m.kSpace2),
                Text(
                  '日/周/月/年自然区间、峰谷时段、开关时长',
                  style: TextStyle(fontSize: m.fontSize11, color: p.ink.withAlpha(120)),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right, size: m.iconSize16, color: p.ink.withAlpha(90)),
        ],
      ),
    );
  }
}
