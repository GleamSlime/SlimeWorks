import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/widgets/privacy_content.dart';

/// 外壳顶栏（移动 AppBar / 桌面顶栏）里的标题文字。
///
/// 字号、字重、颜色全部继承所在外壳提供的 `DefaultTextStyle`，
/// 页面传 `titleWidget` 时统一用它，避免各页手写 14/15/16 导致同一列标题大小不一。
class ScreenChromeTitleText extends StatelessWidget {
  const ScreenChromeTitleText(this.text, {super.key, this.maxLines = 1});

  final String text;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return PrivateText(
      text,
      maxLines: maxLines,
      style: DefaultTextStyle.of(context).style,
    );
  }
}
