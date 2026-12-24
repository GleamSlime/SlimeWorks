import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/common/animated_pill_tab_bar.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/dialogs/confirm_dialog.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/theme/app_viz.dart';
import 'package:slime_works/pages/ledger/components/ledger_charts.dart';
import 'package:slime_works/pages/ledger/components/ledger_shared.dart';
import 'package:slime_works/pages/ledger/components/ledger_tab_nav.dart';
import 'package:slime_works/pages/ledger/components/ledger_tx_tile.dart';
import 'package:slime_works/pages/ledger/components/ledger_tx_editor.dart';
import 'package:slime_works/pages/ledger/components/ledger_page_skeletons.dart';
import 'package:slime_works/pages/ledger/ledger_accounts_screen.dart';
import 'package:slime_works/pages/ledger/ledger_data_screen.dart';
import 'package:slime_works/pages/ledger/ledger_organize_screen.dart';
import 'package:slime_works/pages/ledger/ledger_pending_screen.dart';
import 'package:slime_works/pages/ledger/ledger_records_screen.dart';
import 'package:slime_works/pages/ledger/ledger_settings_screen.dart';
import 'package:slime_works/pages/ledger/ledger_stats_screen.dart';
import 'package:slime_works/pages/ledger/ledger_templates_screen.dart';
import 'package:slime_works/pages/ledger/models/ledger_models.dart';
import 'package:slime_works/view_models/ledger/ledger_viewmodel.dart';

/// 流水账单页：概览 + 明细/统计/待确认/账户/分类标签/模板定时/导入导出/设置 Tab。
class LedgerScreen extends BasePage<LedgerViewModel> {
  const LedgerScreen({super.key, this.initialTab = ''});

  /// 兼容旧路由重定向与深链传入的页签 id。
  final String initialTab;

  @override
  State<LedgerScreen> createState() => _LedgerScreenState();
}

