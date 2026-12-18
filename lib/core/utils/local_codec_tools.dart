import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;

/// 本地小工具支持的哈希算法。
enum LocalHashAlgorithm { md5, sha1, sha256, sha512 }

extension LocalHashAlgorithmLabel on LocalHashAlgorithm {
  /// 界面展示用算法名。
  String get label => switch (this) {
        LocalHashAlgorithm.md5 => 'MD5',
        LocalHashAlgorithm.sha1 => 'SHA-1',
        LocalHashAlgorithm.sha256 => 'SHA-256',
        LocalHashAlgorithm.sha512 => 'SHA-512',
      };
}

/// 将文本按 UTF-8 编码后转为标准 Base64。
String encodeBase64Text(String input) {
  return base64Encode(utf8.encode(input));
}

/// 解码 Base64 文本；兼容 URL-safe 与缺失填充，非法输入抛出 FormatException。
String decodeBase64Text(String input) {
  final normalized = input
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll('-', '+')
      .replaceAll('_', '/');
  if (normalized.isEmpty) return '';
  final remainder = normalized.length % 4;
  if (remainder == 1) {
    throw const FormatException('Base64 长度非法');
  }
  final padded = remainder == 0 ? normalized : normalized + '=' * (4 - remainder);
  try {
    return utf8.decode(base64Decode(padded));
  } on FormatException catch (error) {
    throw FormatException('Base64 解码失败：${error.message}');
  }
}

/// 计算文本 UTF-8 字节的哈希十六进制摘要。
String computeHashText(String input, LocalHashAlgorithm algorithm) {
  final bytes = utf8.encode(input);
  return switch (algorithm) {
    LocalHashAlgorithm.md5 => crypto.md5.convert(bytes).toString(),
    LocalHashAlgorithm.sha1 => crypto.sha1.convert(bytes).toString(),
    LocalHashAlgorithm.sha256 => crypto.sha256.convert(bytes).toString(),
    LocalHashAlgorithm.sha512 => crypto.sha512.convert(bytes).toString(),
  };
}

/// 格式化 JSON 文本为两空格缩进。
String formatJsonText(String input) {
  return const JsonEncoder.withIndent('  ').convert(_decodeJson(input));
}

/// 压缩 JSON 文本为单行紧凑格式。
String minifyJsonText(String input) {
  return jsonEncode(_decodeJson(input));
}

Object? _decodeJson(String input) {
  if (input.trim().isEmpty) {
    throw const FormatException('请输入 JSON 内容');
  }
  try {
    return jsonDecode(input);
  } on FormatException catch (error) {
    throw FormatException('JSON 解析失败：${error.message}');
  }
}
