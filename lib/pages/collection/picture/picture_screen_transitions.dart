part of 'collection_picture_screen.dart';

extension _CollectionPictureScreenTransitions on _CollectionPictureScreenState {
  /// 把卡片点击时在根 Overlay 捕获的快照换算到切换区域局部坐标。
  (Rect, WidgetBuilder?)? _takeExpandOrigin() {
    final snapshot = ExpandableCardOrigin.take();
    if (snapshot == null) return null;
    final box = _switcherAreaKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return (
      box.globalToLocal(snapshot.rect.topLeft) & snapshot.rect.size,
      snapshot.cover,
    );
  }

  /// 读取松手瞬间的下拉位移并清零（只允许一次退出转场消费）。
  double _consumeExitPull() {
    final pull = _pendingExitPull;
    _pendingExitPull = 0;
    return pull;
  }

  Widget _buildExpandableSwitcher({
    required Widget pageContent,
    required String pageKey,
  }) {
    final inDetail = viewModel.isInDetail;
    return ExpandableInPageSurface(
      enabled: inDetail || viewModel.currentFolderId.value != null,
      // 层级切换时清零下拉状态，防止残留位移把新页面带成缩小状态。
      resetToken: pageKey,
      scrollController:
          (inDetail ? _detailScrollController : _scrollController) ??
          _scrollController,
      onDismiss: (pull) {
        _pendingExitPull = pull;
        _handleBack();
      },
      child: KeyedSubtree(
        key: _switcherAreaKey,
        child: AnimatedSwitcher(
          duration: AppMotion.base,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            fit: StackFit.expand,
            alignment: Alignment.topLeft,
            children: [...previousChildren, ?currentChild],
          ),
          transitionBuilder: (child, animation) {
            return MediaAnimatedSwitcherWrapper(
              animation: animation,
              navForward: _navForward,
              pageContentKey: _pageContentKey,
              expandOrigin: _navForward ? _expandOrigin : _collapseOrigin,
              expandCover: _navForward ? _expandCover : _collapseCover,
              exitStartPull: _exitStartPull,
              child: child,
            );
          },
          child: KeyedSubtree(key: ValueKey(pageKey), child: pageContent),
        ),
      ),
    );
  }
}
