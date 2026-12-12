import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:slime_works/components/common/error_banner.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/services/widget/widget_bridge.dart';
import 'package:slime_works/core/services/widget/widget_snapshot_coordinator.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/theme/app_viz.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/pages/mijia/components/mijia_charts.dart';
import 'package:slime_works/pages/power_stats/components/power_stats_widgets.dart';
import 'package:slime_works/pages/power_stats/power_stats_theme.dart';
import 'package:slime_works/view_models/mijia_viewmodel.dart';

/// 米家用电统计页
///
/// 比米家 App 多出来的维度：自然日/周/月/年整段对比（锚点可翻页）、
/// 开启时长与峰时占比、峰谷带功率趋势、跨设备今日对比。
/// 数字全部来自 Rust 聚合（本机或节点同一套算法），页面只做展示。
class MijiaStatsScreen extends StatefulWidget {
  const MijiaStatsScreen({super.key, this.initialDid});

  final String? initialDid;

  @override
  State<MijiaStatsScreen> createState() => _MijiaStatsScreenState();
}

class _MijiaStatsScreenState extends State<MijiaStatsScreen>
    with SingleTickerProviderStateMixin {
  late MijiaViewModel _viewModel;

  late AnimationController _entranceController;
  late Animation<double> _entranceAnimation;

  String _selectedDid = '';
  String _preset = 'day';
  DateTime _anchor = DateTime.now();
  String _trendRange = 'hour';

  final RxMap<String, dynamic> _summary = <String, dynamic>{}.obs;
  final RxMap<String, dynamic> _energy = <String, dynamic>{}.obs;
  final RxList<MjEnergyPoint> _energyBuckets = <MjEnergyPoint>[].obs;
  final RxList<MjTrendPoint> _trend = <MjTrendPoint>[].obs;
  final RxBool _loading = false.obs;
  final RxMap<String, Object> _statsErrors = <String, Object>{}.obs;
  Object? _initError;

  /// 对比区各设备今日电量（did -> kWh）
  final RxMap<String, double> _compareToday = <String, double>{}.obs;

  int _energyGen = 0;
  int _trendGen = 0;

  static const List<(String, String)> _presets = [
    ('day', '日'),
    ('week', '周'),
    ('month', '月'),
    ('year', '年'),
  ];

  static const List<(String, String)> _trendRanges = [
    ('hour', '小时'),
    ('1day', '1天'),
    ('7days', '7天'),
    ('30days', '30天'),
    ('1year', '1年'),
  ];

  @override
  void initState() {
    super.initState();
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
      _refreshOverview().then((_) => _pickInitialDevice());
      _entranceController.forward();
    });
  }

  void _pickInitialDevice() {
    final supported = _viewModel.cards.where((c) => c.supported).toList();
    if (supported.isEmpty) return;
    final requested = widget.initialDid ?? '';
    final did = supported.any((c) => c.did == requested)
        ? requested
        : supported.first.did;
    if (did != _selectedDid && mounted) {
      setState(() => _selectedDid = did);
      _loadAll();
    }
  }

  @override
  void dispose() {
    _entranceController.dispose();
    _viewModel.releaseFromPage();
    super.dispose();
  }

  String get _anchorStr {
    final y = _anchor.year.toString().padLeft(4, '0');
    final mo = _anchor.month.toString().padLeft(2, '0');
    final d = _anchor.day.toString().padLeft(2, '0');
    if (_preset == 'year') return y;
    if (_preset == 'month') return '$y-$mo';
    return '$y-$mo-$d';
  }

  String get _anchorLabel {
    switch (_preset) {
      case 'week':
        final end = _anchor.add(const Duration(days: 6));
        return '${_anchor.month}.${_anchor.day} - ${end.month}.${end.day}';
      case 'month':
        return '${_anchor.year}年${_anchor.month}月';
      case 'year':
        return '${_anchor.year}年';
      default:
        return '${_anchor.month}月${_anchor.day}日';
    }
  }

  bool get _anchorIsNow => switch (_preset) {
    'day' => _anchor.year == DateTime.now().year &&
        _anchor.month == DateTime.now().month &&
        _anchor.day == DateTime.now().day,
    'week' => !_anchor
        .add(const Duration(days: 6))
        .isBefore(DateTime.now()),
    'month' => _anchor.year == DateTime.now().year && _anchor.month == DateTime.now().month,
    'year' => _anchor.year == DateTime.now().year,
    _ => true,
  };

  void _shiftAnchor(int direction) {
    setState(() {
      _anchor = switch (_preset) {
        'day' => _anchor.add(Duration(days: direction)),
        'week' => _anchor.add(Duration(days: 7 * direction)),
        'month' => DateTime(_anchor.year, _anchor.month + direction, 1),
        'year' => DateTime(_anchor.year + direction, 1, 1),
        _ => _anchor,
      };
    });
    _loadEnergy();
  }

  Future<void> _refreshOverview() async {
    try {
      await _viewModel.refreshAll(throwOnError: true);
      if (mounted) setState(() => _initError = null);
    } catch (error) {
      if (mounted) setState(() => _initError = error);
    }
  }

  Future<void> _refreshPage() async {
    await _refreshOverview();
    if (_selectedDid.isNotEmpty) await _loadAll();
  }

  Future<void> _loadAll() async {
    if (_selectedDid.isEmpty) return;
    _loading.value = true;
    try {
      await Future.wait([_loadSummary(), _loadEnergy(), _loadTrend(), _loadCompare()]);
      await _publishCurrentDeviceWidget();
    } finally {
      _loading.value = false;
    }
  }

  bool get _hasStatsData =>
      _summary.isNotEmpty ||
      _energy.isNotEmpty ||
      _energyBuckets.isNotEmpty ||
      _trend.isNotEmpty;

  Future<void> _publishCurrentDeviceWidget() async {
    if (_selectedDid.isEmpty || !getIt.isRegistered<WidgetSnapshotCoordinator>()) return;
    try {
      final snapshot = await getIt<WidgetSnapshotCoordinator>().fetchDeviceSnapshot(
        _selectedDid,
      );
      if (snapshot == null || !mounted || _selectedDid != snapshot.$1) return;
      await getIt<WidgetBridge>().updateDeviceSnapshot(
        did: snapshot.$1,
        nodeId: snapshot.$2,
        snapshot: snapshot.$3,
      );
    } catch (_) {
      // Widget 是旁路能力，统计页本身的错误提示不受影响。
    }
  }

  Future<void> _loadSummary() async {
    final did = _selectedDid;
    if (did.isEmpty) return;
    try {
      final data = await _viewModel.summary(did);
      if (!mounted || did != _selectedDid) return;
      _summary.value = data;
      _statsErrors.remove('summary');
    } catch (error) {
      if (mounted && did == _selectedDid) _statsErrors['summary'] = error;
    }
  }

  Future<void> _loadEnergy() async {
    if (_selectedDid.isEmpty) return;
    final gen = ++_energyGen;
    try {
      final data = await _viewModel.energyStats(_selectedDid, _preset, _anchorStr);
      if (!mounted || gen != _energyGen) return;
      _energy.value = data;
      final list = data['buckets'] as List<dynamic>? ?? [];
      _energyBuckets.value =
          list.map((e) => MjEnergyPoint.fromMap(e as Map<String, dynamic>)).toList();
      _statsErrors.remove('energy');
    } catch (error) {
      if (mounted && gen == _energyGen) {
        _statsErrors['energy'] = error;
      }
    }
  }

  Future<void> _loadTrend() async {
    if (_selectedDid.isEmpty) return;
    final gen = ++_trendGen;
    try {
      final list = await _viewModel.trend(_selectedDid, _trendRange);
      if (!mounted || gen != _trendGen) return;
      _trend.value = list.map((e) => MjTrendPoint.fromMap(e)).toList();
      _statsErrors.remove('trend');
    } catch (error) {
      if (mounted && gen == _trendGen) _statsErrors['trend'] = error;
    }
  }

  /// 跨设备今日对比：一次进页面拉齐，失败的那台按 0 显示
  Future<void> _loadCompare() async {
    final supported = _viewModel.cards.where((c) => c.supported).toList();
    for (final c in supported) {
      try {
        final s = await _viewModel.summary(c.did);
        if (!mounted) return;
        _compareToday[c.did] = (s['today_kwh'] as num?)?.toDouble() ?? 0.0;
      } catch (_) {
        _compareToday[c.did] = 0.0;
      }
    }
    _compareToday.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final isNarrow =
        PlatformUtil.isMobile || MediaQuery.of(context).size.width < 720;

    return ScreenChrome(
      data: ScreenChromeData(
        title: '用电统计',
        actions: [
          Padding(
            padding: EdgeInsets.only(right: m.kSpace8),
            child: Obx(
              () => TextButton.icon(
                onPressed: () => _loadAll(),
                icon: DrawIcon(StrokeIcons.history, size: m.iconSize14),
                label: Text(_loading.value ? '刷新中…' : '刷新'),
              ),
            ),
          ),
        ],
      ),
      child: FadeTransition(
        opacity: _entranceAnimation,
        child: Obx(() {
          // 依赖 cards 以在概览到达后重选设备
          final cards = _viewModel.cards;
          final supported = cards.where((c) => c.supported).toList();
          if (_selectedDid.isEmpty && supported.isNotEmpty) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _pickInitialDevice();
            });
          }
          if (supported.isEmpty &&
              (_initError != null ||
                  (_viewModel.loggedIn.value &&
                      _viewModel.errorMessage.value.isNotEmpty))) {
            final error = _initError ?? _viewModel.errorMessage.value;
            return AppPullRefresh(
              onRefresh: _refreshPage,
              child: RefreshableEmptyView(
                onRefresh: _refreshPage,
                child: AsyncErrorView(error: error, onRetry: _refreshPage),
              ),
            );
          }
          if (!_viewModel.isLoaded.value && supported.isEmpty) {
            return const DashboardSkeleton();
          }
          if (_selectedDid.isNotEmpty && !_hasStatsData && _loading.value) {
            return const DashboardSkeleton();
          }
          if (_selectedDid.isNotEmpty &&
              !_hasStatsData &&
              _statsErrors.isNotEmpty) {
            final error = _statsErrors.values.first;
            return AppPullRefresh(
              onRefresh: _loadAll,
              child: RefreshableEmptyView(
                onRefresh: _loadAll,
                child: AsyncErrorView(error: error, onRetry: _loadAll),
              ),
            );
          }
          return AppPullRefresh(
            onRefresh: _refreshPage,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: mobileContentPadding(context, EdgeInsets.all(m.kSpace16)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                ErrorBanner(
                  message: _viewModel.errorMessage.value,
                  onRetry: _refreshPage,
                ),
                if (_statsErrors.isNotEmpty && _hasStatsData)
                  ErrorBanner(
                    message: '部分统计数据刷新失败，当前保留上次成功结果',
                    onRetry: _loadAll,
                  ),
                if (!_viewModel.loggedIn.value)
                  PsGlassCard(
                    child: Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: m.kSpace24),
                        child: Column(
                          children: [
                            Text(
                              '还没有登录小米云，统计暂时没有数据',
                              style: TextStyle(
                                fontSize: m.fontSize12,
                                color: PowerStatsPalette.of(context).ink.withAlpha(120),
                              ),
                            ),
                            SizedBox(height: m.kSpace4),
                            TextButton.icon(
                              onPressed: () => const MijiaRoute().go(context),
                              icon: DrawIcon(StrokeIcons.bolt, size: m.iconSize14),
                              label: const Text('去登录小米云'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                else if (supported.isEmpty)
                  PsGlassCard(
                    child: Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: m.kSpace24),
                        child: Text(
                          '还没有支持电量统计的插座',
                          style: TextStyle(
                            fontSize: m.fontSize12,
                            color: PowerStatsPalette.of(context).ink.withAlpha(120),
                          ),
                        ),
                      ),
                    ),
                  )
                else ...[
                  PsStagger(index: 0, child: _buildDevicePicker(m, supported)),
                  SizedBox(height: m.kSpace12),
                  PsStagger(
                    index: 1,
                    child: Obx(() => _buildSummaryRow(m, isNarrow)),
                  ),
                  SizedBox(height: m.kSpace12),
                  PsStagger(
                    index: 2,
                    child: Obx(() => _buildEnergyCard(m, isNarrow)),
                  ),
                  SizedBox(height: m.kSpace12),
                  PsStagger(index: 3, child: _buildTrendCard(m, isNarrow)),
                  if (supported.length > 1) ...[
                    SizedBox(height: m.kSpace12),
                    PsStagger(index: 4, child: _buildCompareCard(m, supported)),
                  ],
                ],
                SizedBox(height: m.kSpace8),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }

  // ── 设备切换 ─────────────────────────────────────────────────────────────

  Widget _buildDevicePicker(ThemeMetrics m, List<MijiaDeviceCard> supported) {
    final p = PowerStatsPalette.of(context);
    return Wrap(
      spacing: m.kSpace8,
      runSpacing: m.kSpace8,
      children: [
        for (final c in supported)
          Material(
            color: _selectedDid == c.did ? p.accent.withAlpha(36) : Colors.transparent,
            borderRadius: m.radius20,
            child: InkWell(
              borderRadius: m.radius20,
              onTap: () {
                if (_selectedDid == c.did) return;
                setState(() {
                  _selectedDid = c.did;
                  // 切换设备不能把上一台设备的数字留作当前结果。
                  _summary.clear();
                  _energy.clear();
                  _energyBuckets.clear();
                  _trend.clear();
                  _statsErrors.clear();
                });
                _loadAll();
              },
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DrawIcon(
                      StrokeIcons.bolt,
                      size: m.iconSize12,
                      color: _selectedDid == c.did ? p.accent : p.ink.withAlpha(120),
                    ),
                    SizedBox(width: m.kSpace6),
                    Text(
                      c.name,
                      style: TextStyle(
                        fontSize: m.fontSize12,
                        fontWeight: _selectedDid == c.did ? FontWeight.w700 : FontWeight.w400,
                        color: _selectedDid == c.did ? p.accent : p.ink.withAlpha(160),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  // ── 汇总行：今日/昨日/7天/30天/365天/开启时长 ────────────────────────────

  /// Rust 用 -1 表示设备不支持/没有有效读数；不能直接格式化成 -0.000。
  String _kwhValue(String key, int fractions) {
    final value = (_summary[key] as num?)?.toDouble();
    if (value == null || value < 0) return '— kWh';
    return '${value.toStringAsFixed(fractions)} kWh';
  }

  Widget _buildSummaryRow(ThemeMetrics m, bool isNarrow) {
    final viz = AppVizSet.of(context);
    final todayRaw = (_summary['today_kwh'] as num?)?.toDouble();
    final yesterdayRaw = (_summary['yesterday_kwh'] as num?)?.toDouble();
    final hasToday = todayRaw != null && todayRaw >= 0;
    final hasYesterday = yesterdayRaw != null && yesterdayRaw >= 0;
    final today = hasToday ? todayRaw : 0.0;
    final yesterday = hasYesterday ? yesterdayRaw : 0.0;
    final delta = today - yesterday;
    final onSecs = (_summary['today_on_seconds'] as num?)?.toInt() ?? 0;

    final tiles = <(String, String, Color)>[
      ('今日', _kwhValue('today_kwh', 3), viz.amber.base),
      ('昨日', _kwhValue('yesterday_kwh', 3), viz.sky.base),
      ('近7天', _kwhValue('week_kwh', 2), viz.mint.base),
      ('近30天', _kwhValue('month_kwh', 2), viz.lilac.base),
      ('近365天', _kwhValue('year_kwh', 1), viz.coral.base),
      ('今日开启', _fmtDuration(onSecs), viz.sky.base),
    ];

    return LayoutBuilder(
      builder: (context, box) {
        final spacing = m.kSpace10;
        int columns = ((box.maxWidth + spacing) / (scaleW(132) + spacing)).floor();
        if (columns < 2) columns = 2;
        if (columns > tiles.length) columns = tiles.length;
        return GridView.builder(
          shrinkWrap: true,
          // 外层 SingleChildScrollView 已按悬浮底栏预留底部空间；
          // 不显式清零时，GridView 会再次消费 MediaQuery.padding.bottom。
          padding: EdgeInsets.zero,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: spacing,
            mainAxisSpacing: spacing,
            childAspectRatio: 1.55,
          ),
          itemCount: tiles.length,
          itemBuilder: (context, i) {
            final (label, value, color) = tiles[i];
            return PsGlassCard(
              radius: m.radius14,
              padding: EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  PsSectionLabel(label, color: color.withAlpha(200)),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: m.fontSize15,
                          fontWeight: FontWeight.w700,
                          color: color,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      // 「今日」下面补一行日环比，米家只给孤立数字没有对比
                      if (i == 0 && hasToday && hasYesterday && yesterday > 0)
                        Text(
                          '${delta >= 0 ? '+' : ''}${delta.toStringAsFixed(3)} kWh vs 昨日',
                          style: TextStyle(
                            fontSize: m.fontSize10,
                            color: (delta >= 0 ? color : viz.mint.base).withAlpha(160),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  // ── 用电量统计（自然区间 + 锚点翻页）─────────────────────────────────────

  Widget _buildEnergyCard(ThemeMetrics m, bool isNarrow) {
    final p = PowerStatsPalette.of(context);
    final viz = AppVizSet.of(context);
    final totalRaw = (_energy['total_kwh'] as num?)?.toDouble();
    final hasTotal = totalRaw != null && totalRaw >= 0;
    final total = hasTotal ? totalRaw : 0.0;
    final maxPower = (_energy['max_power'] as num?)?.toDouble() ?? 0;
    final maxAt = _energy['max_power_at'] as String? ?? '';
    final peakHour = (_energy['peak_hour'] as num?)?.toInt() ?? -1;
    final onSecs = (_energy['on_seconds'] as num?)?.toInt() ?? 0;
    final sampleCount = (_energy['sample_count'] as num?)?.toInt() ?? 0;

    // 峰时高亮：day 按峰值小时，其余按最大桶
    int highlight = -1;
    var peakVal = 0.0;
    for (var i = 0; i < _energyBuckets.length; i++) {
      if (_energyBuckets[i].energyKwh > peakVal) {
        peakVal = _energyBuckets[i].energyKwh;
        highlight = i;
      }
    }
    final labelEvery = switch (_preset) {
      'day' => 3,
      'week' => 1,
      'month' => 5,
      _ => 1,
    };

    return PsGlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: m.kSpace8,
            runSpacing: m.kSpace8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final (key, label) in _presets)
                Material(
                  color: _preset == key ? p.accent.withAlpha(36) : Colors.transparent,
                  borderRadius: m.radius20,
                  child: InkWell(
                    borderRadius: m.radius20,
                    onTap: () {
                      if (_preset == key) return;
                      setState(() {
                        _preset = key;
                        _anchor = DateTime.now();
                      });
                      _loadEnergy();
                    },
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace6),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: m.fontSize12,
                          fontWeight: _preset == key ? FontWeight.w700 : FontWeight.w400,
                          color: _preset == key ? p.accent : p.ink.withAlpha(150),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          SizedBox(height: m.kSpace8),
          Row(
            children: [
              _anchorButton(m, Icons.chevron_left, () => _shiftAnchor(-1)),
              Expanded(
                child: Text(
                  _anchorLabel,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: m.fontSize12,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              _anchorButton(
                m,
                Icons.chevron_right,
                _anchorIsNow ? null : () => _shiftAnchor(1),
              ),
            ],
          ),
          SizedBox(height: m.kSpace12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PsSectionLabel('区间总用电', color: viz.amber.base.withAlpha(200)),
                    SizedBox(height: m.kSpace2),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          hasTotal ? total.toStringAsFixed(3) : '—',
                          style: TextStyle(
                            fontSize: scaleW(30),
                            fontWeight: FontWeight.w800,
                            color: viz.amber.base,
                            height: 1.05,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        SizedBox(width: m.kSpace6),
                        Text(
                          'kWh',
                          style: TextStyle(fontSize: m.fontSize13, color: viz.amber.base.withAlpha(170)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          SizedBox(height: m.kSpace10),
          Wrap(
            spacing: m.kSpace14,
            runSpacing: m.kSpace6,
            children: [
              _metaItem(m, '峰值功率', maxPower > 0 ? '${mjFormatNum(maxPower)} W' : '—'),
              _metaItem(m, '峰值时刻', maxAt.isEmpty ? '—' : maxAt),
              if (_preset == 'day' && peakHour >= 0)
                _metaItem(m, '峰时段', '$peakHour:00 - ${peakHour + 1}:00'),
              _metaItem(m, '开启时长', _fmtDuration(onSecs)),
              _metaItem(m, '样本数', '$sampleCount'),
            ],
          ),
          SizedBox(height: m.kSpace12),
          Obx(() {
            // 必须在 Obx 闭包内读取 RxList；只把 _energyBuckets 当参数传
            // 给子组件不会建立订阅，GetX 会报 improper use of a GetX。
            final points = _energyBuckets.toList(growable: false);
            return MjEnergyBars(
              points: points,
              height: isNarrow ? scaleW(170) : scaleW(210),
              trigger: '$_selectedDid|$_preset|$_anchorStr',
              highlightIndex: highlight,
              labelEvery: labelEvery,
            );
          }),
        ],
      ),
    );
  }

  Widget _anchorButton(ThemeMetrics m, IconData icon, VoidCallback? onTap) {
    final p = PowerStatsPalette.of(context);
    return InkWell(
      borderRadius: m.radius20,
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.all(m.kSpace4),
        child: Icon(
          icon,
          size: m.iconSize16,
          color: onTap == null ? p.ink.withAlpha(60) : p.ink.withAlpha(160),
        ),
      ),
    );
  }

  Widget _metaItem(ThemeMetrics m, String label, String value) {
    final p = PowerStatsPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$label ',
          style: TextStyle(fontSize: m.fontSize11, color: p.ink.withAlpha(120)),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: m.fontSize11,
            fontWeight: FontWeight.w600,
            color: p.ink.withAlpha(200),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  // ── 功率趋势 ─────────────────────────────────────────────────────────────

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
            ],
          ),
          SizedBox(height: m.kSpace8),
          Wrap(
            spacing: m.kSpace6,
            children: [
              for (final (key, label) in _trendRanges)
                Material(
                  color: _trendRange == key ? viz.sky.base.withAlpha(36) : Colors.transparent,
                  borderRadius: m.radius20,
                  child: InkWell(
                    borderRadius: m.radius20,
                    onTap: () {
                      if (_trendRange == key) return;
                      setState(() => _trendRange = key);
                      _loadTrend();
                    },
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: m.kSpace10, vertical: m.kSpace4),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: m.fontSize11,
                          fontWeight: _trendRange == key ? FontWeight.w700 : FontWeight.w400,
                          color: _trendRange == key ? viz.sky.base : p.ink.withAlpha(140),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          SizedBox(height: m.kSpace12),
          Obx(() {
            // 同上：在订阅闭包内生成快照，轮询替换同长度数据时也会重绘。
            final points = _trend.toList(growable: false);
            return MjTrendChart(
              points: points,
              color: viz.sky.base,
              height: isNarrow ? scaleW(200) : scaleW(250),
              trigger: '$_selectedDid|$_trendRange',
            );
          }),
        ],
      ),
    );
  }

  // ── 跨设备今日对比 ───────────────────────────────────────────────────────

  Widget _buildCompareCard(ThemeMetrics m, List<MijiaDeviceCard> supported) {
    final p = PowerStatsPalette.of(context);
    final viz = AppVizSet.of(context);
    return PsGlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              DrawIcon(StrokeIcons.devices, size: m.iconSize14, color: p.accentDeep),
              SizedBox(width: m.kSpace8),
              Text(
                '各设备今日对比',
                style: TextStyle(
                  fontSize: m.fontSize15,
                  fontWeight: FontWeight.w600,
                  color: p.ink,
                ),
              ),
            ],
          ),
          SizedBox(height: m.kSpace12),
          Obx(() {
            final values = {
              for (final c in supported) c.did: _compareToday[c.did] ?? 0.0,
            };
            final maxV = values.values.fold<double>(0, (a, b) => a > b ? a : b);
            return Column(
              children: [
                for (final c in supported)
                  Padding(
                    padding: EdgeInsets.only(bottom: m.kSpace10),
                    child: Row(
                      children: [
                        SizedBox(
                          width: scaleW(96),
                          child: Text(
                            c.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: m.fontSize12, color: p.ink.withAlpha(170)),
                          ),
                        ),
                        Expanded(
                          child: TweenAnimationBuilder<double>(
                            tween: Tween(
                              begin: 0,
                              end: maxV > 0 ? (values[c.did] ?? 0) / maxV : 0,
                            ),
                            duration: AppMotion.emphasis,
                            curve: AppMotion.decelerate,
                            builder: (context, t, _) => ClipRRect(
                              borderRadius: m.radius6,
                              child: LinearProgressIndicator(
                                value: t,
                                minHeight: scaleW(8),
                                backgroundColor: p.ink.withAlpha(16),
                                valueColor: AlwaysStoppedAnimation(
                                  c.did == _selectedDid ? viz.amber.base : viz.sky.base,
                                ),
                              ),
                            ),
                          ),
                        ),
                        SizedBox(width: m.kSpace8),
                        SizedBox(
                          width: scaleW(72),
                          child: Text(
                            '${(values[c.did] ?? 0).toStringAsFixed(3)} kWh',
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: m.fontSize11,
                              fontWeight: FontWeight.w600,
                              color: p.ink.withAlpha(180),
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          }),
        ],
      ),
    );
  }
}

String _fmtDuration(int seconds) {
  if (seconds <= 0) return '0 分钟';
  final h = seconds ~/ 3600;
  final min = (seconds % 3600) ~/ 60;
  if (h == 0) return '$min 分钟';
  return min == 0 ? '$h 小时' : '$h 小时 $min 分';
}
