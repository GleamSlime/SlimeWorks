import 'dart:convert';
import 'dart:io';

import 'package:get_it/get_it.dart';
import 'package:slime_rust/rust/api/location.dart' as rust_location;
import 'package:slime_works/core/services/location/location_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';

class LocationException implements Exception {
  const LocationException(this.message, {this.code = 'LOCATION_ERROR'});

  final String message;
  final String code;

  factory LocationException.fromMessage(String raw) {
    final match = RegExp(r'^([A-Z][A-Z0-9_]+):\s*').firstMatch(raw.trim());
    final code = match?.group(1) ?? 'LOCATION_ERROR';
    final message = raw
        .replaceFirst(RegExp(r'^([A-Z][A-Z0-9_]+):\s*'), '')
        .trim();
    return LocationException(message, code: code);
  }

  @override
  String toString() => message;
}

/// 将节点稳定错误码转换为控制端操作指引；原始诊断细节不直接展示给用户。
String locationErrorMessage(Object error) {
  final raw = error.toString().replaceFirst('LocationException: ', '');
  final code = error is LocationException ? error.code : '';
  bool hasCode(String value) => code == value || raw.contains(value);
  if (hasCode('WIRELESS_TOOL_NOT_INSTALLED')) {
    return '节点尚未安装无线定位组件。请由管理员自行安装 pymobiledevice3（>= 11.76.0），确认其在节点 PATH 中，或设置 SLIME_PYMOBILEDEVICE3 为 CLI 绝对路径后重启节点。应用不会自动安装该组件。';
  }
  if (hasCode('WIRELESS_TOOL_VERSION_UNSUPPORTED')) {
    return '节点的 pymobiledevice3 版本过旧，请由管理员升级到 11.76.0 或更新版本后重试。';
  }
  if (hasCode('WIRELESS_CLEAR_FAILED')) {
    return '无线还原失败。请确认手机已解锁、与节点处于同一 Wi-Fi，然后重试；也可以重启 iPhone 清除模拟位置。';
  }
  if (hasCode('DEVICE_TOOLS_NOT_INSTALLED')) {
    return '节点尚未安装设备工具：USB 可安装 go-ios 组件；Wi-Fi 需由节点管理员自行安装 pymobiledevice3（>= 11.76.0），并配置 PATH 或 SLIME_PYMOBILEDEVICE3。应用不会自动下载无线组件。';
  }
  if (hasCode('IOS_TOOL_NOT_INSTALLED')) {
    return '节点尚未安装 iOS 设备组件，请先点击“安装组件”。';
  }
  if (hasCode('TARGET_DEVICE_NOT_FOUND') || hasCode('DEVICE_NOT_FOUND')) {
    return '没有检测到已连接的 iPhone。请确认 USB 连接、解锁并信任节点电脑，然后重新检测。';
  }
  if (hasCode('DEVELOPER_MODE_REQUIRED')) {
    return '请在 iPhone 的“隐私与安全性”中开启开发者模式，并按提示重启。';
  }
  if (hasCode('DEVICE_NOT_PAIRED')) {
    return '设备尚未配对或未信任。请在设备 1 上解锁 iPhone 并完成“信任此电脑”。';
  }
  if (hasCode('TUNNEL_FAILED')) {
    return 'iOS 17+ 开发者隧道启动失败。请先在设备 1 上检查驱动、权限和配对状态，再重试准备。';
  }
  return raw;
}

/// 未连接设备、未安装组件等用户可自行恢复的状态，不应按程序故障上报。
bool isRecoverableLocationError(Object error) {
  final raw = error.toString();
  final code = error is LocationException ? error.code : '';
  final text = '$code $raw';
  const expectedCodes = <String>{
    'TARGET_DEVICE_NOT_FOUND',
    'DEVICE_NOT_FOUND',
    'WIRELESS_TOOL_NOT_INSTALLED',
    'WIRELESS_TOOL_VERSION_UNSUPPORTED',
    'DEVICE_TOOLS_NOT_INSTALLED',
    'IOS_TOOL_NOT_INSTALLED',
    'DEVICE_NOT_PAIRED',
    'DEVELOPER_MODE_REQUIRED',
  };
  return expectedCodes.any(text.contains);
}

abstract interface class LocationTransport {
  Future<Map<String, dynamic>> invoke(
    String action, [
    Map<String, dynamic> params = const {},
  ]);
}

class NodeLocationTransport implements LocationTransport {
  NodeLocationTransport({
    required this.nodeId,
    NodeSettingsService? nodeService,
  }) : _nodeService = nodeService;

  final String nodeId;
  final NodeSettingsService? _nodeService;

  @override
  Future<Map<String, dynamic>> invoke(
    String action, [
    Map<String, dynamic> params = const {},
  ]) async {
    final service = _nodeService ?? GetIt.instance.get<NodeSettingsService>();
    try {
      final response = await service.callNodeAction(
        nodeId: nodeId,
        action: action,
        params: params,
        silent: true,
      );
      // 节点统一响应为 {success:true,data:{...}}；FFI 则直接返回业务对象。
      // 必须在 transport 边界解包，否则 devices/places/session 会被解析成空。
      return unwrapNodeLocationData(response);
    } catch (error) {
      throw LocationException.fromMessage(error.toString());
    }
  }
}

