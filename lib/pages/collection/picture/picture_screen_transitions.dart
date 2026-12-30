part of 'collection_picture_screen.dart';

extension _CollectionPictureScreenTransitions on _CollectionPictureScreenState {
  /// 把卡片点击时在根 Overlay 捕获的矩形换算到切换区域局部坐标。
  Rect? _takeExpandOrigin() {
    final global = ExpandableCardOrigin.take();
    if (global == null) return null;
    final box = _switcherAreaKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    return box.globalToLocal(global.topLeft) & global.size;
  }

  Widget _buildExpandableSwitcher({
    required Widget pageContent,
    required String pageKey,
  }) {
    final inDetail = viewModel.isInDetail;
    return ExpandableInPageSurface(
      enabled: inDetail || viewModel.currentFolderId.value != null,
      scrollController:
          (inDetail ? _detailScrollController : _scrollController) ??
          _scrollController,
      onDismiss: _handleBack,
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
              expandOrigin: _expandOrigin,
              child: child,
            );
          },
          child: KeyedSubtree(key: ValueKey(pageKey), child: pageContent),
        ),
      ),
    );
  }
}
