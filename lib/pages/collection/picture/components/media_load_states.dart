import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';

/// 媒体浏览首屏网格骨架。
class MediaGridLoadingSkeleton extends StatelessWidget {
  const MediaGridLoadingSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const GridSkeleton(crossAxisCount: 4, childAspectRatio: 0.82);
  }
}

/// 浏览态已有内容上方的加载错误条。
class MediaBrowseInlineError extends StatelessWidget {
  const MediaBrowseInlineError({
    super.key,
    required this.error,
    required this.onRetry,
  });

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return AsyncInlineError(
      error: error,
      onRetry: onRetry,
      margin: EdgeInsets.fromLTRB(
        AppTheme.metrics.kSpace12,
        0,
        AppTheme.metrics.kSpace12,
        AppTheme.metrics.kSpace8,
      ),
    );
  }
}
