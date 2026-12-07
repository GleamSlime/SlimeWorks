import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/utils/macos_file_secret_store_io.dart';
import 'package:slime_works/core/utils/secure_store.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('slime-secure-store-test-');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  MacOSFileSecretStore createStore({String machineId = 'test-machine-id'}) {
    return MacOSFileSecretStore(
      directoryProvider: () async => tempDir,
      machineIdProvider: () async => machineId,
    );
  }

  test('凭据加密落盘，并能由另一个实例读回（模拟 App 更新重启）', () async {
    final store = createStore();
    expect(await store.write('node_local_auth_code', 'ABCD-SECRET'), isTrue);
    expect(await store.read('node_local_auth_code'), 'ABCD-SECRET');

    final file = File('${tempDir.path}/secure_store.json');
    expect(await file.exists(), isTrue);
    final raw = await file.readAsString();
    expect(raw, isNot(contains('ABCD-SECRET')));

    final reopened = createStore();
    expect(await reopened.read('node_local_auth_code'), 'ABCD-SECRET');
  });

  test('空值删除条目；不同机器标识不能解密', () async {
    final store = createStore();
    await store.write('k', 'v');
    await store.write('k', '');
    expect(await store.read('k'), isNull);

    await store.write('k2', 'secret');
    final otherMachine = createStore(machineId: 'another-machine');
    await expectLater(otherMachine.read('k2'), throwsA(anything));
  });

  test('密文被篡改后读取失败，且不允许继续覆盖写入', () async {
    final store = createStore();
    await store.write('k', 'v');
    final file = File('${tempDir.path}/secure_store.json');
    final decoded =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final entries = decoded['entries'] as Map<String, dynamic>;
    entries['k'] = '${entries['k'] as String}AA';
    await file.writeAsString(jsonEncode(decoded));

    final reopened = createStore();
    await expectLater(reopened.read('k'), throwsException);
    expect(await reopened.write('k', 'replacement'), isFalse);
  });

  test('SecureStore 旧明文可迁入文件；适配器失败时保留旧明文', () async {
    final fileStore = createStore();
    FlutterSecureStoragePlatform.instance = MacOSFileSecureStorage(
      store: fileStore,
    );
    const secure = SecureStore();
    SharedPreferences.setMockInitialValues(<String, Object>{
      'legacy': 'plain-secret',
    });
    final prefs = await SharedPreferences.getInstance();

    expect(
      await secure.migrateFromPrefs(key: 'legacy', prefs: prefs),
      'plain-secret',
    );
    expect(prefs.containsKey('legacy'), isFalse);
    expect(await secure.read('legacy'), 'plain-secret');

    // 破坏整条文件后，写入必须表现为失败，不能让迁移逻辑删除唯一明文。
    final file = File('${tempDir.path}/secure_store.json');
    await file.writeAsString('{broken-json');
    SharedPreferences.setMockInitialValues(<String, Object>{
      'legacy2': 'keep-me',
    });
    final prefs2 = await SharedPreferences.getInstance();
    final value = await secure.migrateFromPrefs(key: 'legacy2', prefs: prefs2);
    expect(value, 'keep-me');
    expect(prefs2.getString('legacy2'), 'keep-me');
    expect(await secure.write(key: 'x', value: 'y'), isFalse);
  });

  test('macOS 凭据文件权限为 0600', () async {
    // 生产实现只在 macOS 主动收紧权限；Linux CI 的默认 umask 通常是 022。
    if (!Platform.isMacOS) return;
    final store = createStore();
    await store.write('k', 'v');
    final file = File('${tempDir.path}/secure_store.json');
    final mode = file.statSync().mode & 0x1FF;
    expect(mode, 0x180, reason: '仅文件所有者可读写');
  });
}
