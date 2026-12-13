part of 'dashboard_ambient_cards.dart';

class _SettingsButton extends StatelessWidget {
  final VoidCallback onPressed;

  const _SettingsButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return IconButton(
      tooltip: '设置城市',
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      constraints: BoxConstraints(minWidth: m.kSpace32, minHeight: m.kSpace32),
      icon: DrawIcon(
        StrokeIcons.settings,
        size: m.iconSize16,
        color: AppSemantic.of(context).textTertiary,
      ),
    );
  }
}

/// 内容超高时只滚动自身，不压缩标题或整体缩小正文；正常高度下贴底排列。
class _AmbientContent extends StatelessWidget {
  final List<Widget> children;

  const _AmbientContent({required this.children});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: constraints.maxWidth,
              minHeight: constraints.maxHeight,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            ),
          ),
        );
      },
    );
  }
}

class _CardActions extends StatelessWidget {
  final bool compact;
  final VoidCallback onRetry;
  final VoidCallback onConfigure;

  const _CardActions({
    required this.compact,
    required this.onRetry,
    required this.onConfigure,
  });

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final style = TextButton.styleFrom(
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace8,
        vertical: EdgeInsets.zero.vertical,
      ),
      minimumSize: Size(0, compact ? m.kSpace32 : m.kSpace40),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: AppTextStyles.caption(context),
    );
    return Wrap(
      spacing: m.kSpace4,
      runSpacing: m.kSpace2,
      children: [
        TextButton(onPressed: onRetry, style: style, child: const Text('重试')),
        TextButton(
          onPressed: onConfigure,
          style: style,
          child: const Text('选择城市'),
        ),
      ],
    );
  }
}
