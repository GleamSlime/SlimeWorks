import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/core/utils/logger.dart';

const Loggers _logger = Loggers(name: '凭据存储');

/// 统一的钥匙串实例：全部凭据存储点都必须走这里，不要各自 new。
///
/// **为什么关掉 macOS 数据保护钥匙串**：flutter_secure_storage v10 默认
/// `usesDataProtectionKeychain: true`，它要求二进制带 App Identifier 授权；
/// 本机调试构建是 ad-hoc 签名没有该授权，读写直接报 -34018（没有所需的授权）。
/// 退回经典登录钥匙串（Security.framework 老 API），ad-hoc 与正式签名都可用。
const FlutterSecureStorage kSecureStorage = FlutterSecureStorage(
  mOptions: MacOsOptions(usesDataProtectionKeychain: false),
);

/// 凭据的统一落盘处：系统钥匙串（macOS Keychain / Windows 凭据管理器 /
/// Android Keystore / Linux libsecret），不是 SharedPreferences 的明文文件。
///
/// **为什么要搬**：口令、令牌、AccessKey、节点授权码过去都躺在
/// SharedPreferences 里——那在 macOS 上是一个明文 plist、在 Android 上是一个
/// 明文 XML，会随 Time Machine / 云备份 / `adb backup` 一起离开这台机器，
/// 任何读到应用数据目录的进程也能直接拿走。钥匙串把「拿到文件」和
/// 「拿到凭据」拆成两件事。
///
/// **降级口径（重要）**：钥匙串读写失败（被锁、Linux 缺 libsecret）时，
/// 只是这一次不持久化，值留在内存里；**绝不回退成写明文兜底**。
/// 「先把值存下来，安全问题以后再说」正是安全底线禁止的形态。
class SecureStore {
  const SecureStore({FlutterSecureStorage? storage})
    : _storage = storage ?? kSecureStorage;

  final FlutterSecureStorage _storage;

  /// 读一个凭据。读不到/异常都按「没有」处理，不抛给业务层。
  Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (e) {
      _logger.error('凭据读取失败，按未保存处理: $key', error: e);
      return null;
    }
  }

  /// 写一个凭据；value 为 null 或空串等价于删除。
  ///
  /// 返回是否真正落盘。失败时调用方**不要**改用明文兜底存储，
  /// 内存里的值在本次会话仍然有效。
  Future<bool> write({required String key, required String? value}) async {
    try {
      if (value == null || value.isEmpty) {
        await _storage.delete(key: key);
        return true;
      }
      await _storage.write(key: key, value: value);
      return true;
    } catch (e) {
      _logger.error('凭据写入失败，本次会话仅内存保存: $key', error: e);
      return false;
    }
  }

  /// 删除一个凭据（节点被移除、退出登录时调用）。
  Future<void> delete(String key) async {
    try {
      await _storage.delete(key: key);
    } catch (e) {
      _logger.error('凭据删除失败: $key', error: e);
    }
  }

  /// 一次性把旧版本写在 SharedPreferences 里的明文值搬进钥匙串。
  ///
  /// 搬迁后必须删掉明文键——留着它，这次迁移就只是「多存了一份」，
  /// 备份里该泄露的还是泄露。
  ///
  /// **但只在钥匙串确实有了值之后才删**：写失败就删，等于把唯一副本抹掉，
  /// 下次启动读回空串，节点授权码随之变成空、所有请求 401（书库/媒体库整体
  /// 取不到数据）。那份明文本来就已经躺在磁盘上了，保留它不扩大泄露面；
  /// 丢掉它才是真的丢数据。写失败时留着，下次启动还能再迁移一次。
  Future<String?> migrateFromPrefs({
    required String key,
    required SharedPreferences? prefs,
  }) async {
    final legacy = prefs?.getString(key) ?? '';
    final stored = await read(key);
    final hasStored = stored != null && stored.isNotEmpty;

    String? value;
    var persisted = hasStored;
    if (hasStored) {
      value = stored;
    } else if (legacy.isNotEmpty) {
      persisted = await write(key: key, value: legacy);
      value = legacy;
      if (!persisted) {
        _logger.log('钥匙串写入失败，明文凭据保留待下次迁移: $key', name: 'WARN');
      }
    }

    if (legacy.isNotEmpty && persisted) {
      try {
        await prefs?.remove(key);
      } catch (e) {
        _logger.error('清理明文凭据失败: $key', error: e);
      }
    }
    return value;
  }

  /// 搬「混在别的结构里的明文值」——比如整份 JSON 存进 prefs 的服务器列表，
  /// 凭据只是其中一个字段，没法按 prefs 键删除。调用方负责在写回结构时
  /// 把这个字段摘掉，否则明文仍然留在磁盘上。
  Future<String?> migrateLegacy({
    required String key,
    required String? legacyValue,
  }) async {
    final stored = await read(key);
    if (legacyValue == null || legacyValue.isEmpty) {
      return stored;
    }
    if (stored == null || stored.isEmpty) {
      await write(key: key, value: legacyValue);
    }
    return stored != null && stored.isNotEmpty ? stored : legacyValue;
  }
}
