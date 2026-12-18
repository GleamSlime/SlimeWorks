import 'dart:convert';

/// 解码常见文本文件字节：支持 UTF-8/UTF-16 BOM，非法字节按 UTF-8 容错处理。
String decodeTextBytes(List<int> bytes) {
  if (bytes.isEmpty) return '';
  // UTF-8 BOM
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  // UTF-16 LE / BE BOM
  if (bytes.length >= 2) {
    final isLe = bytes[0] == 0xFF && bytes[1] == 0xFE;
    final isBe = bytes[0] == 0xFE && bytes[1] == 0xFF;
    if (isLe || isBe) {
      final data = bytes.sublist(2);
      final codeUnits = <int>[];
      for (var i = 0; i + 1 < data.length; i += 2) {
        final value = isLe
            ? data[i] | (data[i + 1] << 8)
            : (data[i] << 8) | data[i + 1];
        codeUnits.add(value);
      }
      return String.fromCharCodes(codeUnits);
    }
  }
  return utf8.decode(bytes, allowMalformed: true);
}

/// 去除文本首行可能残留的 BOM 字符。
String stripTextBom(String text) {
  if (text.startsWith('\uFEFF')) return text.substring(1);
  return text;
}
