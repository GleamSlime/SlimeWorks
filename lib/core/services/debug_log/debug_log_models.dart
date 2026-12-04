import 'dart:convert';

/// 调试日志级别；名称与节点查询约定一致。
enum DebugLogLevel { debug, info, warn, error }

extension DebugLogLevelX on DebugLogLevel {
  String get value => name;
}

/// 一条结构化客户端事件。序列化结果直接作为节点批次中的元素。
class DebugLogEvent {
  DebugLogEvent({
    required this.timestamp,
    required this.level,
    required this.category,
    required this.message,
    this.page,
    this.module,
    this.durationMs,
    this.error,
    this.stack,
    this.extra = const <String, Object?>{},
  });

  final DateTime timestamp;
  final DebugLogLevel level;
  final String category;
  final String message;
  final String? page;
  final String? module;
  final int? durationMs;
  final String? error;
  final String? stack;
  final Map<String, Object?> extra;

  Map<String, Object?> toJson() => <String, Object?>{
    'timestamp_ms': timestamp.millisecondsSinceEpoch,
    'level': level.value,
    'category': category,
    'message': message,
    if (page != null && page!.isNotEmpty) 'page': page,
    if (module != null && module!.isNotEmpty) 'module': module,
    if (durationMs != null) 'duration_ms': durationMs,
    if (error != null && error!.isNotEmpty) 'error': error,
    if (stack != null && stack!.isNotEmpty) 'stack': stack,
    if (extra.isNotEmpty) 'extra': DebugLogRedactor.jsonSafeMap(extra),
  };
}

/// 客户端与节点共用的敏感信息处理。
///
/// 日志可能包含路径、搜索词和普通表单内容，这些按用户选择保留；
/// 凭据类字段一律打码，不能依赖某个页面记得传 `obscureText`。
class DebugLogRedactor {
  static const String mask = '***';
  static const int maxValueLength = 2000;
  static const int maxMessageLength = 4000;
  static const int maxStackLength = 6000;

  static final RegExp _sensitiveKey = RegExp(
    r'(^|[_.-])(password|passwd|pwd|auth|authorization|auth_code|access_code|'
    r'code|token|access_token|refresh_token|cookie|set_cookie|secret|'
    r'api_key|apikey|private_key|credential|credentials|session)([$_.-]|$)',
    caseSensitive: false,
  );

  static final RegExp _bearer = RegExp(
    r'((?:Bearer|Basic)\s+)[A-Za-z0-9._~+/=-]+',
    caseSensitive: false,
  );
  static final RegExp _cookiePair = RegExp(
    r'((?:cookie|set-cookie|authorization)\s*[:=]\s*)[^;\r\n,]+',
    caseSensitive: false,
  );
  static const String _secretNames =
      r'sw_auth|auth|auth_code|access_code|token|access_token|refresh_token|'
      r'password|passwd|pwd|code|secret|api_key|apikey|cookie|session|credential|authorization';

  static final RegExp _querySecret = RegExp(
    '((?:$_secretNames)=)([^&\\s"\']+)',
    caseSensitive: false,
  );
  static final RegExp _jsonOrHeaderSecret = RegExp(
    // 引号值可以包含空格（如 "correct horse battery staple"），必须整段遮蔽；
    // 非引号值在空白、逗号、引号、& 或 } 处结束。
    '(["\']?(?:$_secretNames)["\']?\\s*[:：]\\s*)'
    '(?:"[^"]*"|\'[^\']*\'|[^\\s,"\'&}]+)',
    caseSensitive: false,
  );
  static final RegExp _escapedJsonSecret = RegExp(
    // config_json 等字段在日志里可能是 {\"password\":\"...\"}，不能漏掉反斜杠。
    r'''(\\+["']?(?:''' + _secretNames + r''')\\+["']?\s*[:：]\s*\\?["']?)([^,"'\\}]+)''',
    caseSensitive: false,
  );

  static bool isSensitiveKey(String key) {
    if (key.trim().isEmpty) return false;
    // 兼容 authCode/accessToken 等 camelCase 参数名。
    var normalized = key
        .trim()
        .replaceAllMapped(
          RegExp(r'([a-z0-9])([A-Z])'),
          (m) => '${m.group(1)}_${m.group(2)}',
        )
        .toLowerCase();
    // 语义标签可能是“授权码”“密码”等中文。
    if (normalized.contains('密码') ||
        normalized.contains('授权码') ||
        normalized.contains('验证码') ||
        normalized.contains('令牌') ||
        normalized.contains('密钥') ||
        normalized.contains('凭据')) {
      return true;
    }
    return _sensitiveKey.hasMatch(normalized);
  }

  static String text(
    Object? value, {
    String? key,
    int maxLength = maxValueLength,
  }) {
    if (value == null) return '';
    if (key != null && isSensitiveKey(key)) return mask;
    var result = value is String ? value : value.toString();
    result = result
        .replaceAllMapped(_bearer, (m) => '${m.group(1)}$mask')
        .replaceAllMapped(_cookiePair, (m) => '${m.group(1)}$mask')
        .replaceAllMapped(_jsonOrHeaderSecret, (m) => '${m.group(1)}"$mask"')
        .replaceAllMapped(_escapedJsonSecret, (m) => '${m.group(1)}$mask')
        .replaceAllMapped(_querySecret, (m) => '${m.group(1)}$mask')
        .replaceAll('\r', ' ')
        .replaceAll('\n', ' ⏎ ');
    return truncate(result, maxLength: maxLength);
  }

  static String message(Object? value) =>
      text(value, maxLength: maxMessageLength);

  static String stack(StackTrace? stack) {
    if (stack == null) return '';
    final lines = stack.toString().split('\n').take(20).join('\n');
    return text(lines, maxLength: maxStackLength);
  }

  static Object? jsonSafe(Object? value, {String? key}) {
    if (value == null || value is num || value is bool) return value;
    if (value is String) return text(value, key: key);
    if (value is DateTime) return value.toIso8601String();
    if (value is Uri) return text(value.toString(), key: key);
    if (value is Map) {
      final result = <String, Object?>{};
      for (final entry in value.entries.take(80)) {
        final entryKey = entry.key.toString();
        if (isSensitiveKey(entryKey)) {
          result[entryKey] = mask;
        } else {
          result[entryKey] = jsonSafe(entry.value, key: entryKey);
        }
      }
      return result;
    }
    if (value is Iterable) {
      return value.take(50).map((e) => jsonSafe(e)).toList();
    }
    return text(value, key: key);
  }

  static Map<String, Object?> jsonSafeMap(Map<String, Object?> input) {
    final safe = jsonSafe(input);
    if (safe is Map) return safe.cast<String, Object?>();
    return <String, Object?>{};
  }

  static String encodeEvent(DebugLogEvent event) => jsonEncode(event.toJson());

  static String truncate(String value, {required int maxLength}) {
    if (value.length <= maxLength) return value;
    final original = value.length;
    return '${value.substring(0, maxLength)}…[截断，原始 $original 字符]';
  }
}
