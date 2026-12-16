import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/app_error.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/core/widgets/empty_state.dart';
import 'package:slime_works/pages/ledger/components/ledger_filter_controls.dart';
import 'package:slime_works/pages/ledger/components/ledger_shared.dart';
import 'package:slime_works/pages/ledger/components/ledger_tx_row_layout.dart';
import 'package:slime_works/pages/ledger/components/ledger_tx_tile.dart';
import 'package:slime_works/view_models/ledger/ledger_records_viewmodel.dart';

/// 首屏加载时的筛选条占位，断点、内边距和控件高度与真实筛选条一致。
class LedgerFilterBarSkeleton extends StatelessWidget {
  const LedgerFilterBarSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AppSkeleton(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          m.kSpace16,
          m.kSpace8,
          m.kSpace16,
          m.kSpace4,
        ),
        child: ledgerNarrow(context)
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _pills(),
                  SizedBox(height: m.kSpace6),
                  const LedgerRecordSearchField(placeholder: true),
                ],
              )
            : Row(
                children: <Widget>[
                  Expanded(child: _pills()),
                  SizedBox(width: m.kSpace8),
                  SizedBox(
                    width: scaleW(200),
                    child: const LedgerRecordSearchField(placeholder: true),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _pills() {
    const labels = <String>['全部时间', '收支', '类型', '账户', '类别', '标签'];
    const icons = <StrokeIcon>[
      StrokeIcons.calendarMonth,
      StrokeIcons.exchange,
      StrokeIcons.filterList,
      StrokeIcons.accountBalanceWallet,
      StrokeIcons.category,
      StrokeIcons.label,
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      child: Row(
        children: <Widget>[
          for (var i = 0; i < labels.length; i++) ...<Widget>[
            LedgerFilterPillPlaceholder(label: labels[i], icon: icons[i]),
            SizedBox(width: AppTheme.metrics.kSpace6),
          ],
        ],
      ),
    );
  }
}

/// 流水首屏骨架：保留行尾操作区的位置。
class LedgerRecordsSkeleton extends StatelessWidget {
  const LedgerRecordsSkeleton({super.key, this.rowKeys = const []});

  /// 测试或预览可逐行指定 key；正常列表不依赖 key。
  final List<Key> rowKeys;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AppSkeleton(
      child: ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        shrinkWrap: true,
        padding: EdgeInsets.fromLTRB(
          m.kSpace16,
          m.kSpace8,
          m.kSpace16,
          m.kSpace32,
        ),
        itemCount: 1,
        itemBuilder: (context, groupIndex) {
          // 只描述首屏可见的第一个分组。虚构第二个日期组会在真实数据返回后
          // 与实际分组位置冲突，反而造成可见跳动；超出首屏的行高不影响首屏。
          const rowCount = 6;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const _LedgerSkeletonDayHeader(
                key: ValueKey('skeleton-ledger-day-header'),
                // 使用与真实日期相同的字符类型，避免不同字体回退造成 1px 行高差。
                title: '12月13日',
                count: '8 笔',
              ),
              LedgerDayGroupCard(
                children: <Widget>[
                  for (var index = 0; index < rowCount; index++)
                    LedgerTxRowLayout(
                      key: index < rowKeys.length ? rowKeys[index] : null,
                      leading: const LedgerIconBadge(
                        iconKey: '',
                        income: false,
                      ),
                      title: SkeletonMask(
                        widthFactor: 0.58,
                        placeholder: LedgerRowText(
                          '流水名称占位',
                          style: AppTextStyles.rowTitle(context),
                        ),
                      ),
                      subtitle: SkeletonMask(
                        widthFactor: 0.78,
                        placeholder: LedgerRowText(
                          '类别 · 时间 · 账户',
                          style: AppTextStyles.caption(context),
                        ),
                      ),
                      trailing: SkeletonMask(
                        widthFactor: 1,
                        placeholder: LedgerAmountText(
                          amount: 128.0,
                          income: false,
                        ),
                      ),
                    ),
                ],
              ),
              SizedBox(height: m.kSpace12),
            ],
          );
        },
      ),
    );
  }
}

class _LedgerSkeletonDayHeader extends StatelessWidget {
  const _LedgerSkeletonDayHeader({
    super.key,
    required this.title,
    required this.count,
  });

  final String title;
  final String count;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final titleStyle = AppTextStyles.cardTitle(context);
    final captionStyle = AppTextStyles.caption(context);
    return Padding(
      padding: EdgeInsets.only(top: m.kSpace14, bottom: m.kSpace6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          SkeletonMask(
            widthFactor: 1,
            // 与 LedgerDayHeader 一样使用普通 Text，保持标题排版一致。
            placeholder: Text(title, style: titleStyle),
          ),
          SizedBox(width: m.kSpace8),
          SkeletonMask(
            widthFactor: 1,
            placeholder: Text(count, style: captionStyle),
          ),
          const Spacer(),
          SkeletonMask(
            widthFactor: 1,
            placeholder: Text('收 128.00  支 64.00', style: captionStyle),
          ),
        ],
      ),
    );
  }
}

/// 已有流水时，顶部提示刷新失败；不清空当前列表。
class LedgerRefreshError extends StatelessWidget {
  const LedgerRefreshError({
    super.key,
    required this.error,
    required this.onRetry,
  });

  final Object error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return ListLoadMoreFooter(
      hasMore: true,
      error: AppError.from(error).message,
      onRetry: onRetry,
    );
  }
}

/// 首屏读取失败，支持下拉和按钮重试。
class LedgerRecordsError extends StatelessWidget {
  const LedgerRecordsError({
    super.key,
    required this.error,
    required this.onRetry,
  });

  final Object error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return AppPullRefresh(
      onRefresh: onRetry,
      child: RefreshableEmptyView(
        onRefresh: onRetry,
        child: AsyncErrorView(error: error, onRetry: onRetry),
      ),
    );
  }
}

/// 无流水与筛选无结果使用不同文案。
class LedgerRecordsEmpty extends StatelessWidget {
  const LedgerRecordsEmpty({
    super.key,
    required this.isFiltered,
    required this.onRefresh,
  });

  final bool isFiltered;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    return AppPullRefresh(
      onRefresh: onRefresh,
      child: RefreshableEmptyView(
        onRefresh: onRefresh,
        child: EmptyState(
          title: isFiltered ? '没有符合条件的流水' : '还没有流水',
          icon: StrokeIcons.list,
        ),
      ),
    );
  }
}

/// 列表尾巴：还有多少笔、以及"这几项是本地筛的"那句实话
class LedgerListTail extends StatelessWidget {
  const LedgerListTail({super.key, required this.vm});

  final LedgerRecordsViewModel vm;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.only(top: m.kSpace12),
      child: Column(
        children: <Widget>[
          if (vm.hasClientFilters)
            Text(
              '类型/标签/金额这几项后端还没建列，是在已读到的 ${vm.items.length} 笔里筛的',
              style: AppTextStyles.caption(
                context,
              ).copyWith(color: s.textTertiary),
              textAlign: TextAlign.center,
            ),
          SizedBox(height: m.kSpace6),
          Obx(
            () => ListLoadMoreFooter(
              hasMore: vm.hasMore,
              loading: vm.loadingMore.value,
              error: vm.loadMoreError.value == null
                  ? null
                  : AppError.from(vm.loadMoreError.value).message,
              onRetry: vm.loadMore,
              endLabel: '共 ${vm.totalCount.value} 笔',
            ),
          ),
        ],
      ),
    );
  }
}
