import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// 统一下拉刷新。内容不足一屏时仍可下拉；桌面鼠标拖动由 ScrollConfiguration 开启。
class AppPullRefresh extends StatelessWidget {
  const AppPullRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.enabled = true,
  });

  final Future<void> Function() onRefresh;
  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!enabled ||
        context.getInheritedWidgetOfExactType<_AppPullRefreshScope>() != null) {
      return child;
    }
    return _AppPullRefreshScope(
      child: RefreshIndicator.adaptive(
        onRefresh: onRefresh,
        triggerMode: RefreshIndicatorTriggerMode.anywhere,
        child: child,
      ),
    );
  }
}

/// 空态组件和页面可能各自包一层刷新；内层直接复用外层手势，避免嵌套指示器。
class _AppPullRefreshScope extends InheritedWidget {
  const _AppPullRefreshScope({required super.child});

  @override
  bool updateShouldNotify(_AppPullRefreshScope oldWidget) => false;
}

/// 触底自动加载。放在滚动视图外层，监听深度为 0 的通知，避免内部横向列表误触发。
class AppLoadMore extends StatefulWidget {
  const AppLoadMore({
    super.key,
    required this.child,
    required this.onLoadMore,
    this.enabled = true,
    this.triggerDistance = 480,
  });

  final Widget child;
  final Future<void> Function() onLoadMore;
  final bool enabled;
  final double triggerDistance;

  @override
  State<AppLoadMore> createState() => _AppLoadMoreState();
}

class _AppLoadMoreState extends State<AppLoadMore> {
  bool _running = false;
  Timer? _retryCooldown;
  DateTime? _lastAttempt;

  bool _shouldLoad(ScrollNotification notification) {
    if (!widget.enabled || _running) return false;
    final metrics = notification.metrics;
    if (!metrics.hasContentDimensions || metrics.maxScrollExtent <= 0) {
      return false;
    }
    return metrics.pixels >= metrics.maxScrollExtent - widget.triggerDistance;
  }

  Future<void> _load() async {
    final now = DateTime.now();
    if (_lastAttempt != null &&
        now.difference(_lastAttempt!) < const Duration(milliseconds: 400)) {
      return;
    }
    _lastAttempt = now;
    _running = true;
    try {
      await widget.onLoadMore();
    } finally {
      _running = false;
    }
  }

  @override
  void dispose() {
    _retryCooldown?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.depth != 0) return false;
        if (notification is ScrollUpdateNotification ||
            notification is ScrollEndNotification ||
            notification is UserScrollNotification) {
          if (_shouldLoad(notification)) unawaited(_load());
        }
        return false;
      },
      child: widget.child,
    );
  }
}

/// 让没有 Scrollable 的空页面也能响应下拉重试。
class RefreshableEmptyView extends StatelessWidget {
  const RefreshableEmptyView({
    super.key,
    required this.child,
    required this.onRefresh,
  });

  final Widget child;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    return AppPullRefresh(
      onRefresh: onRefresh,
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: child,
            ),
          );
        },
      ),
    );
  }
}