class _LedgerScreenState extends BasePageState<LedgerViewModel, LedgerScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final Map<LedgerTab, GlobalKey> _tabKeys = {
    for (final tab in LedgerTab.values) tab: GlobalKey(),
  };

  @override
  bool get showAppBar => false;

  @override
  LedgerViewModel createViewModel() => LedgerViewModel();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: LedgerTab.values.length,
      vsync: this,
      initialIndex: LedgerTab.fromId(widget.initialTab).index,
      animationDuration: AppMotion.base,
    );
  }

  @override
  void didUpdateWidget(covariant LedgerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      final index = LedgerTab.fromId(widget.initialTab).index;
      if (index != _tabController.index) {
        _tabController.animateTo(
          index,
          duration: AppMotion.base,
          curve: AppMotion.standard,
        );
      }
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _selectTab(LedgerTab tab) {
    if (_tabController.index == tab.index) return;
    _tabController.animateTo(
      tab.index,
      duration: AppMotion.base,
      curve: AppMotion.standard,
    );
  }

  Future<void> _refreshActiveTab() async {
    final tab = LedgerTab.values[_tabController.index];
    if (tab == LedgerTab.overview) {
      await viewModel.reload();
      return;
    }
    final state = _tabKeys[tab]?.currentState;
    if (state is BasePageState) await state.fetchData();
  }

  Future<void> _onAddPressed() async {
    final tab = LedgerTab.values[_tabController.index];
    if (tab == LedgerTab.overview) {
      await _openEditor();
      return;
    }
    await ledgerQuickAdd(context);
    if (mounted) await _refreshActiveTab();
  }

  Future<void> _openEditor([LedgerTx? tx]) async {
    final edited = await showLedgerTxEditor(
      context,
      initial: tx,
      accounts: viewModel.accounts,
      categories: viewModel.categories,
    );
    if (edited == null || !mounted) return;
    var result = await viewModel.save(edited);
    if (result == LedgerSaveResult.duplicate && mounted) {
      final keep = await showConfirmDialog(
        context,
        title: '像是同一笔',
        message: '同一天、同账户上已经有一笔 ${formatLedgerAmount(edited.amount)} 的记录了，仍要记下来吗？',
        confirmLabel: '仍然记录',
      );
      if (!keep) return;
      result = await viewModel.save(edited, ignoreDuplicate: true);
    }
    if (result == LedgerSaveResult.saved && mounted) {
      AppFeedback.success('已记下一笔');
    }
  }

  @override
  Widget buildLoadingSkeleton(BuildContext context) =>
      const LedgerHomeSkeleton();

  @override
  Widget buildLoadingContent(BuildContext context) => _buildChrome(
        context,
        const EmbeddedScreenChrome(child: LedgerHomeSkeleton()),
      );

  @override
  Widget buildContent(BuildContext context) {
    return _buildChrome(
      context,
      TabBarView(
        controller: _tabController,
        physics: const NeverScrollableScrollPhysics(),
        children: <Widget>[
          KeepAliveTab(
            child: Builder(builder: (bodyContext) => Obx(() => _buildBody(bodyContext))),
          ),
          _embeddedTab(LedgerTab.records, LedgerRecordsScreen(key: _tabKeys[LedgerTab.records])),
          _embeddedTab(LedgerTab.stats, LedgerStatsScreen(key: _tabKeys[LedgerTab.stats])),
          _embeddedTab(LedgerTab.pending, LedgerPendingScreen(key: _tabKeys[LedgerTab.pending])),
          _embeddedTab(LedgerTab.accounts, LedgerAccountsScreen(key: _tabKeys[LedgerTab.accounts])),
          _embeddedTab(LedgerTab.organize, LedgerOrganizeScreen(key: _tabKeys[LedgerTab.organize])),
          _embeddedTab(LedgerTab.templates, LedgerTemplatesScreen(key: _tabKeys[LedgerTab.templates])),
          _embeddedTab(LedgerTab.data, LedgerDataScreen(key: _tabKeys[LedgerTab.data])),
          _embeddedTab(LedgerTab.settings, LedgerSettingsScreen(key: _tabKeys[LedgerTab.settings])),
        ],
      ),
    );
  }

  Widget _embeddedTab(LedgerTab tab, Widget child) {
    assert(child.key == _tabKeys[tab]);
    return KeepAliveTab(
      child: EmbeddedScreenChrome(child: child),
    );
  }

  Widget _buildChrome(BuildContext context, Widget child) {
    final m = AppTheme.metrics;
    return LedgerTabScope(
      selectTab: _selectTab,
      child: ScreenChrome(
        data: ScreenChromeData(
          title: '流水账',
          mobileBodyHandlesInsets: true,
          toolbar: AnimatedPillTabBar(
            controller: _tabController,
            items: <AnimatedPillTabItem>[
              for (final tab in LedgerTab.values)
                AnimatedPillTabItem(label: tab.label, icon: tab.icon),
            ],
          ),
          toolbarHeight: AnimatedPillTabBar.preferredHeight(context),
          actions: <Widget>[
            ToolIconButton(
              icon: StrokeIcons.refresh,
              tooltip: '刷新',
              onPressed: _refreshActiveTab,
            ),
            SizedBox(width: m.kSpace8),
            if (ledgerNarrow(context))
              ToolIconButton(icon: StrokeIcons.add, tooltip: '记一笔', onPressed: _onAddPressed)
            else
              Padding(
                padding: EdgeInsets.only(right: m.kSpace12),
                child: AnimatedButton(
                  onTap: _onAddPressed,
                  icon: StrokeIcons.add,
                  iconSize: m.iconSize16,
                  label: '记一笔',
                ),
              ),
          ],
        ),
        child: child,
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final m = AppTheme.metrics;
    final summary = viewModel.summary.value;
    // 月份条钉在空态外面：这个月空着不等于哪个月都空着，把它一起收进空态
    // 就等于告诉用户"没账可看"，而他其实只是站错了月份。
    return Column(
      children: <Widget>[
        Padding(
          padding: EdgeInsets.fromLTRB(
            m.kSpace16,
            m.kSpace8 + mobileTopInset(context),
            m.kSpace16,
            0,
          ),
          child: LedgerMonthStrip(
            monthLabel: viewModel.monthLabel,
            canGoNext: viewModel.canGoNextMonth,
            onPrevious: () => viewModel.shiftMonth(-1),
            onNext: () => viewModel.shiftMonth(1),
            onPickMonth: _pickMonth,
          ),
        ),
        Expanded(
          child: LedgerStateView(
            error: viewModel.errorMessage,
            empty: viewModel.recent.isEmpty && summary.count == 0,
            emptyTitle: '这个月还没有账',
            emptyIcon: StrokeIcons.creditCard,
            emptyAction: AnimatedButton(
              onTap: _openEditor,
              icon: StrokeIcons.add,
              iconSize: m.iconSize16,
              label: '记第一笔',
            ),
            child: ListView(
              padding: mobileContentPadding(
                context,
                EdgeInsets.fromLTRB(m.kSpace16, 0, m.kSpace16, m.kSpace32),
              ),
              children: <Widget>[
                SizedBox(height: m.kSpace12),
                _OverviewCard(
                  summary: summary,
                  dayRows: viewModel.dayRows,
                  topCategories: viewModel.topCategories,
                ),
                if (viewModel.pendingCount.value > 0) ...[
                  SizedBox(height: m.kSpace12),
                  _PendingBanner(
                    count: viewModel.pendingCount.value,
                    onTap: () => _selectTab(LedgerTab.pending),
                  ),
                ],
                SizedBox(height: m.kSpace20),
                SectionHeader(
                  title: '最近流水',
                  trailing: TextButton(
                    onPressed: () => _selectTab(LedgerTab.records),
                    child: const Text('全部流水'),
                  ),
                ),
                AppCard(
                  padding: EdgeInsets.symmetric(horizontal: m.kSpace16, vertical: m.kSpace6),
                  child: Column(
                    children: <Widget>[
                      for (final tx in viewModel.recent)
                        LedgerTxTile(
                          tx: tx,
                          onTap: () => _openEditor(tx),
                          onLongPress: () => _confirmDelete(tx),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _pickMonth() async {
    final now = DateTime.now();
    final parts = viewModel.month.value.split('-');
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(int.parse(parts.first), int.parse(parts.last), 1),
      firstDate: DateTime(now.year - 10),
      lastDate: now,
    );
    if (picked != null) await viewModel.goToMonth(ledgerMonthOf(picked));
  }

  Future<void> _confirmDelete(LedgerTx tx) async {
    final ok = await showConfirmDialog(
      context,
      title: '删除这笔？',
      message: '${tx.merchant.isEmpty ? tx.note : tx.merchant}  ¥${formatLedgerAmount(tx.amount)}',
      confirmLabel: '删除',
    );
    if (ok) await viewModel.deleteTx(tx.id);
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    required this.summary,
    required this.dayRows,
    required this.topCategories,
  });

  final LedgerSummary summary;
  final List<LedgerDayRow> dayRows;
  final List<LedgerCategoryRow> topCategories;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final viz = AppVizSet.of(context);
    final m = AppTheme.metrics;
    final byDate = <String, LedgerDayRow>{
      for (final row in dayRows) row.billDate: row,
    };
    final groups = <LedgerBarGroup>[
      for (final day in ledgerMonthDays(summary.month))
        LedgerBarGroup(
          label: day.substring(8),
          income: byDate[day]?.income ?? 0,
          expense: byDate[day]?.expense ?? 0,
        ),
    ];

    final headline = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('本月结余', style: AppTextStyles.overline(context)),
        SizedBox(height: m.kSpace4),
        Text(
          '¥${formatLedgerAmount(summary.net.abs())}',
          // 大数字走墨色（§2.1 的 textPrimary 档），负数才用状态红报"不好"。
          // 原来这里吃的是 `viz.lagoon.base`——那是图表系列身份色，实测压在卡上只有
          // 1.4:1，整页最该看清的那串数反而是最淡的。
          style: AppTextStyles.metric(context).copyWith(
            color: summary.net < 0 ? s.danger.color : s.textPrimary,
          ),
        ),
        SizedBox(height: m.kSpace4),
        Text(
          summary.net < 0 ? '支出超过了收入' : '${summary.count} 笔流水',
          style: AppTextStyles.caption(context),
        ),
      ],
    );

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // 窄屏放不下"结余 + 两列金额"同一行：收支各占半宽挪到第二行，
          // 否则这一行的固定部分就把卡片宽度顶爆
          if (ledgerNarrow(context))
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                headline,
                SizedBox(height: m.kSpace12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: _MiniAmount(label: '收入', value: summary.monthIncome, income: true),
                      ),
                    ),
                    SizedBox(width: m.kSpace12),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: _MiniAmount(label: '支出', value: summary.monthExpense, income: false),
                      ),
                    ),
                  ],
                ),
              ],
            )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(child: headline),
                SizedBox(width: m.kSpace16),
                _MiniAmount(label: '收入', value: summary.monthIncome, income: true),
                SizedBox(width: m.kSpace16),
                _MiniAmount(label: '支出', value: summary.monthExpense, income: false),
              ],
            ),
          SizedBox(height: m.kSpace16),
          Text('每日支出', style: AppTextStyles.caption(context)),
          SizedBox(height: m.kSpace6),
          SizedBox(
            // 轴标签要从这份高度里切走一截，给得太抠就只剩一根细条能长柱子
            height: ledgerNarrow(context) ? m.kSpace56 : m.kSpace56 * 2,
            child: LedgerBarChart(groups: groups),
          ),
          if (topCategories.isNotEmpty) ...[
            SizedBox(height: m.kSpace16),
            const AppDivider(),
            SizedBox(height: m.kSpace12),
            for (final row in topCategories.take(5))
              Padding(
                padding: EdgeInsets.only(bottom: m.kSpace10),
                child: _CategoryShare(
                  row: row,
                  total: summary.monthExpense,
                  tint: viz.lagoon.base,
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _MiniAmount extends StatelessWidget {
  const _MiniAmount({required this.label, required this.value, required this.income});

  final String label;
  final double value;
  final bool income;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: <Widget>[
        Text(label, style: AppTextStyles.overline(context)),
        SizedBox(height: m.kSpace4),
        Text(
          '¥${formatLedgerAmount(value)}',
          style: AppTextStyles.cardTitle(context).copyWith(
            fontSize: m.fontSize16,
            color: income ? s.success.color : s.textPrimary,
          ),
        ),
      ],
    );
  }
}

/// 分类占比的一行：名字 + 金额 + 一条按比例充能的细条
class _CategoryShare extends StatelessWidget {
  const _CategoryShare({required this.row, required this.total, required this.tint});

  final LedgerCategoryRow row;
  final double total;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final share = total <= 0 ? 0.0 : (row.total / total).clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                row.categoryName.isEmpty ? '未分类' : row.categoryName,
                style: AppTextStyles.rowTitle(context),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              '${(share * 100).toStringAsFixed(0)}%',
              style: AppTextStyles.caption(context).copyWith(color: tint),
            ),
            SizedBox(width: m.kSpace8),
            Text('¥${formatLedgerAmount(row.total)}', style: AppTextStyles.body(context)),
          ],
        ),
        SizedBox(height: m.kSpace6),
        LayoutBuilder(
          builder: (context, box) => Stack(
            children: <Widget>[
              Container(
                height: m.kSpace4,
                decoration: BoxDecoration(
                  color: s.surfaceHover,
                  borderRadius: m.radiusPill,
                ),
              ),
              FractionallySizedBox(
                widthFactor: share,
                child: Container(
                  height: m.kSpace4,
                  decoration: BoxDecoration(color: tint, borderRadius: m.radiusPill),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PendingBanner extends StatelessWidget {
  const _PendingBanner({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return AppCard(
      onTap: onTap,
      borderColor: s.warning.containerBorder,
      color: s.warning.container,
      padding: EdgeInsets.symmetric(horizontal: m.kSpace16, vertical: m.kSpace12),
      child: Row(
        children: <Widget>[
          DrawIcon(StrokeIcons.mail, size: m.iconSize18, color: s.warning.color),
          SizedBox(width: m.kSpace12),
          Expanded(
            child: Text(
              '有 $count 笔邮件账单等你确认',
              style: AppTextStyles.body(context).copyWith(color: s.warning.onContainer),
            ),
          ),
          DrawIcon(StrokeIcons.chevronRight, size: m.iconSize16, color: s.warning.color),
        ],
      ),
    );
  }
}