/// 节点 action 响应统一包在 data 中；空 data 表示无返回值的成功操作。
Map<String, dynamic> unwrapNodeLocationData(Map<String, dynamic> response) {
  final data = response['data'];
  if (data is Map) return Map<String, dynamic>.from(data);
  if (data == null) return <String, dynamic>{};
  throw const LocationException('节点返回的定位数据格式错误');
}

class FfiLocationTransport implements LocationTransport {
  @override
  Future<Map<String, dynamic>> invoke(
    String action, [
    Map<String, dynamic> params = const {},
  ]) async {
    try {
      final raw = rust_location.locationInvoke(
        action: action,
        params: jsonEncode(params),
      );
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const LocationException('节点返回格式错误');
      }
      return Map<String, dynamic>.from(decoded);
    } catch (error) {
      if (error is LocationException) rethrow;
      throw LocationException.fromMessage(error.toString());
    }
  }
}

/// 一个页面对应一个 Service；节点变化时重新创建，避免旧节点会话状态串线。
class LocationService {
  LocationService({LocationTransport? transport, String? nodeId})
    : _transport =
          transport ??
          ((nodeId ?? '').isNotEmpty
              ? NodeLocationTransport(nodeId: nodeId!)
              : FfiLocationTransport()),
      nodeId = nodeId ?? '';

  /// 仅用于 Widget/集成测试创建替身服务；生产代码由页面调用默认构造。
  static LocationService Function(String nodeId)? debugServiceFactory;

  final LocationTransport _transport;
  final String nodeId;

  bool get isRemote => nodeId.isNotEmpty;
  bool get canUseLocalDevice =>
      !isRemote && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

  Future<LocationCapabilities> capabilities() async {
    final data = await _invoke('location_get_capabilities');
    return LocationCapabilities.fromJson(data);
  }

  Future<List<LocationDevice>> listDevices() async {
    final data = await _invoke('location_list_devices');
    return LocationDevice.listFromJson(data);
  }

  Future<void> installTool() => _invoke('location_install_tool');

  Future<String> prepareDevice(String deviceId) async {
    final data = await _invoke('location_prepare_device', {
      'device_id': deviceId,
    });
    return data['message']?.toString().trim() ?? '';
  }

  Future<LocationSession?> apply({
    required String deviceId,
    required LocationCoordinate coordinate,
    String name = '',
    String address = '',
    bool favorite = false,
  }) async {
    final data = await _invoke('location_apply', {
      'device_id': deviceId,
      ...coordinate.toJson(),
      'name': name,
      'address': address,
      'favorite': favorite,
    });
    final raw = data['session'];
    return raw is Map
        ? LocationSession.fromJson(Map<String, dynamic>.from(raw))
        : null;
  }

  Future<void> reset(String deviceId) =>
      _invoke('location_reset', {'device_id': deviceId});

  Future<LocationSession?> getSession(String deviceId) async {
    final data = await _invoke('location_get_session', {'device_id': deviceId});
    final raw = data['session'];
    return raw is Map
        ? LocationSession.fromJson(Map<String, dynamic>.from(raw))
        : null;
  }

  Future<List<LocationPlace>> history({
    bool favoritesOnly = false,
    String? query,
    int limit = 80,
  }) async {
    final data = await _invoke('location_history_list', {
      'favorites_only': favoritesOnly,
      if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
      'limit': limit,
    });
    return LocationPlace.listFromJson(data);
  }

  Future<void> saveFavorite({
    required String name,
    required LocationCoordinate coordinate,
  }) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) {
      throw const LocationException('请填写收藏名称');
    }
    await _invoke('location_history_save', {
      'name': trimmedName,
      'address': '',
      ...coordinate.toJson(),
      'favorite': true,
    });
  }

  Future<LocationSession?> applyFavorite(int placeId) async {
    if (placeId <= 0) {
      throw const LocationException('收藏地点无效');
    }
    final data = await _invoke('location_apply_favorite', {
      'place_id': placeId,
    });
    final raw = data['session'];
    return raw is Map
        ? LocationSession.fromJson(Map<String, dynamic>.from(raw))
        : null;
  }

  Future<void> setFavorite(int id, bool favorite) =>
      _invoke('location_favorite_set', {'id': id, 'favorite': favorite});

  Future<void> deletePlace(int id) =>
      _invoke('location_history_delete', {'id': id});

  Future<void> clearHistory({required bool clearAll}) =>
      _invoke('location_history_clear', {'clear_all': clearAll});

  Future<List<LocationSuggestion>> search(String query) async {
    if (query.trim().isEmpty) return const [];
    final data = await _invoke('location_search_places', {
      'query': query.trim(),
      'limit': 8,
    });
    return LocationSuggestion.listFromJson(data);
  }

  Future<LocationSuggestion?> reverseGeocode(
    LocationCoordinate coordinate,
  ) async {
    final data = await _invoke('location_reverse_geocode', coordinate.toJson());
    final raw = data['place'];
    return raw is Map
        ? LocationSuggestion.fromJson(Map<String, dynamic>.from(raw))
        : null;
  }

  Future<Map<String, dynamic>> _invoke(
    String action, [
    Map<String, dynamic> params = const {},
  ]) async {
    try {
      return await _transport.invoke(action, params);
    } catch (error) {
      if (error is LocationException) rethrow;
      throw LocationException.fromMessage(error.toString());
    }
  }
}
