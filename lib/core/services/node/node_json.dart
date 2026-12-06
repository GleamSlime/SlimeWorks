/// 节点动态 JSON 的统一读取入口。
///
/// 节点会把部分 u64 编码成字符串，调用方不能直接把 dynamic 转成 num/int/bool。
abstract final class NodeJson {
  static Map<String, dynamic> asMap(dynamic value) {
    if (value is Map) return Map<String, dynamic>.from(value);
    return const <String, dynamic>{};
  }

  static List<Map<String, dynamic>> mapList(dynamic value) {
    if (value is! List) return const <Map<String, dynamic>>[];
    return value.whereType<Map>().map(Map<String, dynamic>.from).toList(growable: false);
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
