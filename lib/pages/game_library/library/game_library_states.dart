import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/common/error_banner.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/app_error.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/view_models/game_library/game_library_library_viewmodel.dart';

const double kGameGridMinItemWidth = 180;
const double kGameGridAspectRatio = 0.62;

int gameGridCrossAxisCount(double width) =>
    (width / kGameGridMinItemWidth).floor().clamp(2, 8);

/// 游戏网格首屏骨架，列数和真实网格保持一致。
class GameLibraryGridSkeleton extends StatelessWidget {
  const GameLibraryGridSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        return GridSkeleton(
          crossAxisCount: gameGridCrossAxisCount(constraints.maxWidth),
          childAspectRatio: kGameGridAspectRatio,
          padding: EdgeInsets.all(AppTheme.metrics.kSpace16),
          spacing: AppTheme.metrics.kSpace12,
        );
      },
    );
  }
}

/// 已有内容上方的读取错误条，重试失败后由页面错误状态继续展示。
class GameLoadErrorBanner extends StatelessWidget {
  const GameLoadErrorBanner({
    super.key,
    required this.error,
    required this.onRetry,
  });

  final Object error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppTheme.metrics.kSpace16,
        AppTheme.metrics.kSpace12,
        AppTheme.metrics.kSpace16,
        0,
      ),
      child: ErrorBanner(
        message: AppError.from(error).message,
        onRetry: onRetry,
      ),
    );
  }
}

/// 筛选无结果与首屏读取失败共用的空态区域。
class GameLibraryEmptyState extends StatelessWidget {
  const GameLibraryEmptyState({
    super.key,
    required this.hasFilter,
    required this.loadError,
    required this.hasGames,
    required this.onRetry,
  });

  final bool hasFilter;
  final Object? loadError;
  final bool hasGames;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final String emptyTitle = hasFilter ? '没有匹配的游戏' : '游戏库还是空的';
    final String emptyDescription = hasFilter
        ? '试试调整搜索关键词或筛选条件。'
        : '点击右上角「添加游戏」开始迁移。';
    final bool showErrorPage = loadError != null && !hasGames;
    return Column(
      children: <Widget>[
        // 库里仍有数据、只是当前筛选结果为空时，读取失败用非遮挡错误条提示。
        if (loadError != null && hasGames)
          GameLoadErrorBanner(error: loadError!, onRetry: onRetry),
        Expanded(
          child: AppPullRefresh(
            onRefresh: onRetry,
            child: RefreshableEmptyView(
              onRefresh: onRetry,
              child: AsyncErrorView(
                error: showErrorPage ? loadError! : emptyDescription,
                title: showErrorPage ? null : emptyTitle,
                onRetry: onRetry,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 选中游戏后的批量操作条。
class GameSelectionBar extends StatelessWidget {
  const GameSelectionBar({
    super.key,
    required this.viewModel,
    required this.onRefreshMetadata,
    required this.onDelete,
  });

  final GameLibraryViewModel viewModel;
  final VoidCallback onRefreshMetadata;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return Obx(() {
      final int count = viewModel.selectedIds.length;
      if (count == 0) {
        return const SizedBox.shrink();
      }
      return Material(
        color: s.accentContainer,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: AppTheme.metrics.kSpace16,
            vertical: AppTheme.metrics.kSpace8,
          ),
          child: Row(
            children: <Widget>[
              Text(
                '已选 $count 个游戏',
                style: AppTextStyles.role(
                  context,
                  fontSize: AppTheme.metrics.fontSize13,
                  weight: FontWeight.w600,
                  color: s.textSecondary,
                ),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: viewModel.selectAll,
                icon: DrawIcon(
                  StrokeIcons.selectAll,
                  size: AppTheme.metrics.iconSize18,
                ),
                label: Text(
                  viewModel.selectedIds.length == viewModel.filteredGames.length
                      ? '取消全选'
                      : '全选',
                ),
              ),
              SizedBox(width: AppTheme.metrics.kSpace8),
              OutlinedButton.icon(
                onPressed: onRefreshMetadata,
                icon: DrawIcon(
                  StrokeIcons.cloudDownload,
                  size: AppTheme.metrics.iconSize18,
                ),
                label: const Text('刷新元数据'),
              ),
              SizedBox(width: AppTheme.metrics.kSpace8),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: s.danger.color),
                onPressed: onDelete,
                icon: DrawIcon(
                  StrokeIcons.deleteOutline,
                  size: AppTheme.metrics.iconSize18,
                ),
                label: const Text('批量删除'),
              ),
              SizedBox(width: AppTheme.metrics.kSpace8),
              IconButton(
                onPressed: viewModel.clearSelection,
                icon: DrawIcon(StrokeIcons.close),
                tooltip: '取消选择',
              ),
            ],
          ),
        ),
      );
    });
  }
}
