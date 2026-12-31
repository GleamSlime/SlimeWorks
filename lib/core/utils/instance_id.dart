import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// 本机实例标识：给输入法选词事件、剪切板条目等提供稳定的来源设备 ID。
///
/// 只在本机生成并保存在 SharedPreferences，不含任何硬件标识或账号信息。
abstract final class InstanceId {
  static const String _prefsKey = 'sw_device_instance_id';
  static const Uuid _uuid = Uuid();

  /// 读取已有实例 ID；不存在时生成 `dev_<uuid>` 并写回。
  static Future<String> ensure(SharedPreferences prefs) async {
    final existing = prefs.getString(_prefsKey)?.trim() ?? '';
    if (existing.isNotEmpty) return existing;
    final id = 'dev_${_uuid.v4()}';
    await prefs.setString(_prefsKey, id);
    return id;
  }
}
