import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/app_error.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/core/widgets/empty_state.dart';
import 'package:slime_works/view_models/ledger/ledger_records_viewmodel.dart';

/// 流水首屏骨架：保留行尾操作区的位置。
class LedgerRecordsSkeleton extends StatelessWidget {
  const LedgerRecordsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return ListSkeleton(
      leadingSize: m.iconSize40,
      hasTrailing: true,
      padding: EdgeInsets.fromLTRB(
        m.kSpace16,
        m.kSpace8,
        m.kSpace16,
        m.kSpace32,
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
