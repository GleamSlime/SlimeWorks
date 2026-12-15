/// 节点动态 JSON 的统一读取入口。
///
/// 节点会把部分 u64 编码成字符串，调用方不能直接把 dynamic 转成 num/int/bool。
abstract final class NodeJson {
  static Map<String, dynamic> normalizeCamelCase(dynamic value) =>
      asMap(value, camelToSnake: true);

  static Map<String, dynamic> asMap(
    dynamic value, {
    bool camelToSnake = false,
  }) {
    if (value is! Map) return const <String, dynamic>{};
    final map = Map<dynamic, dynamic>.from(value);
    return camelToSnake ? _normalizeMap(map) : Map<String, dynamic>.from(value);
  }

  static List<Map<String, dynamic>> mapList(
    dynamic value, {
    bool camelToSnake = false,
  }) {
    if (value is! List) return const <Map<String, dynamic>>[];
    return value
        .whereType<Map>()
        .map((item) => asMap(item, camelToSnake: camelToSnake))
        .toList(growable: false);
  }

  /// 压缩模块使用 serde 默认的 camelCase，Dart 模型统一读 snake_case。
  /// 只规范化 key，不改变数值和字符串，避免各页面重复维护两套字段名。
  static Map<String, dynamic> _normalizeMap(Map<dynamic, dynamic> source) {
    final result = <String, dynamic>{};
    for (final entry in source.entries) {
      final key = entry.key.toString();
      final normalized = key.replaceAllMapped(
        RegExp('[A-Z]'),
        (match) => '_${match.group(0)!.toLowerCase()}',
      );
      final value = entry.value;
      if (value is Map) {
        result[normalized] = _normalizeMap(value);
      } else if (value is List) {
        result[normalized] = value
            .map((item) => item is Map ? _normalizeMap(item) : item)
            .toList(growable: false);
      } else {
        result[normalized] = value;
      }
    }
    return result;
  }

  static List<double> doubleList(dynamic value) {
    if (value is! List) return const <double>[];
    return value.map(doubleValue).toList(growable: false);
  }

  static List<String> stringList(dynamic value) {
    if (value is! List) return const <String>[];
    return value.map((item) => item?.toString() ?? '').toList(growable: false);
  }

  static int intValue(dynamic value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim()) ?? fallback;
    return fallback;
  }

  static double doubleValue(dynamic value, {double fallback = 0}) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim()) ?? fallback;
    return fallback;
  }

  static bool boolValue(dynamic value, {bool fallback = false}) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final normalized = value.trim().toLowerCase();
      if (normalized == 'true' || normalized == '1') return true;
      if (normalized == 'false' || normalized == '0') return false;
    }
    return fallback;
  }
}
