import 'dart:math' as math;

import 'package:html/dom.dart' as dom;

/// 跨页时为保留原始 class/样式而克隆的祖先容器标记。
const String kReaderPageAncestorAttribute = 'data-reader-page-ancestor';

/// 阅读器 HTML 块的唯一样式来源；本机、远程和分页测量测试共用。
///
/// 祖先容器只是跨页样式外壳，不能每个内容块都再产生一份 16px 下边距。
double readerHtmlBlockBottomMargin(String? tag, double fontSize) {
  if (tag == 'p') return math.max(fontSize, 16);
  if (tag == 'div') return 16;
  return 0;
}

Map<String, String>? readerHtmlBlockStyles(
  dom.Element element, {
  required double lineHeight,
  required double fontSize,
}) {
  final tag = element.localName;
  final bottomMargin = readerHtmlBlockBottomMargin(tag, fontSize);
  if (bottomMargin <= 0) return null;
  if (element.attributes.containsKey(kReaderPageAncestorAttribute)) {
    return {
      'display': 'block',
      'line-height': lineHeight.toStringAsFixed(2),
      'margin': '0',
      'padding': '0',
    };
  }
  return {
    'display': 'block',
    'line-height': lineHeight.toStringAsFixed(2),
    // 原先 p 的默认 1em 上边距与 16px 下边距在相邻段落间折叠为较大者。
    // 这里只保留一个等价的段后间距，分页估算才能与实际高度一致。
    'margin-top': '0',
    'margin-bottom': '${bottomMargin.toStringAsFixed(1)}px',
  };
}
