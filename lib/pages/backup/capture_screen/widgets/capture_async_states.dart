import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';

/// 捕获页首屏加载骨架。
class CaptureLoadingView extends StatelessWidget {
  const CaptureLoadingView({super.key});

  @override
  Widget build(BuildContext context) {
    return const ListSkeleton(compact: true);
  }
}

/// 捕获页首屏加载失败；支持下拉刷新和重试。
class CaptureInitialErrorView extends StatelessWidget {
  const CaptureInitialErrorView({
    super.key,
    required this.error,
    required this.onRetry,
  });

  final Object error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return RefreshableEmptyView(
      onRefresh: onRetry,
      child: AsyncErrorView(error: error, onRetry: onRetry),
    );
  }
}

/// 已有捕获数据时显示的非遮挡错误条。
class CaptureInlineError extends StatelessWidget {
  const CaptureInlineError({
    super.key,
    required this.error,
    required this.onRetry,
    this.compact = false,
  });

  final Object error;
  final Future<void> Function() onRetry;

  /// 视频 Tab 与页面顶部使用不同的外边距。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final metrics = AppTheme.metrics;
    return Padding(
      padding: compact
          ? EdgeInsets.symmetric(
              horizontal: metrics.kSpace16,
              vertical: metrics.kSpace8,
            )
          : EdgeInsets.fromLTRB(
              metrics.kSpace16,
              metrics.kSpace8,
              metrics.kSpace16,
              0,
            ),
      child: AsyncInlineError(
        error: error,
        onRetry: onRetry,
        margin: EdgeInsets.zero,
      ),
    );
  }
}
