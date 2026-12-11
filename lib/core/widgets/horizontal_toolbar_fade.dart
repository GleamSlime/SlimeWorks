import 'package:material_ui/material_ui.dart';

/// 横向工具条的边缘渐隐提示。
///
/// 不缩小按钮、不拦截手势、不改变子节点顺序；仅在内容溢出且对应方向还能
/// 滚动时覆盖一小段渐变，提示窄屏用户继续横向滑动。
class HorizontalToolbarFade extends StatefulWidget {
  const HorizontalToolbarFade({
    super.key,
    required this.builder,
    this.fadeWidth = 18,
  });

  /// 使用组件内部创建的控制器构建横向滚动视图。
  final Widget Function(BuildContext context, ScrollController controller) builder;
  final double fadeWidth;

  @override
  State<HorizontalToolbarFade> createState() => _HorizontalToolbarFadeState();
}

class _HorizontalToolbarFadeState extends State<HorizontalToolbarFade> {
  final _controller = ScrollController();
  bool _showStart = false;
  bool _showEnd = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_update);
    WidgetsBinding.instance.addPostFrameCallback((_) => _update());
  }

  void _update() {
    if (!mounted || !_controller.hasClients) return;
    final position = _controller.position;
    final showStart = position.pixels > 0.5;
    final showEnd = position.pixels < position.maxScrollExtent - 0.5;
    if (showStart == _showStart && showEnd == _showEnd) return;
    setState(() {
      _showStart = showStart;
      _showEnd = showEnd;
    });
  }

  @override
  void dispose() {
    _controller.removeListener(_update);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final background = Theme.of(context).scaffoldBackgroundColor;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _update());
        return false;
      },
      child: Stack(
        children: [
          widget.builder(context, _controller),
          if (_showStart)
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: widget.fadeWidth,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [background, background.withValues(alpha: 0)],
                    ),
                  ),
                ),
              ),
            ),
          if (_showEnd)
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              width: widget.fadeWidth,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerRight,
                      end: Alignment.centerLeft,
                      colors: [background, background.withValues(alpha: 0)],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
