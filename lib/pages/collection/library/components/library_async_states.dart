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
///
/// 与真实网格共用同一套 `maxCrossAxisExtent` / 比例 / 间距 / 安全区 padding，
/// 并按真实书籍卡与文件夹卡的结构排布封面、标题、作者、进度与操作入口。
class LibraryGridSkeleton extends StatelessWidget {
  const LibraryGridSkeleton({super.key, this.itemCount = 12});

  final int itemCount;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AppSkeleton(
      child: GridView.builder(
        key: const ValueKey('library-grid-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        padding: mobileContentPadding(
          context,
          EdgeInsets.all(m.kSpace12),
        ),
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: scaleW(200),
          childAspectRatio: 0.65,
          mainAxisSpacing: m.kSpace12,
          crossAxisSpacing: m.kSpace12,
        ),
        itemCount: itemCount,
        itemBuilder: (context, index) {
          // 真实列表混排文件夹与书籍：每 4 项放 1 个文件夹骨架，
          // 两种卡片共用同一个网格槽位、圆角与间距。
          return index % 4 == 3
              ? const _LibraryFolderCardSkeleton()
              : const _LibraryBookCardSkeleton();
        },
      ),
    );
  }
}

/// 书库书籍卡骨架：整卡封面 + 右上格式/体积标签 + 左上收藏入口 +
/// 底部磨砂栏里的标题、作者、阅读进度与格式说明。
class _LibraryBookCardSkeleton extends StatelessWidget {
  const _LibraryBookCardSkeleton();

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      key: const ValueKey('library-book-card-skeleton'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: s.surface,
        borderRadius: m.radius8,
        border: Border.all(color: s.hairline),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const SkeletonLine(
            width: double.infinity,
            height: double.infinity,
            radius: BorderRadius.zero,
          ),
          // 左上收藏入口
          Positioned(
            top: scaleW(8),
            left: scaleW(8),
            child: SkeletonCircle(size: scaleW(22)),
          ),
          // 右上体积 + 格式标签
          Positioned(
            top: scaleW(8),
            right: scaleW(8),
            child: Row(
              children: [
                SkeletonLine(
                  width: scaleW(34),
                  height: scaleW(18),
                  radius: m.radius12,
                ),
                SizedBox(width: m.kSpace4),
                SkeletonLine(
                  width: scaleW(28),
                  height: scaleW(18),
                  radius: m.radius12,
                ),
              ],
            ),
          ),
          // 底部信息栏：标题、作者、阅读进度条、格式/进度说明
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              height: scaleW(70),
              padding: EdgeInsets.symmetric(
                horizontal: scaleW(8),
                vertical: scaleW(8),
              ),
              color: s.scrim.withAlpha(36),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonLine(width: scaleW(112), height: m.fontSize13),
                  SizedBox(height: scaleW(4)),
                  SkeletonLine(width: scaleW(72), height: m.fontSize11),
                  const Spacer(),
                  SkeletonLine(
                    width: double.infinity,
                    height: scaleW(3),
                    radius: m.radiusPill,
                  ),
                  SizedBox(height: scaleW(6)),
                  Row(
                    children: [
                      SkeletonLine(width: scaleW(28), height: m.fontSize9),
                      SizedBox(width: scaleW(8)),
                      SkeletonLine(width: scaleW(44), height: m.fontSize9),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 书库文件夹卡骨架：封面九宫格底、居中文件夹图标与名称/数量、
/// 右上更多操作入口。
class _LibraryFolderCardSkeleton extends StatelessWidget {
  const _LibraryFolderCardSkeleton();

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      key: const ValueKey('library-folder-card-skeleton'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: s.surface,
        borderRadius: m.radius8,
        border: Border.all(color: s.hairline),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const SkeletonLine(
            width: double.infinity,
            height: double.infinity,
            radius: BorderRadius.zero,
          ),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SkeletonLine(
                  width: scaleW(56),
                  height: scaleW(56),
                  radius: m.radius12,
                ),
                SizedBox(height: m.kSpace8),
                SkeletonLine(width: scaleW(84), height: m.fontSize11),
                SizedBox(height: m.kSpace4),
                SkeletonLine(width: scaleW(32), height: m.fontSize9),
              ],
            ),
          ),
          // 悬停更多操作入口
          Positioned(
            top: m.kSpace4,
            right: m.kSpace4,
            child: SkeletonCircle(size: scaleW(22)),
          ),
        ],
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
    this.includeTopInset = true,
  });

  final NovelLibraryViewModel viewModel;
  final Object? initializationError;
  final VoidCallback onRetry;

  /// 顶栏高度是否由错误条自己让出；根页签等固定头部已统一让出时传 false。
  final bool includeTopInset;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final message = viewModel.visibleRemoteErrorMessage;
      final localError = viewModel.libraryLoadError;
      final initError = initializationError;
      if (!viewModel.hasLibraryData ||
          (message.isEmpty && localError == null && initError == null)) {
        return const SizedBox.shrink();
      }
      return Padding(
        // 正文延伸到顶栏背后时，错误条同样要让开顶栏高度。
        padding: EdgeInsets.only(
          top: includeTopInset ? MediaQuery.paddingOf(context).top : 0,
        ),
        child: ErrorBanner(
          message: initError != null
              ? AppError.from(initError).message
              : message.isNotEmpty
              ? AppError.from(StateError(message)).message
              : AppError.from(localError).message,
          onRetry: onRetry,
        ),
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
