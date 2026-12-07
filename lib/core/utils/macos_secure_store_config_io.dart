import 'dart:io';

import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';

import 'macos_file_secret_store_io.dart';

/// macOS 直接使用加密文件后端，不再访问经典登录钥匙串。
///
/// 旧版本已经从 SharedPreferences 删除的少量凭据可能需要用户重新输入一次；
/// 仍保留在 SharedPreferences 的旧明文由各业务现有迁移逻辑转入加密文件。
/// 这里不做“先读一次钥匙串”的隐式迁移，避免首次启动仍弹密码框。
Future<void> configureMacOSSecureStorage() async {
  if (!Platform.isMacOS) return;
  if (Platform.environment['FLUTTER_TEST'] == 'true') return;
  FlutterSecureStoragePlatform.instance = MacOSFileSecureStorage();
}
