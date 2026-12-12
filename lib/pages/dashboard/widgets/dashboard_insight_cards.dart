import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/services/ledger_service.dart';
import 'package:slime_works/core/services/mijia_service.dart';
import 'package:slime_works/core/services/power_stats_service.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/theme/app_viz.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';
import 'package:slime_works/pages/ledger/models/ledger_models.dart';

const Loggers _logger = Loggers(name: '概览组件');

/// 概览页统一刷新信号：只触发只读加载，不参与布局保存或任何写操作。
abstract interface class DashboardRefreshable {
  Future<void> refresh();
}

class DashboardRefreshController {
  final Set<DashboardRefreshable> _clients = <DashboardRefreshable>{};

  void add(DashboardRefreshable client) => _clients.add(client);

  void remove(DashboardRefreshable client) => _clients.remove(client);

  Future<void> refreshAll() async {
    final clients = _clients.toList(growable: false);
    await Future.wait(clients.map((client) => client.refresh()));
  }
}

/// 业务概览卡片。数据读取集中在对应 Service，本层只负责加载状态与展示。
class DashboardInsightCard extends StatefulWidget {
  final String widgetId;
  final AppViz viz;
  final VoidCallback onTap;
  final DashboardRefreshController? refreshController;

  const DashboardInsightCard({
    super.key,
    required this.widgetId,
    required this.viz,
    required this.onTap,
    this.refreshController,
  });

  @override
  State<DashboardInsightCard> createState() => _DashboardInsightCardState();
}

class _DashboardInsightCardState extends State<DashboardInsightCard>
    implements DashboardRefreshable {
  LedgerSummary? _ledgerSummary;
  PowerStatsService? _powerService;
  MijiaService? _mijiaService;
  Worker? _nodeWorker;
  bool _loading = true;
  bool _loadFailed = false;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    widget.refreshController?.add(this);
    _load(clear: true);
    final nodeService = GetIt.instance.get<NodeSettingsService>();
    _nodeWorker = ever<String>(nodeService.activeNodeId, (_) => _load(clear: true));
  }

  @override
  void dispose() {
    widget.refreshController?.remove(this);
    _nodeWorker?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant DashboardInsightCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshController != widget.refreshController) {
      oldWidget.refreshController?.remove(this);
      widget.refreshController?.add(this);
    }
    if (oldWidget.widgetId != widget.widgetId) _load(clear: true);
  }

  @override
  Future<void> refresh() => _load();

  Future<void> _load({bool clear = false}) async {
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _loadFailed = false;
      if (clear) {
        _ledgerSummary = null;
        _powerService?.summary.clear();
        _mijiaService?.overviews.clear();
      }
      // 普通刷新失败时保留上一次成功数据；切节点/组件才清空旧节点内容。
    });
    try {
      switch (widget.widgetId) {
        case DashboardWidgets.ledgerInsight:
          final service = GetIt.instance.get<LedgerService>();
          await service.ensureInitialized();
          final month = ledgerMonthOf(DateTime.now());
          final summary = await service.statsSummary(
            LedgerFilter(
              startDate: ledgerMonthStart(month),
              endDate: ledgerMonthEnd(month),
              status: kLedgerStatusPosted,
            ),
          );
          if (generation == _loadGeneration) _ledgerSummary = summary;
        case DashboardWidgets.powerInsight:
          final service = GetIt.instance.get<PowerStatsService>();
          _powerService = service;
          await service.ensureInitialized();
          await service.refreshSummary(throwOnError: true);
        case DashboardWidgets.mijiaInsight:
          final service = GetIt.instance.get<MijiaService>();
          _mijiaService = service;
          await service.ensureInitialized();
          await Future.wait([
            service.refreshStatus(throwOnError: true),
            service.refreshOverviews(throwOnError: true),
          ]);
      }
    } catch (e, st) {
      if (generation == _loadGeneration) {
        _loadFailed = true;
        _logger.error('加载概览组件 ${widget.widgetId} 失败', error: e, stackTrace: st);
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      child: AppCardSurface(
        child: Padding(
          padding: EdgeInsets.all(AppTheme.metrics.kSpace16),
          child: _buildContent(context),
        ),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    final definition = DashboardWidgetCatalog.byId[widget.widgetId]!;
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _IconBadge(icon: definition.icon, viz: widget.viz),
            SizedBox(width: m.kSpace10),
            Expanded(
              child: Text(
                definition.displayTitle,
                style: AppTextStyles.cardTitle(context),
              ),
            ),
            if (_loading)
              SizedBox(
                width: m.iconSize14,
                height: m.iconSize14,
                child: CircularProgressIndicator(
                  strokeWidth: m.strokeRegular,
                  color: s.textTertiary,
                ),
              )
            else if (_loadFailed && _hasCachedContent)
              Tooltip(
                message: '刷新失败，点击重试',
                child: InkWell(
                  onTap: _load,
                  child: Padding(
                    padding: EdgeInsets.all(m.kSpace2),
                    child: DrawIcon(
                      StrokeIcons.refresh,
                      size: m.iconSize16,
                      color: s.danger.color,
                    ),
                  ),
                ),
              )
            else
              DrawIcon(
                StrokeIcons.arrowForward,
                size: m.iconSize16,
                color: s.textTertiary,
              ),
          ],
        ),
        SizedBox(height: m.kSpace16),
        Expanded(child: _buildValue(context)),
      ],
    );
  }

  bool get _hasCachedContent => switch (widget.widgetId) {
    DashboardWidgets.ledgerInsight => _ledgerSummary != null,
    DashboardWidgets.powerInsight => _powerService?.summary.isNotEmpty ?? false,
    DashboardWidgets.mijiaInsight => _mijiaService?.overviews.isNotEmpty ?? false,
    _ => false,
  };

  Widget _buildValue(BuildContext context) {
    if (_loadFailed && !_hasCachedContent) {
      return Align(
        alignment: Alignment.bottomLeft,
        child: TextButton.icon(
          onPressed: _load,
          icon: DrawIcon(
            StrokeIcons.refresh,
            size: AppTheme.metrics.iconSize16,
            color: AppSemantic.of(context).accentText,
          ),
          label: const Text('读取失败，点击重试'),
        ),
      );
    }
    if (_loading) return _emptyHint('正在同步当前节点数据…');
    switch (widget.widgetId) {
      case DashboardWidgets.ledgerInsight:
        final summary = _ledgerSummary;
        if (summary == null) return _emptyHint('暂时读不到账本');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                '¥${formatLedgerAmount(summary.monthExpense)}',
                style: AppTextStyles.metric(
                  context,
                ).copyWith(fontSize: AppTheme.metrics.fontSize28),
              ),
            ),
            SizedBox(height: AppTheme.metrics.kSpace6),
            Text(
              '本月支出 · 收入 ¥${formatLedgerAmount(summary.monthIncome)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.caption(context),
            ),
          ],
        );
      case DashboardWidgets.powerInsight:
        final service = _powerService;
        if (service == null) return _emptyHint('暂时读不到电表');
        return Obx(() {
          final summary = service.summary;
          final kwh = service.currentKwh.value > 0
              ? service.currentKwh.value
              : _number(summary['current_kwh']) ?? 0;
          final yuan = service.currentYuan.value > 0
              ? service.currentYuan.value
              : _number(summary['current_yuan']) ?? 0;
          final today = _number(summary['day_consumption']) ?? 0;
          return _MetricPair(
            primary: '${kwh.toStringAsFixed(1)} kWh',
            secondary:
                '余额 ¥${yuan.toStringAsFixed(2)} · 今日 ${today.toStringAsFixed(2)} 度',
          );
        });
      case DashboardWidgets.mijiaInsight:
        final service = _mijiaService;
        if (service == null) return _emptyHint('暂时读不到设备');
        return Obx(() {
          var power = 0.0;
          for (final overview in service.overviews) {
            final latest = overview['latest'];
            if (latest is Map) {
              final devicePower = _number(latest['power_w']);
              if (devicePower != null && devicePower >= 0) {
                power += devicePower;
              }
            }
          }
          return _MetricPair(
            primary: '${service.deviceCount.value} 台设备',
            secondary: '当前总功率 ${power.toStringAsFixed(0)} W',
          );
        });
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _emptyHint(String text) {
    return Align(
      alignment: Alignment.bottomLeft,
      child: Text(text, style: AppTextStyles.caption(context)),
    );
  }

  static double? _number(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }
}

