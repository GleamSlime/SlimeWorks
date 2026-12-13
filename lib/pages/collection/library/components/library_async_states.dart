import 'dart:async';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/common/error_banner.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/app_error.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

/// 书库封面网格首屏骨架。
class LibraryGridSkeleton extends StatelessWidget {
  const LibraryGridSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return GridSkeleton(
      crossAxisCount: (MediaQuery.sizeOf(context).width / scaleW(200))
          .floor()
          .clamp(2, 8),
      childAspectRatio: 0.65,
      padding: mobileContentPadding(
        context,
        EdgeInsets.all(AppTheme.metrics.kSpace12),
      ),
    );
  }
}

/// 已有书库内容上方的加载错误条。
class LibraryLoadErrorBanner extends StatelessWidget {
  const LibraryLoadErrorBanner({
    super.key,
    required this.viewModel,
    required this.initializationError,
    required this.onRetry,
  });

  final NovelLibraryViewModel viewModel;
  final Object? initializationError;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final message = viewModel.remoteErrorMessage.value;
      final localError = viewModel.libraryLoadError;
      final initError = initializationError;
      if (!viewModel.hasLibraryData ||
          (message.isEmpty && localError == null && initError == null)) {
        return const SizedBox.shrink();
      }
      return ErrorBanner(
        message: initError != null
            ? AppError.from(initError).message
            : message.isNotEmpty
            ? AppError.from(StateError(message)).message
            : AppError.from(localError).message,
        onRetry: onRetry,
      );
    });
  }
}

/// 无任何书库数据时的首屏失败态。
class LibraryInitialErrorView extends StatelessWidget {
  const LibraryInitialErrorView({
    super.key,
    required this.error,
    required this.onRefresh,
  });

  final Object error;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    return RefreshableEmptyView(
      onRefresh: onRefresh,
      child: AsyncErrorView(
        error: error,
        onRetry: () => unawaited(onRefresh()),
      ),
    );
  }
}

/// 书库为空时的展示；无本地数据时保留下拉刷新能力。
class LibraryEmptyView extends StatelessWidget {
  const LibraryEmptyView({
    super.key,
    required this.inFolder,
    required this.refreshable,
    required this.onRefresh,
  });

  final bool inFolder;
  final bool refreshable;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final empty = Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DrawIcon(
            inFolder ? StrokeIcons.folderOpen : StrokeIcons.libraryBooks,
            size: AppTheme.metrics.iconSize64,
            color: AppSemantic.of(context).textDisabled,
          ),
          SizedBox(height: AppTheme.metrics.kSpace16),
          Text(
            inFolder ? '此文件夹暂无书籍' : '书籍库为空，点击右上角添加书籍',
            style: AppTextStyles.body(
              context,
            ).copyWith(color: AppSemantic.of(context).textTertiary),
          ),
        ],
      ),
    );
    if (!refreshable) return empty;
    return AppPullRefresh(
      onRefresh: onRefresh,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: empty,
          ),
        ),
      ),
    );
  }
}
