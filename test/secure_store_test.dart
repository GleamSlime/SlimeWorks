import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/utils/secure_store.dart';

// 凭据落盘口径的单测。
//
// 钉住两件容易被"顺手加个兜底"破坏的事：
// 1. 明文键在迁移成功后必须被删除——留着它，迁移只是"多存了一份"，备份里该泄露的还是泄露。
// 2. 钥匙串不可用时只是本次不持久化，**绝不**新写加密文兜底；但已经在 prefs 里的
//    明文旧值必须保留，否则写失败 + 删旧值 = 凭据彻底丢失（节点全部 401）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const SecureStore store = SecureStore();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
  });

  group('SecureStore', () {
    test('写入后可读回，写空值等价删除', () async {
      await store.write(key: 'k1', value: 'v1');
      expect(await store.read('k1'), 'v1');

      await store.write(key: 'k1', value: '');
      expect(await store.read('k1'), isNull);

      await store.write(key: 'k1', value: 'v2');
      await store.delete('k1');
      expect(await store.read('k1'), isNull);
    });

    test('明文 prefs 里的旧值：搬进钥匙串并删掉明文键', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{'legacy': 'plain-secret'});
      final prefs = await SharedPreferences.getInstance();

      final value = await store.migrateFromPrefs(key: 'legacy', prefs: prefs);

      expect(value, 'plain-secret');
      expect(await store.read('legacy'), 'plain-secret');
      expect(prefs.containsKey('legacy'), isFalse);
    });

    test('钥匙串已有值时以钥匙串为准，旧明文照样清掉', () async {
      await store.write(key: 'both', value: 'from-keychain');
      SharedPreferences.setMockInitialValues(<String, Object>{'both': 'from-plain-prefs'});
      final prefs = await SharedPreferences.getInstance();

      final value = await store.migrateFromPrefs(key: 'both', prefs: prefs);

      expect(value, 'from-keychain');
      expect(prefs.containsKey('both'), isFalse);
    });

    test('migrateLegacy：混在 JSON 里的字段也能搬，且回传该值供调用方摘除', () async {
      final value = await store.migrateLegacy(key: 'in-json', legacyValue: 'nested-secret');

      expect(value, 'nested-secret');
      expect(await store.read('in-json'), 'nested-secret');
    });

    test('migrateLegacy：无旧值时不覆盖钥匙串已有值', () async {
      await store.write(key: 'in-json', value: 'kept');
      expect(await store.migrateLegacy(key: 'in-json', legacyValue: ''), 'kept');
      expect(await store.migrateLegacy(key: 'in-json', legacyValue: null), 'kept');
    });

    test('钥匙串不可用：值仍在、明文键必须保留，等下次启动再迁移', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{'broken': 'plain-secret'});
      final prefs = await SharedPreferences.getInstance();
      FlutterSecureStoragePlatform.instance = _ThrowingSecureStorage();

      final value = await store.migrateFromPrefs(key: 'broken', prefs: prefs);

      expect(value, 'plain-secret', reason: '本次会话内存里仍然可用');
      // 写失败还删明文，等于把唯一副本抹掉：下次启动读回空串，节点授权码变空，
      // 所有节点请求 401，书库/媒体库整体取不到数据。
      expect(
        prefs.getString('broken'),
        'plain-secret',
        reason: '钥匙串没写成功时，明文是唯一副本，不能删',
      );
    });

    test('钥匙串不可用：write 返回 false，调用方据此知道没落盘', () async {
      FlutterSecureStoragePlatform.instance = _ThrowingSecureStorage();
      expect(await store.write(key: 'x', value: 'y'), isFalse);
      expect(await store.read('x'), isNull);
    });
  });
}

/// 只让读写抛错，模拟钥匙串被锁 / Linux 缺 libsecret。
class _ThrowingSecureStorage extends FlutterSecureStoragePlatform {
  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async => throw StateError('钥匙串不可用');

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async => throw StateError('钥匙串不可用');

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) async => throw StateError('钥匙串不可用');

  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) async => throw StateError('钥匙串不可用');

  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) async =>
      throw StateError('钥匙串不可用');

  @override
  Future<void> deleteAll({required Map<String, String> options}) async =>
      throw StateError('钥匙串不可用');
}
