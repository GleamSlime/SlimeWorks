part of 'collection_picture_screen.dart';

extension _CollectionPictureScreenTransitions on _CollectionPictureScreenState {
  /// 把卡片点击时在根 Overlay 捕获的快照换算到切换区域局部坐标。
  (Rect, Widget?)? _takeExpandOrigin() {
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

  /// 预热目标页首屏封面（进入文件夹时调用）。
  ///
  /// 目标页的卡片此前从未展示过，封面首帧解码不提前做，转场交棒后
  /// 就是一段白底。provider 参数与 MediaCardCover 本地路径完全一致
  /// （localPreviewWidth 上限的 FileImage），命中同一份 ImageCache；
  /// 远程源按卡片实际布局宽度解码，预热宽度对不上缓存键，跳过。
  void _prewarmDestinationCovers() {
    final prefs = getIt.isRegistered<MediaPrefsService>()
        ? getIt.get<MediaPrefsService>()
        : null;
    final width = prefs?.localPreviewWidth.value ?? 480;
    for (final item in viewModel.visibleItems.take(12)) {
      final src = viewModel.browseCardData(item).coverSource;
      if (src == null || src.isEmpty || src.startsWith('http')) continue;
      precacheImage(
        ResizeImage.resizeIfNeeded(
          width > 0 ? width : null,
          null,
          FileImage(File(src)),
        ),
        context,
      );
    }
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
      // 当前页的进入卡片矩形（切换区域局部坐标）：下拉时页面朝它收拢，
      // 与退出转场共用同一行程常量，松手后无缝收进卡片。
      originRect: _pageOrigins[_pageContentKey]?.$1,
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
