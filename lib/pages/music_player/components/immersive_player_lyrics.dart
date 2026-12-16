part of 'immersive_player_screen.dart';

/// 歌词面板（沉浸式播放器内使用）
class _LyricsPanel extends StatefulWidget {
  final MusicPlayerViewModel viewModel;
  const _LyricsPanel({required this.viewModel});

  @override
  State<_LyricsPanel> createState() => _LyricsPanelState();
}

class _LyricsPanelState extends State<_LyricsPanel> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToIndex(int index) {
    if (!_scrollController.hasClients) return;
    // 行高必须和 ListView 的 itemExtent 取同一个 token，否则高亮行会越滚越偏
    final itemHeight = AppTheme.metrics.kSpace48;
    final targetOffset =
        (index * itemHeight) - (_scrollController.position.viewportDimension / 2) +
            (itemHeight / 2);
    final clamped = targetOffset.clamp(0.0, _scrollController.position.maxScrollExtent);
    _scrollController.animateTo(
      clamped,
      duration: AppMotion.slow,
      curve: AppMotion.decelerate,
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final art = _onArt(context);
    return Obx(() {
      final lyrics = widget.viewModel.currentLyrics;
      final currentIndex = widget.viewModel.currentLyricIndex.value;
      final translatedLyrics = widget.viewModel.translatedLyrics;
      final isTranslating = widget.viewModel.isTranslatingLyrics.value;
      final hasTranslation = translatedLyrics.isNotEmpty && translatedLyrics.any((t) => t != null);

      // 当高亮索引变化时自动滚动
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (currentIndex >= 0) _scrollToIndex(currentIndex);
      });

      if (lyrics.isEmpty) {
        return Center(
          child: Text(
            '暂无歌词',
            style: AppTextStyles.body(context).copyWith(color: art.muted),
          ),
        );
      }

      return Column(
        children: [
          // 翻译按钮
          Padding(
            padding: EdgeInsets.symmetric(horizontal: m.kSpace24, vertical: m.kSpace4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (isTranslating)
                  Padding(
                    padding: EdgeInsets.only(right: m.kSpace8),
                    child: SizedBox(
                      width: m.iconSize14,
                      height: m.iconSize14,
                      child: CircularProgressIndicator(
                        strokeWidth: AppTheme.metrics.strokeRegular,
                        color: art.muted,
                      ),
                    ),
                  ),
                TextButton.icon(
                  onPressed: isTranslating ? null : widget.viewModel.translateLyrics,
                  // 这页恒压在深色 art 上，选中态用白色而不是强调色：
                  // 亮色主题的 accent 是深色，落在 art 上等于把按钮关掉。
                  icon: DrawIcon(StrokeIcons.translate,
                    size: m.iconSize16,
                    color: hasTranslation ? art.primary : art.muted,
                  ),
                  label: Text(
                    hasTranslation ? '显示原文' : '翻译为中文',
                    // 走 role 而不是裸 TextStyle：裸构造会丢掉 fontFamily，
                    // 中西文混排时这行会跳回系统字体。
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize12,
                      height: 1.2,
                      color: hasTranslation ? art.primary : art.muted,
                    ),
                  ),
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.symmetric(horizontal: m.kSpace8, vertical: m.kSpace2),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            ),
          ),
          // 歌词列表
          Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: m.kSpace24),
              child: ListView.builder(
                controller: _scrollController,
                // 封面区改成固定高度后，歌词面板比原来的全屏区矮很多：
                // 上下留白固定一档行高即可，按屏幕高度取 15% 会把首行推出视口。
                padding: EdgeInsets.symmetric(vertical: m.kSpace48),
                itemCount: lyrics.length,
                // 行高与 _scrollToIndex 的居中计算必须同一个值，否则高亮行会越滚越偏
                itemExtent: m.kSpace48,
                itemBuilder: (context, index) {
                  final isCurrent = index == currentIndex;
                  final track = lyrics[index];
                  final translated = index < translatedLyrics.length ? translatedLyrics[index] : null;
                  final displayText = (hasTranslation && translated != null) ? translated : track.title;
                  return GestureDetector(
                    onTap: () => widget.viewModel.seekTo(track.startMs.toInt()),
                    child: Center(
                      // 逐行淡入淡出而不是硬切：歌词高亮每隔几秒换一次，
                      // 瞬时切换在暗背景上会闪一下。动画时长走全局 AppMotion。
                      child: AnimatedDefaultTextStyle(
                        duration: AppMotion.base,
                        curve: AppMotion.standard,
                        style: AppTextStyles.body(context).copyWith(
                          color: isCurrent ? art.primary : art.faint,
                          fontSize: isCurrent ? m.fontSize18 : m.fontSize15,
                          fontWeight: isCurrent ? FontWeight.w600 : FontWeight.normal,
                        ),
                        child: Text(
                          displayText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      );
    });
  }
}