class _MetricPair extends StatelessWidget {
  final String primary;
  final String secondary;

  const _MetricPair({required this.primary, required this.secondary});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            primary,
            style: AppTextStyles.metric(
              context,
            ).copyWith(fontSize: AppTheme.metrics.fontSize28),
          ),
        ),
        SizedBox(height: AppTheme.metrics.kSpace6),
        Text(
          secondary,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyles.caption(context),
        ),
      ],
    );
  }
}

class _IconBadge extends StatelessWidget {
  final StrokeIcon icon;
  final AppViz viz;

  const _IconBadge({required this.icon, required this.viz});

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return Container(
      width: scaleW(36),
      height: scaleW(36),
      decoration: BoxDecoration(
        color: viz.base.withValues(alpha: s.isDark ? 0.18 : 0.12),
        borderRadius: AppTheme.metrics.radiusControl,
      ),
      child: Center(
        child: DrawIcon(icon, size: scaleW(19), color: viz.base),
      ),
    );
  }
}

/// 与概览指标卡一致的静态表面，悬停反馈由外层统一处理。
class AppCardSurface extends StatefulWidget {
  final Widget child;

  const AppCardSurface({super.key, required this.child});

  @override
  State<AppCardSurface> createState() => _AppCardSurfaceState();
}

class _AppCardSurfaceState extends State<AppCardSurface> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: AppMotion.base,
        transform: Matrix4.translationValues(0, _hovered ? -2 : 0, 0),
        decoration: AppCard.glassDecoration(
          context,
          borderRadius: AppTheme.metrics.radiusCard,
          borderColor: _hovered ? s.borderStrong : null,
          lifted: _hovered,
        ),
        child: widget.child,
      ),
    );
  }
}
