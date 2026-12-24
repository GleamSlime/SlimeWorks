import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/app_error.dart';
import 'package:slime_works/core/widgets/empty_state.dart';

/// 首屏加载超过该时长后显示骨架，避免快速请求也闪一下动画。
const Duration kSkeletonDelay = Duration(milliseconds: 180);

class DelayedSkeleton extends StatefulWidget {
  const DelayedSkeleton({
    super.key,
    required this.builder,
    this.delay = kSkeletonDelay,
  });

  final WidgetBuilder builder;
  final Duration delay;

  @override
  State<DelayedSkeleton> createState() => _DelayedSkeletonState();
}

class _DelayedSkeletonState extends State<DelayedSkeleton> {
  Timer? _timer;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.delay, () {
      if (mounted) setState(() => _visible = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _visible ? widget.builder(context) : const SizedBox.expand();
}

/// 网络/服务异常的统一展示。已有列表数据时应使用非遮挡的错误条，而不是整页替换。
class AsyncErrorView extends StatelessWidget {
  const AsyncErrorView({
    super.key,
    required this.error,
    this.onRetry,
    this.compact = false,
    this.title,
  });

  final Object error;
  final VoidCallback? onRetry;
  final bool compact;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final appError = AppError.from(error);
    final (icon, heading) = switch (appError.kind) {
      AppErrorKind.offline => (StrokeIcons.wifiFind, '当前网络不可用'),
      AppErrorKind.timeout => (StrokeIcons.accessTime, '加载时间有点长'),
      AppErrorKind.unauthorized => (StrokeIcons.lock, '需要重新验证访问权限'),
      AppErrorKind.busy => (StrokeIcons.cloudSync, '服务暂时繁忙'),
      AppErrorKind.notFound => (StrokeIcons.inbox, '内容不存在'),
      _ => (StrokeIcons.errorOutline, '内容加载失败'),
    };
    final description = switch (appError.kind) {
      AppErrorKind.offline => appError.message,
      AppErrorKind.timeout => appError.message,
      _ => appError.message,
    };
    return EmptyState(
      title: title ?? heading,
      description: description,
      icon: icon,
      compact: compact,
      action: onRetry == null
          ? null
          : AnimatedButton(
              onTap: onRetry,
              icon: StrokeIcons.refresh,
              iconSize: m.iconSize18,
              label: appError.retryable ? '重新加载' : '检查设置',
            ),
    );
  }
}

/// 已有内容上方的非遮挡错误提示；统一脱敏，不展示原始 URL/路径/凭据。
class AsyncInlineError extends StatelessWidget {
  const AsyncInlineError({
    super.key,
    required this.error,
    this.onRetry,
    this.margin,
  });

  final Object error;
  final VoidCallback? onRetry;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final appError = AppError.from(error);
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    return Container(
      margin: margin ?? EdgeInsets.only(bottom: metrics.kSpace12),
      padding: EdgeInsets.symmetric(
        horizontal: metrics.kSpace16,
        vertical: metrics.kSpace8,
      ),
      decoration: BoxDecoration(
        color: semantic.danger.container,
        borderRadius: metrics.radius12,
        border: Border.all(color: semantic.danger.containerBorder),
      ),
      child: Row(
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: metrics.iconSize18,
            color: semantic.danger.color,
          ),
          SizedBox(width: metrics.kSpace12),
          Expanded(
            child: Text(
              appError.message,
              style: AppTextStyles.role(
                context,
                fontSize: metrics.fontSize13,
                color: semantic.danger.color,
                height: 1.4,
              ),
            ),
          ),
          if (onRetry != null)
            TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}

/// 列表底部状态：加载更多、失败重试、没有更多。
class ListLoadMoreFooter extends StatelessWidget {
  const ListLoadMoreFooter({
    super.key,
    required this.hasMore,
    this.loading = false,
    this.error,
    this.onRetry,
    this.endLabel = '已经到底了',
  });

  final bool hasMore;
  final bool loading;
  final String? error;
  final VoidCallback? onRetry;
  final String endLabel;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final theme = Theme.of(context);
    if (error != null) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: m.kSpace12, horizontal: m.kSpace20),
        child: Column(
          children: [
            Text(
              error!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            TextButton.icon(
              onPressed: onRetry,
              icon: Icon(Icons.refresh_rounded, size: m.iconSize16),
              label: const Text('重试加载'),
            ),
          ],
        ),
      );
    }
    if (loading) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: m.kSpace18),
        child: Center(
          child: SizedBox(
            width: m.kSpace20,
            height: m.kSpace20,
            child: CircularProgressIndicator(strokeWidth: m.strokeRegular),
          ),
        ),
      );
    }
    if (!hasMore) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: m.kSpace18),
        child: Center(
          child: Text(
            endLabel,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
        ),
      );
    }
    return SizedBox(height: m.kSpace12);
  }
}
