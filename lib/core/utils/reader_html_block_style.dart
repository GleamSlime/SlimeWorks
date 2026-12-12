import 'dart:convert';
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

/// 估算图片在正文宽度下的高度。EPUB 常只有 data URI 而没有 width/height，
/// 不能按宽度假定为正方形，否则长图所在页会明显超高并产生页内滚动。
double readerHtmlImageHeight(
  dom.Element image, {
  required double viewportWidth,
}) {
  double? parseLength(String? value, {bool percentWidth = false}) {
    if (value == null) return null;
    final match = RegExp(r'([0-9]+(?:\.[0-9]+)?)\s*(px|%)?').firstMatch(value);
    if (match == null) return null;
    final number = double.tryParse(match.group(1)!);
    if (number == null) return null;
    if (match.group(2) == '%') {
      return percentWidth ? viewportWidth * number / 100 : null;
    }
    return number;
  }

  final inline = image.attributes['style'] ?? '';
  final width = parseLength(
    image.attributes['width'] ??
        RegExp(
          r'(?:^|;)\s*width\s*:\s*([^;]+)',
          caseSensitive: false,
        ).firstMatch(inline)?.group(1),
    percentWidth: true,
  );
  final height = parseLength(
    image.attributes['height'] ??
        RegExp(
          r'(?:^|;)\s*height\s*:\s*([^;]+)',
          caseSensitive: false,
        ).firstMatch(inline)?.group(1),
  );
  if (height != null) return height.clamp(1.0, double.infinity);
  if (width != null) {
    final ratio = _embeddedImageAspectRatio(image.attributes['src']);
    if (ratio != null) return (width / ratio).clamp(1.0, double.infinity);
    return width.clamp(1.0, double.infinity);
  }
  final ratio = _embeddedImageAspectRatio(image.attributes['src']);
  return (viewportWidth / (ratio ?? 1)).clamp(1.0, double.infinity);
}

double? _embeddedImageAspectRatio(String? src) {
  if (src == null || !src.startsWith('data:image/')) return null;
  final comma = src.indexOf(',');
  if (comma < 0) return null;
  try {
    final end = math.min(src.length, comma + 512);
    final encodedLength = (end - comma - 1) ~/ 4 * 4;
    if (encodedLength < 16) return null;
    final header = base64Decode(
      src.substring(comma + 1, comma + 1 + encodedLength),
    );
    final size = _imageHeaderSize(header);
    return size == null || size.$1 <= 0 || size.$2 <= 0
        ? null
        : size.$1 / size.$2;
  } on FormatException {
    return null;
  }
}

(int, int)? _imageHeaderSize(List<int> bytes) {
  int u16(int offset) => (bytes[offset] << 8) | bytes[offset + 1];
  int u32(int offset) =>
      (bytes[offset] << 24) |
      (bytes[offset + 1] << 16) |
      (bytes[offset + 2] << 8) |
      bytes[offset + 3];
  if (bytes.length >= 24 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return (u32(16), u32(20));
  }
  if (bytes.length >= 10 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46) {
    return (bytes[6] | bytes[7] << 8, bytes[8] | bytes[9] << 8);
  }
  if (bytes.length >= 11 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    var offset = 2;
    while (offset + 9 < bytes.length) {
      if (bytes[offset] != 0xFF) {
        offset++;
        continue;
      }
      final marker = bytes[offset + 1];
      if (marker == 0xD9 || marker == 0xDA) break;
      if (marker >= 0xC0 &&
          marker <= 0xCF &&
          marker != 0xC4 &&
          marker != 0xC8 &&
          marker != 0xCC) {
        return (u16(offset + 7), u16(offset + 5));
      }
      final length = u16(offset + 2);
      if (length < 2) break;
      offset += length + 2;
    }
  }
  return null;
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
