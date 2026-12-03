import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/lan_transfer_service.dart';

// 互传接入授权码的落盘位置。
//
// 这个码是「谁能往这台机器写文件」的唯一门槛。SharedPreferences 在 macOS 是明文
// plist、Android 是明文 XML，会随 Time Machine / 云备份一起离开本机，所以只进钥匙串。
// 不装 FlutterSecureStorage 的内存替身时真实实现会抛 MissingPluginException 并被
// SecureStore 吞掉，用例会在"钥匙串什么都没写"的状态上断言而假绿。
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
  });

  group('LanTransferService 授权码存储', () {
    test('首次生成只进钥匙串，prefs 不留明文', () async {
      final service = LanTransferService();
      final code = await service.getAndPersistAccessCode();

      expect(code, isNotEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(LanTransferService.kAccessCodeKey), isNull);

      const secure = FlutterSecureStorage();
      expect(await secure.read(key: LanTransferService.kAccessCodeKey), code);
    });

    test('重复读取拿回同一个码，不会重新生成', () async {
      final service = LanTransferService();
      final first = await service.getAndPersistAccessCode();
      final second = await service.getAndPersistAccessCode();

      expect(second, first);
    });

    test('旧版写进 prefs 的明文码：首次读取搬进钥匙串并删掉明文键', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        LanTransferService.kAccessCodeKey: 'OLD-CODE',
      });
      final service = LanTransferService();

      expect(await service.getAccessCode(), 'OLD-CODE');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(LanTransferService.kAccessCodeKey), isFalse);
      const secure = FlutterSecureStorage();
      expect(await secure.read(key: LanTransferService.kAccessCodeKey), 'OLD-CODE');
    });

    test('钥匙串优先：prefs 里的陈旧明文不会盖住真值', () async {
      const secure = FlutterSecureStorage();
      await secure.write(key: LanTransferService.kAccessCodeKey, value: 'FROM-KEYCHAIN');
      SharedPreferences.setMockInitialValues(<String, Object>{
        LanTransferService.kAccessCodeKey: 'STALE',
      });

      expect(await LanTransferService().getAccessCode(), 'FROM-KEYCHAIN');
    });

    test('未设置授权码时返回 null（开放模式，但仍需人工确认接收）', () async {
      expect(await LanTransferService().getAccessCode(), isNull);
    });
  });
}
