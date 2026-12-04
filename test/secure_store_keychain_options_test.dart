// kSecureStorage 的钥匙串口径锁定：macOS 数据保护钥匙串要求 App Identifier
// 授权，ad-hoc 签名的调试构建没有它，读写会报 -34018；必须显式退回经典钥匙串。
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/utils/secure_store.dart';

void main() {
  test('凭据存储实例关闭 macOS 数据保护钥匙串', () {
    final AppleOptions options = kSecureStorage.mOptions;
    expect(options, isA<MacOsOptions>());
    expect((options as MacOsOptions).usesDataProtectionKeychain, isFalse);
    // 插件按这个序列化键决定走哪套钥匙串 API
    expect(options.toMap()['usesDataProtectionKeychain'], 'false');
  });
}
