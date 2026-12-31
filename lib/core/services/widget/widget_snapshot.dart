import 'dart:convert';

/// Widget 与主 App 共享的数据 schema。原生端只接受该版本，
/// 升级字段时必须保留旧版解码或明确显示“请打开 App 更新”。
const int kWidgetSnapshotSchemaVersion = 1;

/// 主 App 统一维护的系统组件快照 kind；Dart 协调器与原生桥共用此清单。
const List<String> kWidgetSnapshotKinds = <String>['power', 'mijia', 'library'];

/// 书库系统组件允许的深链分区（与 Swift `LibraryWidgetCategory` 保持一致）。
const Set<String> kLibraryWidgetDeepLinkSections = <String>{
  'favorites',
  'longest',
  'recent',
  'continue',
  'imports',
};

/// App Group / MethodChannel 的唯一约定。原生与 Dart 不得各自另起名字。
class WidgetBridgeContract {
  static const String channel = 'slime_works/widget';
  static const String updateSnapshots = 'updateSnapshots';
  static const String updateDeviceSnapshot = 'updateDeviceSnapshot';
  static const String getNodeIds = 'getNodeIds';
  static const String clearSnapshots = 'clearSnapshots';
  static const String syncNodeCredential = 'syncNodeCredential';
  static const String initialDeepLink = 'initialDeepLink';
  static const String deepLink = 'deepLink';
  static const String reloadKind = 'reloadKind';

  static const String appGroup = 'group.com.gleamslime.works.widgets';
  static const String snapshotsFileName = 'widget_snapshots.json';
}

/// Widget 点击链接的白名单解析器。
///
/// 不接受任意 path 或外部 scheme，避免把桌面组件变成通用路由跳转入口。
class WidgetDeepLink {
  const WidgetDeepLink({required this.location});

  final String location;

  /// 兼容 macOS 独立 scheme 与 iOS scheme；scheme 隔离不影响桌面组件由哪端宿主响应点击。
  static const Set<String> _schemes = <String>{'slimeworks', 'slimeworks-macos'};
  static const String _host = 'widget';

  static WidgetDeepLink? parse(Uri uri) {
    if (!_schemes.contains(uri.scheme) ||
        uri.host != _host ||
        uri.hasAuthority == false) {
      return null;
    }
    final segments = uri.pathSegments;
    if (segments.isEmpty || segments.length > 2) return null;

    if (segments.length == 1 && segments.single == 'power') {
      return const WidgetDeepLink(location: '/power-stats');
    }
    if (segments.length == 2 &&
        segments[0] == 'mijia' &&
        segments[1] == 'overview') {
      return const WidgetDeepLink(location: '/mijia');
    }
    if (segments.length == 2 &&
        segments[0] == 'mijia' &&
        segments[1] == 'device') {
      // queryParameters 已完成外层 query 解码；再按 GoRouter 的 query
      // 编码规则生成 location，避免 did 中的 &/# 改变路由参数。
      final did = uri.queryParameters['did'] ?? '';
      // 与 Swift 一致：did 不是文件路径，但拒绝控制字符和超长输入；
      // 斜杠、空格、& 等允许存在，并在下方重新进行 query 编码。
      if (did.isEmpty || did.length > 256) return null;
      if (did.codeUnits.any((unit) => unit < 0x20 || unit == 0x7f)) {
        return null;
      }
      final location = Uri(
        path: '/mijia/stats',
        queryParameters: {'did': did},
      ).toString().replaceAll('+', '%20');
      return WidgetDeepLink(location: location);
    }
    // 书库组件共享书库首页入口，分区仅做白名单校验，不接受任意路径。
    if (segments.length == 2 &&
        segments[0] == 'library' &&
        kLibraryWidgetDeepLinkSections.contains(segments[1])) {
      return const WidgetDeepLink(location: '/collection/library');
    }
    return null;
  }
}

/// 远程节点可能返回 `{success,data:<snapshot>}`，也可能把 snapshot 字段平铺。
Map<String, dynamic> normalizeWidgetSnapshotResponse(
  Map<String, dynamic> response,
) {
  final data = response['data'];
  if (data is Map) {
    final nested = Map<String, dynamic>.from(data);
    if (nested.containsKey('schema_version') || nested.containsKey('state')) {
      return nested;
    }
  }
  return Map<String, dynamic>.from(response);
}

const Set<String> _credentialKeys = {
  // 表计名称可能包含小区、楼栋或住址；Widget 只展示数值，不保存该字段。
  'meter_name',
  'auth_code',
  'authCode',
  'auth_digest',
  'authDigest',
  'authorization',
  'x-sw-auth',
  'X-SW-Auth',
  'password',
  'session',
  'cookie',
};

/// 递归移除可能误入快照的凭据字段。共享文件按可能被备份读取对待，
/// 节点摘要只能通过原生 Keychain 桥同步。
Map<String, dynamic> sanitizeWidgetSnapshot(Map<String, dynamic> input) {
  Object? sanitize(Object? value) {
    if (value is Map) {
      final result = <String, dynamic>{};
      for (final entry in value.entries) {
        final key = entry.key.toString();
        if (_credentialKeys.contains(key)) continue;
        result[key] = sanitize(entry.value);
      }
      return result;
    }
    if (value is List) return value.map(sanitize).toList(growable: false);
    return value;
  }

  return sanitize(input)! as Map<String, dynamic>;
}

/// 隐私模式下只保留组件类型与状态，不保留任何可识别数值、名称、did 或图表。
Map<String, dynamic> buildPrivateWidgetSnapshot(Map<String, dynamic> input) {
  final schema =
      (input['schema_version'] as num?)?.toInt() ??
      kWidgetSnapshotSchemaVersion;
  final kind = input['kind']?.toString() ?? '';
  return <String, dynamic>{
    'schema_version': schema,
    'kind': kind,
    'generated_at':
        (input['generated_at'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch ~/ 1000,
    'state': input['state']?.toString() ?? 'ok',
    'privacy_hidden': true,
    'data': <String, dynamic>{
      'devices': const <Object?>[],
      'trend': const <Object?>[],
      'buckets': const <Object?>[],
      // 单设备组件在隐私态也不能凭 did 找到设备并重新显示数值。
      'selected_device': null,
    },
  };
}

/// 主 App 写入共享容器的完整文件结构。
String encodeWidgetSnapshotBundle({
  required Map<String, dynamic>? power,
  required Map<String, dynamic>? mijia,
  Map<String, dynamic>? library,
}) {
  return jsonEncode(<String, dynamic>{
    'schema_version': kWidgetSnapshotSchemaVersion,
    'updated_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
    'snapshots': <String, dynamic>{
      'power': ?power,
      'mijia': ?mijia,
      'library': ?library,
    },
  });
}
