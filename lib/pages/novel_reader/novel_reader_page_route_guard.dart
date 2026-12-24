part of 'novel_reader_page.dart';

extension _ReaderCurlRouteGuard on _NovelReaderPageState {
  /// 单页仿真翻页是否生效：此时左右边缘横滑是翻页手势，不能触发返回。
  bool _isCurlPageTurnActive(BuildContext context) {
    if (!_curlPageTurn || widget.floatingWindow) return false;
    if (!ReaderMobileLayout.supportsCurlPageTurn()) return false;
    final width = MediaQuery.sizeOf(context).width;
    if (!ReaderMobileLayout.usesMobileLayout(width)) return false;
    // 与 ReaderContent 双栏阈值一致：手机横屏宽度 >= 700 时改双栏普通翻页。
    return width < 700;
  }

  /// 退出阅读器：优先用所在 Navigator 出栈。
  ///
  /// 阅读器既可能由 GoRoute 打开，也可能被搜索页等手动 push 到根 Navigator 上；
  /// 只用 `context.pop()` 会在后一种情况下绕过手动路由。先问 Navigator 最稳。
  void _leaveReader(BuildContext ctx) {
    controller.flushProgress();
    if (widget.floatingWindow) {
      widget.onCloseFloatingWindow?.call();
      return;
    }
    if (_leaveScheduled) return;
    final navigator = Navigator.of(ctx);
    if (_isCurlPageTurnActive(ctx) && !_allowPop) {
      // 仿真翻页期间 PopScope 禁止系统侧滑返回；这里先解除拦截，下一帧再出栈。
      _leaveScheduled = true;
      _allowReaderPop();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _leaveScheduled = false;
        if (!mounted) return;
        if (navigator.canPop()) {
          navigator.pop();
          return;
        }
        _popReaderFallback();
      });
      return;
    }
    if (navigator.canPop()) {
      navigator.pop();
      return;
    }
    _popReaderFallback();
  }

  void _popReaderFallback() {
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/collection/library');
    }
  }

  Widget _wrapCurlPopScope(
    BuildContext context,
    Widget child,
    bool curlActive,
  ) {
    // 仿真翻页启用时屏蔽系统侧滑返回，横向边缘滑动全部交给卷曲翻页。
    return PopScope(
      canPop: _allowPop || !curlActive,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _leaveReader(context);
      },
      child: child,
    );
  }
}
