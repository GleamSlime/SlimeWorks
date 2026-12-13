import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/app_error.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/core/widgets/empty_state.dart';
import 'package:slime_works/pages/ledger/components/ledger_shared.dart';
import 'package:slime_works/pages/ledger/components/ledger_tx_row_layout.dart';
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
                  _pills(m),
                  SizedBox(height: m.kSpace6),
                  SkeletonLine(height: m.kSpace40),
                ],
              )
            : Row(
                children: <Widget>[
                  Expanded(child: _pills(m)),
                  SizedBox(width: m.kSpace8),
                  SizedBox(
                    width: scaleW(200),
                    child: SkeletonLine(height: m.kSpace40),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _pills(ThemeMetrics m) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      child: Row(
        children: <Widget>[
          for (var i = 0; i < 6; i++) ...<Widget>[
            SkeletonLine(width: scaleW(i == 0 ? 88 : 64), height: m.kSpace32),
            SizedBox(width: m.kSpace6),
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
        itemCount: 7,
        itemBuilder: (context, index) {
          final hasSubtitle = index.isEven;
          return Column(
            children: <Widget>[
              if (index == 0)
                const _LedgerSkeletonDayHeader(
                  key: ValueKey('skeleton-ledger-day-header'),
                ),
              LedgerTxRowLayout(
                key: index < rowKeys.length ? rowKeys[index] : null,
                leading: const LedgerIconBadge(iconKey: '', income: false),
                title: SkeletonMask(
                  widthFactor: 0.58,
                  placeholder: LedgerRowText(
                    '流水名称占位',
                    style: AppTextStyles.rowTitle(context),
                  ),
                ),
                subtitle: hasSubtitle
                    ? SkeletonMask(
                        widthFactor: 0.78,
                        placeholder: LedgerRowText(
                          '类别 · 时间 · 账户',
                          style: AppTextStyles.caption(context),
                        ),
                      )
                    : const SizedBox.shrink(),
                trailing: SkeletonMask(
                  widthFactor: 1,
                  placeholder: LedgerAmountText(amount: 128.0, income: false),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _LedgerSkeletonDayHeader extends StatelessWidget {
  const _LedgerSkeletonDayHeader({super.key});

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
            placeholder: LedgerRowText('12月13日 周六', style: titleStyle),
          ),
          SizedBox(width: m.kSpace8),
          SkeletonMask(
            widthFactor: 1,
            placeholder: LedgerRowText('3 笔', style: captionStyle),
          ),
          const Spacer(),
          SkeletonMask(
            widthFactor: 1,
            placeholder: LedgerRowText(
              '收 128.00  支 64.00',
              style: captionStyle,
            ),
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
