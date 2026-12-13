import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_theme.dart';

/// 流水行统一文本：强制 strut，避免不同文字/字体回落造成 1px 行高变化。
class LedgerRowText extends StatelessWidget {
  const LedgerRowText(
    this.data, {
    super.key,
    required this.style,
    this.maxLines = 1,
  });

  final String data;
  final TextStyle style;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return Text(
      data,
      style: style,
      strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// 流水行与首屏骨架共用的水平布局。
///
/// 标题/副标题通过 [title]、[subtitle] 传入：真实内容用 Text，骨架用同字号的
/// 占位层；图标和金额区仍走真实尺寸，避免加载完成后行高或右侧位置跳动。
class LedgerTxRowLayout extends StatelessWidget {
  const LedgerTxRowLayout({
    super.key,
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.trailing,
  });

  final Widget leading;
  final Widget title;
  final Widget subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: m.kSpace8),
      child: Row(
        children: <Widget>[
          leading,
          SizedBox(width: m.kSpace12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                title,
                SizedBox(height: m.kSpace2),
                subtitle,
              ],
            ),
          ),
          SizedBox(width: m.kSpace12),
          trailing,
        ],
      ),
    );
  }
}
