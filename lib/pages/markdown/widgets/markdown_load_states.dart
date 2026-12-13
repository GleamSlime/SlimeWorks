import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';

/// Markdown 文档库首屏骨架，保留页面原有的安全区内边距。
class MarkdownLoadingSkeleton extends StatelessWidget {
  const MarkdownLoadingSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 600;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        compact ? AppTheme.metrics.kSpace12 : AppTheme.metrics.kSpace24,
        AppTheme.metrics.kSpace12 + MediaQuery.paddingOf(context).top,
        compact ? AppTheme.metrics.kSpace12 : AppTheme.metrics.kSpace24,
        AppTheme.metrics.kSpace16 + MediaQuery.paddingOf(context).bottom,
      ),
      child: ListSkeleton(
        itemCount: 9,
        leadingSize: AppTheme.metrics.iconSize40,
        padding: EdgeInsets.zero,
      ),
    );
  }
}

/// 尚无文档树数据时的首屏失败态。
class MarkdownInitialErrorView extends StatelessWidget {
  const MarkdownInitialErrorView({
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
      child: AsyncErrorView(error: error, onRetry: onRefresh),
    );
  }
}

/// 文档库操作中的行内错误；没有重试动作时只展示消息。
class MarkdownInlineError extends StatelessWidget {
  const MarkdownInlineError({super.key, required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return Container(
      margin: EdgeInsets.only(bottom: AppTheme.metrics.kSpace12),
      padding: EdgeInsets.symmetric(
        horizontal: AppTheme.metrics.kSpace12,
        vertical: AppTheme.metrics.kSpace8,
      ),
      decoration: BoxDecoration(
        color: s.danger.onContainer,
        borderRadius: AppTheme.metrics.radiusControl,
      ),
      child: Row(
        children: [
          Expanded(child: Text(message)),
          if (onRetry != null)
            TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}
