import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// debug 日志开关与设备身份。设备 ID 只在本安装实例生成一次。
class DebugLogSettings extends ChangeNotifier {
  DebugLogSettings({SharedPreferences? preferences})
    : _preferences = preferences;

  static const String enabledKey = 'debug_log_enabled';
  static const String deviceIdKey = 'debug_log_device_id';
  static const String sessionIdKey = 'debug_log_session_id';

  SharedPreferences? _preferences;
  bool _enabled = false;
  String _deviceId = '';
  final String _sessionId = const Uuid().v4();

  bool get enabled => _enabled;
  String get deviceId => _deviceId;
  String get sessionId => _sessionId;

  Future<void> init() async {
    _preferences ??= await SharedPreferences.getInstance();
    _enabled = _preferences!.getBool(enabledKey) ?? false;
    _deviceId = _preferences!.getString(deviceIdKey) ?? '';
    if (!RegExp(r'^[a-zA-Z0-9_-]{8,80}$').hasMatch(_deviceId)) {
      _deviceId = 'dev_${const Uuid().v4().replaceAll('-', '')}';
      await _preferences!.setString(deviceIdKey, _deviceId);
    }
    notifyListeners();
  }

  Future<void> setEnabled(bool value) async {
    if (_enabled == value) return;
    _enabled = value;
    notifyListeners();
    try {
      _preferences ??= await SharedPreferences.getInstance();
      await _preferences!.setBool(enabledKey, value);
    } catch (_) {
      // 偏好写入失败仍允许本轮调试；重启后可能恢复旧值。
    }
  }

  /// 测试或损坏配置时可重新生成，正常设置页不暴露此操作。
  @visibleForTesting
  Future<void> resetDeviceIdForTest() async {
    _deviceId = 'dev_${const Uuid().v4().replaceAll('-', '')}';
    await _preferences?.setString(deviceIdKey, _deviceId);
    notifyListeners();
  }
}
