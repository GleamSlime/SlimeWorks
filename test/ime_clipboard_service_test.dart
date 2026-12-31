import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/clipboard_service.dart';
import 'package:slime_works/core/services/ime_service.dart';
import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_idempotency.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/clipboard_crypto.dart';

/// 假节点服务：记录每次 action 调用并按 handler 返回 `{success, data}`，
/// 用于验证远程/本机路由、错误分类与游标持久化，不发起任何真实网络请求。
class _FakeNodeSettingsService extends NodeSettingsService {
  _FakeNodeSettingsService({bool remote = false}) : _remote = remote;

  bool _remote;
  final List<({String action, Map<String, dynamic> params, bool remote})>
  calls = <({String action, Map<String, dynamic> params, bool remote})>[];
  Object? error;
  Map<String, dynamic> Function(String action, Map<String, dynamic> params)?
  handler;

  void setRemote(bool value) => _remote = value;

  @override
  bool get isRemoteMode => _remote && activeNodeId.value.isNotEmpty;

  Future<Map<String, dynamic>> _respond(
    String action,
    Map<String, dynamic> params,
    bool remote,
  ) async {
    calls.add((action: action, params: params, remote: remote));
    final failure = error;
    if (failure != null) throw failure;
    final fn = handler;
    if (fn == null) {
      return <String, dynamic>{'success': true, 'data': <String, dynamic>{}};
    }
    final data = fn(action, params);
    // 与真实节点一致：响应外层是 {success:true, data:{...}}。
    if (data.containsKey('success')) return data;
    return <String, dynamic>{'success': true, 'data': data};
  }

  @override
  Future<Map<String, dynamic>> callNodeAction({
    required String nodeId,
    required String action,
    Map<String, dynamic> params = const {},
    bool silent = false,
  }) => _respond(action, params, true);

  @override
  Future<Map<String, dynamic>> callLocalNodeAction({
    required String action,
    Map<String, dynamic> params = const {},
    bool silent = true,
  }) => _respond(action, params, false);
}

DioException _timeoutError() => DioException(
  requestOptions: RequestOptions(path: '/node/call'),
  type: DioExceptionType.connectionTimeout,
);

DioException _unauthorizedError() => DioException(
  requestOptions: RequestOptions(path: '/node/call'),
  response: Response<dynamic>(
    requestOptions: RequestOptions(path: '/node/call'),
    statusCode: 401,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ClipboardCrypto', () {
    test('HKDF 黄金向量与 Rust 侧一致', () {
      expect(
        ClipboardCrypto.deriveKeyHex('slimeworks-test-secret'),
        '9890cf45c375b3b7cfb2a1f665046b38444301618c095e7f848ff0001f265136',
      );
    });

    test('确定性 AES-256-GCM 向量可加密且可解通', () {
      final key = ClipboardCrypto.deriveKey('slimeworks-test-secret');
      final nonce = Uint8List.fromList(
        List<int>.generate(12, (index) => index),
      );
      final plain = Uint8List.fromList(utf8.encode('你好，史莱姆'));
      expect(
        ClipboardCrypto.sha256Hex(plain),
        '437699dd54662804f5acc5534a57ea9b0a068374579a84ec3fadf978f2d09215',
      );
      final ciphertext = ClipboardCrypto.encryptWithNonce(
        key: key,
        nonce: nonce,
        itemId: 'item-0001',
        kind: 'text',
        plaintext: plain,
      );
      expect(
        ClipboardCrypto.bytesToHex(ciphertext),
        '23b9501736f6d1688b4a7696a9e4aa968d14910ee6e3fdc58e08c41b84a87d9bc4c2',
      );
      final decrypted = ClipboardCrypto.decryptWithNonce(
        key: key,
        nonce: nonce,
        itemId: 'item-0001',
        kind: 'text',
        ciphertext: ciphertext,
      );
      expect(utf8.decode(decrypted), '你好，史莱姆');
    });

    test('随机 nonce 加解密往返，篡改与错密钥/错关联数据失败', () {
      final key = ClipboardCrypto.deriveKey('node-secret-abc');
      final encrypted = ClipboardCrypto.encrypt(
        key: key,
        itemId: 'item-0001',
        kind: 'text',
        plaintext: utf8.encode('史莱姆工作台'),
      );
      expect(encrypted.nonce.length, 12);
      expect(
        utf8.decode(
          ClipboardCrypto.decryptWithNonce(
            key: key,
            nonce: encrypted.nonce,
            itemId: 'item-0001',
            kind: 'text',
            ciphertext: encrypted.ciphertext,
          ),
        ),
        '史莱姆工作台',
      );

      // 密文被改一个字节 → 认证失败
      final tampered = Uint8List.fromList(encrypted.ciphertext);
      tampered[0] ^= 0xff;
      expect(
        () => ClipboardCrypto.decryptWithNonce(
          key: key,
          nonce: encrypted.nonce,
          itemId: 'item-0001',
          kind: 'text',
          ciphertext: tampered,
        ),
        throwsA(isA<ClipboardCryptoException>()),
      );
      // 错误密钥
      final otherKey = ClipboardCrypto.deriveKey('node-secret-xyz');
      expect(
        () => ClipboardCrypto.decryptWithNonce(
          key: otherKey,
          nonce: encrypted.nonce,
          itemId: 'item-0001',
          kind: 'text',
          ciphertext: encrypted.ciphertext,
        ),
        throwsA(isA<ClipboardCryptoException>()),
      );
      // 条目 ID / 类型（AAD）不匹配
      expect(
        () => ClipboardCrypto.decryptWithNonce(
          key: key,
          nonce: encrypted.nonce,
          itemId: 'item-0002',
          kind: 'text',
          ciphertext: encrypted.ciphertext,
        ),
        throwsA(isA<ClipboardCryptoException>()),
      );
      expect(
        () => ClipboardCrypto.decryptWithNonce(
          key: key,
          nonce: encrypted.nonce,
          itemId: 'item-0001',
          kind: 'image',
          ciphertext: encrypted.ciphertext,
        ),
        throwsA(isA<ClipboardCryptoException>()),
      );
      // 截断密文（不足 16 字节 tag）
      expect(
        () => ClipboardCrypto.decryptWithNonce(
          key: key,
          nonce: encrypted.nonce,
          itemId: 'item-0001',
          kind: 'text',
          ciphertext: encrypted.ciphertext.sublist(0, 8),
        ),
        throwsA(isA<ClipboardCryptoException>()),
      );
      // nonce 长度非法
      expect(
        () => ClipboardCrypto.encryptWithNonce(
          key: key,
          nonce: Uint8List(8),
          itemId: 'item-0001',
          kind: 'text',
          plaintext: const <int>[1, 2, 3],
        ),
        throwsA(isA<ClipboardCryptoException>()),
      );
    });
  });

  group('ClipboardService', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('实时开关默认关闭且持久化；支持能力按桌面平台判定', () async {
      final service = ClipboardService(_FakeNodeSettingsService());
      await service.init();
      expect(service.realtimeEnabled.value, isFalse);
      expect(
        service.realtimeSupported,
        Platform.isMacOS || Platform.isWindows,
      );

      await service.setRealtimeEnabled(true);
      expect(service.realtimeEnabled.value, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(ClipboardService.prefsRealtimeEnabled), isTrue);

      final reopened = ClipboardService(_FakeNodeSettingsService());
      await reopened.init();
      expect(reopened.realtimeEnabled.value, isTrue);
    });

    test('保留策略默认值与范围校验（非法值不发给节点）', () async {
      expect(ClipboardConfig.defaults.maxItems, 100);
      expect(ClipboardConfig.defaults.retentionDays, 7);
      expect(ClipboardConfig.defaults.validate(), isNull);
      expect(ClipboardConfig.validateValues(maxItems: 0), isNotNull);
      expect(ClipboardConfig.validateValues(maxItems: 5001), isNotNull);
      expect(ClipboardConfig.validateValues(retentionDays: 0), isNotNull);
      expect(ClipboardConfig.validateValues(retentionDays: 366), isNotNull);

      final fake = _FakeNodeSettingsService();
      final service = ClipboardService(fake);
      await expectLater(
        service.saveConfig(maxItems: 0, retentionDays: 7),
        throwsA(
          isA<ClipboardException>().having(
            (e) => e.kind,
            'kind',
            ClipboardErrorKind.invalidInput,
          ),
        ),
      );
      expect(fake.calls, isEmpty);

      fake.handler = (action, params) {
        expect(action, NodeActions.clipboardSetConfig);
        expect(params['max_items'], 50);
        expect(params['retention_days'], 14);
        return <String, dynamic>{
          'config': {'max_items': 50, 'retention_days': 14},
        };
      };
      final saved = await service.saveConfig(maxItems: 50, retentionDays: 14);
      expect(saved, const ClipboardConfig(maxItems: 50, retentionDays: 14));
      expect(service.lastError.value, isNull);
    });

    test('节点不可达 / 旧节点不支持 / 授权失败分别归类', () async {
      final fake = _FakeNodeSettingsService();
      final service = ClipboardService(fake);

      fake.error = _timeoutError();
      await expectLater(
        service.listEntries(),
        throwsA(
          isA<ClipboardException>().having(
            (e) => e.kind,
            'kind',
            ClipboardErrorKind.unreachable,
          ),
        ),
      );
      expect(service.lastError.value, contains('节点不可达'));

      fake.error = Exception(
        'clipboard_unknown_action: 未知剪切板动作 clipboard_list',
      );
      await expectLater(
        service.listEntries(),
        throwsA(
          isA<ClipboardException>().having(
            (e) => e.kind,
            'kind',
            ClipboardErrorKind.unsupported,
          ),
        ),
      );
      expect(service.lastError.value, '节点版本不支持剪切板同步，请升级节点');

      fake.error = _unauthorizedError();
      await expectLater(
        service.listEntries(),
        throwsA(
          isA<ClipboardException>().having(
            (e) => e.kind,
            'kind',
            ClipboardErrorKind.unauthorized,
          ),
        ),
      );
    });

    test('远程模式失败时只调用当前远程节点，不回退本机', () async {
      final fake = _FakeNodeSettingsService(remote: true);
      fake.activeNodeId.value = 'remote-a';
      fake.error = _timeoutError();
      final service = ClipboardService(fake);

      await expectLater(
        service.listEntries(),
        throwsA(isA<ClipboardException>()),
      );
      expect(fake.calls, hasLength(1));
      expect(fake.calls.single.remote, isTrue);
      expect(service.currentScopeKey, 'remote:remote-a');
    });

    test('列表按游标翻页合并并保留删除墓碑', () async {
      final fake = _FakeNodeSettingsService();
      var page = 0;
      fake.handler = (action, params) {
        expect(action, NodeActions.clipboardList);
        page++;
        if (page == 1) {
          expect(params['since_cursor'], 0);
          return <String, dynamic>{
            'cursor': 2,
            'has_more': true,
            'entries': [
              _entryJson('item-1', deleted: false),
              _entryJson('item-2', deleted: true),
            ],
          };
        }
        expect(params['since_cursor'], 2);
        return <String, dynamic>{
          'cursor': 3,
          'has_more': false,
          'entries': [_entryJson('item-3', deleted: false, kind: 'image')],
        };
      };
      final service = ClipboardService(fake);
      final result = await service.listEntries();
      expect(result.pagesLoaded, 2);
      expect(result.entries.map((e) => e.itemId), [
        'item-1',
        'item-2',
        'item-3',
      ]);
      expect(result.entries[1].deleted, isTrue);
      expect(result.entries[2].isImage, isTrue);
      expect(result.cursor, 3);
    });

    test('pushText 在客户端加密后上传，节点只收到密文与最小元数据', () async {
      final fake = _FakeNodeSettingsService();
      fake.localNodeAuthCode.value = 'node-secret-abc';
      fake.handler = (action, params) {
        expect(action, NodeActions.clipboardPush);
        expect(params['event_id'], isA<String>());
        final item = params['item'] as Map<String, dynamic>;
        expect(item['kind'], 'text');
        expect(item['mime'], 'text/plain; charset=utf-8');
        expect(item['ciphertext_base64'], isNot(contains('史莱姆')));
        expect(
          item['sha256'],
          ClipboardCrypto.sha256Hex(utf8.encode('史莱姆剪切板')),
        );
        expect(item['size'], utf8.encode('史莱姆剪切板').length);
        final nonce = base64Decode(item['nonce'] as String);
        expect(nonce.length, 12);
        final ciphertext = base64Decode(item['ciphertext_base64'] as String);
        final key = ClipboardCrypto.deriveKey('node-secret-abc');
        final plain = ClipboardCrypto.decryptWithNonce(
          key: key,
          nonce: nonce,
          itemId: item['item_id'] as String,
          kind: 'text',
          ciphertext: ciphertext,
        );
        expect(utf8.decode(plain), '史莱姆剪切板');
        return <String, dynamic>{
          'accepted': true,
          'duplicate': false,
          'cursor': 7,
        };
      };
      final service = ClipboardService(fake);
      final result = await service.pushText('史莱姆剪切板');
      expect(result.accepted, isTrue);
      expect(result.duplicate, isFalse);
      expect(result.cursor, 7);
      expect(result.itemId, isNotEmpty);
    });

    test('超出大小上限的内容拒绝上传且不调用节点', () async {
      final fake = _FakeNodeSettingsService();
      fake.localNodeAuthCode.value = 'node-secret-abc';
      final service = ClipboardService(fake);
      await expectLater(
        service.pushText('a' * (ClipboardService.maxTextBytes + 1)),
        throwsA(
          isA<ClipboardException>().having(
            (e) => e.kind,
            'kind',
            ClipboardErrorKind.tooLarge,
          ),
        ),
      );
      await expectLater(
        service.pushImage(Uint8List(ClipboardService.maxImageBytes + 1)),
        throwsA(
          isA<ClipboardException>().having(
            (e) => e.kind,
            'kind',
            ClipboardErrorKind.tooLarge,
          ),
        ),
      );
      expect(fake.calls, isEmpty);
    });

    test('decryptBlob 往返与密钥不匹配/篡改/墓碑/哈希不一致分类', () {
      final fake = _FakeNodeSettingsService();
      final service = ClipboardService(fake);
      const authCode = 'node-secret-abc';
      final key = ClipboardCrypto.deriveKey(authCode);
      final plain = utf8.encode('跨端加密剪切板');
      final nonce = ClipboardCrypto.randomNonce();
      final ciphertext = ClipboardCrypto.encryptWithNonce(
        key: key,
        nonce: nonce,
        itemId: 'item-0001',
        kind: 'text',
        plaintext: plain,
      );
      final entry = ClipboardEntry(
        itemId: 'item-0001',
        kind: 'text',
        mime: 'text/plain; charset=utf-8',
        size: plain.length,
        sha256: ClipboardCrypto.sha256Hex(plain),
        nonce: base64Encode(nonce),
        createdAt: 1767225600,
        deviceId: 'dev-1',
        deleted: false,
      );

      final content = service.decryptBlob(
        entry: entry,
        blob: ciphertext,
        authCode: authCode,
      );
      expect(content.isText, isTrue);
      expect(content.text, '跨端加密剪切板');

      // 图片条目返回原始字节
      final imagePlain = utf8.encode('fake-png-bytes');
      final imageNonce = ClipboardCrypto.randomNonce();
      final imageCipher = ClipboardCrypto.encryptWithNonce(
        key: key,
        nonce: imageNonce,
        itemId: 'item-0002',
        kind: 'image',
        plaintext: imagePlain,
      );
      final imageEntry = ClipboardEntry(
        itemId: 'item-0002',
        kind: 'image',
        mime: 'image/png',
        size: imagePlain.length,
        sha256: ClipboardCrypto.sha256Hex(imagePlain),
        nonce: base64Encode(imageNonce),
        createdAt: 1767225600,
        deviceId: 'dev-1',
        deleted: false,
      );
      final image = service.decryptBlob(
        entry: imageEntry,
        blob: imageCipher,
        authCode: authCode,
      );
      expect(image.isImage, isTrue);
      expect(image.bytes, Uint8List.fromList(imagePlain));

      // 密钥不匹配 / 密文损坏 → 同一条可展示错误
      expect(
        () => service.decryptBlob(
          entry: entry,
          blob: ciphertext,
          authCode: 'another-secret',
        ),
        throwsA(
          isA<ClipboardException>()
              .having((e) => e.kind, 'kind', ClipboardErrorKind.decryptFailed)
              .having((e) => e.message, 'message', contains('密钥不匹配或密文损坏')),
        ),
      );
      final tampered = Uint8List.fromList(ciphertext);
      tampered[3] ^= 0x55;
      expect(
        () => service.decryptBlob(
          entry: entry,
          blob: tampered,
          authCode: authCode,
        ),
        throwsA(
          isA<ClipboardException>().having(
            (e) => e.kind,
            'kind',
            ClipboardErrorKind.decryptFailed,
          ),
        ),
      );

      // 已删除墓碑：不解密，直接明确提示
      final deleted = ClipboardEntry(
        itemId: entry.itemId,
        kind: entry.kind,
        mime: entry.mime,
        size: entry.size,
        sha256: entry.sha256,
        nonce: entry.nonce,
        createdAt: entry.createdAt,
        deviceId: entry.deviceId,
        deleted: true,
      );
      expect(
        () => service.decryptBlob(
          entry: deleted,
          blob: ciphertext,
          authCode: authCode,
        ),
        throwsA(
          isA<ClipboardException>().having(
            (e) => e.kind,
            'kind',
            ClipboardErrorKind.deleted,
          ),
        ),
      );

      // 明文哈希与元数据不一致 → 完整性错误
      final wrongHash = ClipboardEntry(
        itemId: entry.itemId,
        kind: entry.kind,
        mime: entry.mime,
        size: entry.size,
        sha256: '0' * 64,
        nonce: entry.nonce,
        createdAt: entry.createdAt,
        deviceId: entry.deviceId,
        deleted: false,
      );
      expect(
        () => service.decryptBlob(
          entry: wrongHash,
          blob: ciphertext,
          authCode: authCode,
        ),
        throwsA(
          isA<ClipboardException>().having(
            (e) => e.kind,
            'kind',
            ClipboardErrorKind.integrity,
          ),
        ),
      );

      // 未配置节点授权码 → keyMissing
      expect(
        () => service.decryptBlob(entry: entry, blob: ciphertext),
        throwsA(
          isA<ClipboardException>().having(
            (e) => e.kind,
            'kind',
            ClipboardErrorKind.keyMissing,
          ),
        ),
      );
    });
  });

  group('ImeService', () {
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
    });

    test('本地偏好默认值正确，修改后持久化并在重新初始化后恢复', () async {
      final fake = _FakeNodeSettingsService();
      final service = ImeService(fake);
      await service.init();
      expect(service.nodePredictEnabled.value, isTrue);
      expect(service.skin.value, ImeKeyboardSkin.slimeWorks);
      expect(service.mascotEnabled.value, isTrue);

      await service.setNodePredictEnabled(false);
      await service.setSkin(ImeKeyboardSkin.blackCatPink);
      await service.setMascotEnabled(false);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(ImeService.prefsNodePredictEnabled), isFalse);
      expect(prefs.getString(ImeService.prefsSkin), 'black_cat_pink');
      expect(prefs.getBool(ImeService.prefsMascotEnabled), isFalse);

      final reopened = ImeService(_FakeNodeSettingsService());
      await reopened.init();
      expect(reopened.nodePredictEnabled.value, isFalse);
      expect(reopened.skin.value, ImeKeyboardSkin.blackCatPink);
      expect(reopened.mascotEnabled.value, isFalse);
    });

    test('节点错误分类：旧节点不支持 / 不可达 / 授权失败 / 未知', () {
      expect(
        ImeException.from(Exception('ime_unknown_action: 未知输入法动作 x')).kind,
        ImeErrorKind.unsupported,
      );
      expect(ImeException.from(_timeoutError()).kind, ImeErrorKind.unreachable);
      expect(
        ImeException.from(_unauthorizedError()).kind,
        ImeErrorKind.unauthorized,
      );
      expect(
        ImeException.from(StateError('节点已熔断: 客厅 NAS')).kind,
        ImeErrorKind.unreachable,
      );
      expect(ImeException.from(Exception('节点内部错误')).kind, ImeErrorKind.unknown);
      expect(
        ImeException.from(Exception('ime_unknown_action: 未知输入法动作 x')).message,
        '节点版本不支持，请升级节点',
      );
    });

    test('manifest 正常返回：解析清单并标记 supported', () async {
      final fake = _FakeNodeSettingsService();
      fake.handler = (action, params) {
        expect(action, NodeActions.imeDictionaryManifest);
        expect(params['schema'], 'luna_pinyin');
        expect(params['platform'], isNotEmpty);
        expect(params['arch'], isNotEmpty);
        expect(params['client_version'], isNotEmpty);
        return <String, dynamic>{
          'supported': true,
          'ready': true,
          'version': '1.2.3',
          'tier': 'full',
          'sha256': 'ab' * 32,
          'size_bytes': 2048,
          'min_client_version': '1.0.0',
          'schemas': ['luna_pinyin'],
          'download_path': '/node/ime/dict',
        };
      };
      final service = ImeService(fake);
      final manifest = await service.fetchManifest();
      expect(fake.calls, hasLength(1));
      expect(fake.calls.single.remote, isFalse);
      expect(manifest.hasPackage, isTrue);
      expect(manifest.version, '1.2.3');
      expect(manifest.tier, 'full');
      expect(manifest.sizeBytes, 2048);
      expect(manifest.schemas, ['luna_pinyin']);
      expect(service.nodeStatus.value, ImeNodeStatus.supported);
      expect(service.manifest.value?.version, '1.2.3');
      expect(service.nodeError.value, isNull);
    });

    test('节点尚未发布词库：supported 但 ready=false、version=0.0.0', () async {
      final fake = _FakeNodeSettingsService();
      fake.handler = (action, params) => <String, dynamic>{
        'supported': true,
        'ready': false,
        'version': '0.0.0',
        'tier': 'lite',
        'sha256': '',
        'size_bytes': 0,
        'min_client_version': '0.0.0',
        'schemas': ['luna_pinyin'],
        'download_path': '/node/ime/dict',
      };
      final service = ImeService(fake);
      final manifest = await service.fetchManifest(tier: 'lite');
      expect(fake.calls.single.params['tier'], 'lite');
      expect(manifest.hasPackage, isFalse);
      expect(service.nodeStatus.value, ImeNodeStatus.supported);
      expect(service.nodeError.value, isNull);
    });

    test('旧节点不支持 ime_*：标记 unsupported 并给出升级提示', () async {
      final fake = _FakeNodeSettingsService();
      fake.error = Exception(
        'ime_unknown_action: 未知输入法动作 ime_dictionary_manifest',
      );
      final service = ImeService(fake);
      await expectLater(
        service.fetchManifest(),
        throwsA(
          isA<ImeException>().having(
            (e) => e.kind,
            'kind',
            ImeErrorKind.unsupported,
          ),
        ),
      );
      expect(service.nodeStatus.value, ImeNodeStatus.unsupported);
      expect(service.nodeError.value, '节点版本不支持，请升级节点');
      expect(service.manifest.value, isNull);
      expect(service.loadingManifest.value, isFalse);
    });

    test('网络失败：标记 unreachable 并给出明确状态', () async {
      final fake = _FakeNodeSettingsService();
      fake.error = _timeoutError();
      final service = ImeService(fake);
      await expectLater(
        service.fetchManifest(),
        throwsA(
          isA<ImeException>().having(
            (e) => e.kind,
            'kind',
            ImeErrorKind.unreachable,
          ),
        ),
      );
      expect(service.nodeStatus.value, ImeNodeStatus.unreachable);
      expect(service.nodeError.value, contains('节点不可达'));
      expect(service.manifest.value, isNull);
    });

    test('远程模式只调用当前远程节点，失败也不回退本机', () async {
      final fake = _FakeNodeSettingsService(remote: true);
      fake.activeNodeId.value = 'remote-a';
      fake.error = _timeoutError();
      final service = ImeService(fake);

      await expectLater(service.fetchManifest(), throwsA(isA<ImeException>()));
      expect(fake.calls, hasLength(1));
      expect(fake.calls.single.remote, isTrue);
      expect(service.nodeStatus.value, ImeNodeStatus.unreachable);
      expect(service.currentScopeKey, 'remote:remote-a');

      // 远程授权失败同样是 unreachable 之外的独立状态
      fake.error = _unauthorizedError();
      await expectLater(service.fetchManifest(), throwsA(isA<ImeException>()));
      expect(service.nodeStatus.value, ImeNodeStatus.unauthorized);
      expect(fake.calls.every((call) => call.remote), isTrue);
    });

    test('个人词条管理 action 参数与响应解析', () async {
      final fake = _FakeNodeSettingsService();
      final service = ImeService(fake);
      final seenOps = <String>[];
      fake.handler = (action, params) {
        expect(action, NodeActions.imeUserDictManage);
        final op = params['op'] as String;
        seenOps.add(op);
        switch (op) {
          case 'stats':
            return <String, dynamic>{'term_count': 12, 'event_count': 34};
          case 'list':
            expect(params['limit'], 20);
            expect(params['offset'], 40);
            return <String, dynamic>{
              'terms': [
                {
                  'key_pinyin': 'ni hao',
                  'text': '你好',
                  'freq': 9,
                  'last_used_at': 1767225600,
                  'deleted': false,
                  'context_freq': 2,
                },
              ],
              'term_count': 12,
              'event_count': 34,
            };
          case 'delete':
            expect(params['key_pinyin'], 'ni hao');
            expect(params['text'], '你好');
            return <String, dynamic>{'deleted': true};
          case 'pin':
            expect(params['key_pinyin'], 'ni hao');
            expect(params['text'], '你好');
            expect(params['freq'], 50);
            return <String, dynamic>{'freq': 50};
          case 'clear':
            return <String, dynamic>{'cleared': 3};
          case 'ranking_get':
            return <String, dynamic>{
              'config': {
                'alpha': 1.2,
                'beta': 0.5,
                'gamma': 0.3,
                'half_life_days': 45.0,
              },
            };
          case 'ranking_set':
            final config = params['config'] as Map<String, dynamic>;
            return <String, dynamic>{'config': config};
          default:
            return <String, dynamic>{};
        }
      };

      final stats = await service.fetchStats();
      expect(stats.termCount, 12);
      expect(stats.eventCount, 34);

      final page = await service.listTerms(limit: 20, offset: 40);
      expect(page.terms, hasLength(1));
      expect(page.terms.single.text, '你好');
      expect(page.terms.single.freq, 9);
      expect(page.terms.single.lastUsedAt, 1767225600);
      expect(page.termCount, 12);

      expect(await service.deleteTerm(keyPinyin: 'ni hao', text: '你好'), isTrue);
      expect(
        await service.pinTerm(keyPinyin: 'ni hao', text: '你好', freq: 50),
        50,
      );
      expect(await service.clearUserTerms(), 3);

      final ranking = await service.fetchRankingConfig();
      expect(ranking.alpha, 1.2);
      expect(ranking.beta, 0.5);
      expect(ranking.gamma, 0.3);
      expect(ranking.halfLifeDays, 45.0);

      final saved = await service.saveRankingConfig(
        const ImeRankingConfig(
          alpha: 2.0,
          beta: 1.0,
          gamma: 0.5,
          halfLifeDays: 60,
        ),
      );
      expect(saved.halfLifeDays, 60);
      expect(seenOps, [
        'stats',
        'list',
        'delete',
        'pin',
        'clear',
        'ranking_get',
        'ranking_set',
      ]);
    });

    test('排序参数范围校验与恢复默认', () async {
      final fake = _FakeNodeSettingsService();
      fake.handler = (action, params) => <String, dynamic>{
        'config': params['config'],
      };
      final service = ImeService(fake);

      for (final bad in <ImeRankingConfig>[
        const ImeRankingConfig(alpha: -0.1),
        const ImeRankingConfig(beta: 10.1),
        const ImeRankingConfig(gamma: double.nan),
        const ImeRankingConfig(halfLifeDays: 0),
        const ImeRankingConfig(halfLifeDays: 366),
        const ImeRankingConfig(alpha: double.infinity),
      ]) {
        expect(bad.validate(), isNotNull, reason: '$bad');
        await expectLater(
          service.saveRankingConfig(bad),
          throwsA(
            isA<ImeException>().having(
              (e) => e.kind,
              'kind',
              ImeErrorKind.invalidInput,
            ),
          ),
        );
      }
      expect(fake.calls, isEmpty);
      expect(ImeRankingConfig.defaults.validate(), isNull);

      final reset = await service.resetRankingConfig();
      expect(reset.alpha, ImeRankingConfig.defaultAlpha);
      expect(reset.beta, ImeRankingConfig.defaultBeta);
      expect(reset.gamma, ImeRankingConfig.defaultGamma);
      expect(reset.halfLifeDays, ImeRankingConfig.defaultHalfLifeDays);
      final sent = fake.calls.single.params['config'] as Map<String, dynamic>;
      expect(sent['alpha'], 1.0);
      expect(sent['beta'], 0.6);
      expect(sent['gamma'], 0.25);
      expect(sent['half_life_days'], 30.0);
    });

    test('手动同步循环消费 has_more 并持久化游标与摘要', () async {
      final fake = _FakeNodeSettingsService();
      final service = ImeService(fake);
      final sinceCursors = <int>[];
      fake.handler = (action, params) {
        expect(action, NodeActions.imeSyncUserModel);
        expect(params['device_id'], isNotEmpty);
        final since = params['since_cursor'] as int;
        sinceCursors.add(since);
        if (since == 0) {
          return <String, dynamic>{
            'cursor': 2,
            'has_more': true,
            'entries': [
              {
                'key_pinyin': 'a',
                'text': '啊',
                'freq': 1,
                'last_used_at': 1,
                'deleted': false,
              },
              {
                'key_pinyin': 'b',
                'text': '不',
                'freq': 2,
                'last_used_at': 2,
                'deleted': false,
              },
            ],
          };
        }
        if (since == 2) {
          return <String, dynamic>{
            'cursor': 5,
            'has_more': false,
            'entries': [
              {
                'key_pinyin': 'b',
                'text': '不',
                'freq': 0,
                'last_used_at': 3,
                'deleted': true,
              },
            ],
          };
        }
        return <String, dynamic>{
          'cursor': since,
          'has_more': false,
          'entries': [],
        };
      };

      final result = await service.syncUserModel();
      expect(sinceCursors, [0, 2]);
      expect(result.pages, 2);
      expect(result.pulledCount, 3);
      expect(result.deletedCount, 1);
      expect(result.fromCursor, 0);
      expect(result.cursor, 5);
      expect(result.hasMore, isFalse);
      expect(service.syncing.value, isFalse);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('${ImeService.syncCursorPrefix}local'), 5);
      expect(await service.syncCursor(), 5);
      final summary = await service.lastSyncSummary();
      expect(summary?.cursor, 5);
      expect(summary?.pulledCount, 3);

      // 再次同步从上次游标继续
      final second = await service.syncUserModel();
      expect(sinceCursors, [0, 2, 5]);
      expect(second.fromCursor, 5);
      expect(second.pulledCount, 0);
    });

    test('切换节点后同步游标与摘要按节点隔离', () async {
      final fake = _FakeNodeSettingsService();
      final service = ImeService(fake);
      fake.handler = (action, params) {
        final since = params['since_cursor'] as int;
        return <String, dynamic>{
          'cursor': since + 4,
          'has_more': false,
          'entries': [
            {
              'key_pinyin': 'a',
              'text': '啊',
              'freq': 1,
              'last_used_at': 1,
              'deleted': false,
            },
          ],
        };
      };
      await service.syncUserModel();
      expect(await service.syncCursor(), 4);
      expect((await service.lastSyncSummary())?.cursor, 4);

      fake.setRemote(true);
      fake.activeNodeId.value = 'remote-b';
      expect(await service.syncCursor(), 0);
      expect(await service.lastSyncSummary(), isNull);

      final remoteResult = await service.syncUserModel();
      expect(remoteResult.fromCursor, 0);
      expect(fake.calls.last.remote, isTrue);
      expect(await service.syncCursor(), 4);
    });
  });

  group('ime / clipboard 节点策略', () {
    test('NodeActions.ime / clipboard 无重复且都有超时配置', () {
      expect(NodeActions.ime.toSet(), hasLength(NodeActions.ime.length));
      expect(
        NodeActions.clipboard.toSet(),
        hasLength(NodeActions.clipboard.length),
      );
      for (final action in [...NodeActions.ime, ...NodeActions.clipboard]) {
        final options = NodeActionTimeouts.optionsFor(action);
        expect(options, isNotNull, reason: '$action 缺少超时配置');
      }
    });

    test('ime_predict 使用短超时，其余读写 action 不超过 30 秒', () {
      final nodes = NodeSettingsService();
      final predict = nodes.nodeCallOptionsForActionForTest(
        NodeActions.imePredict,
      )!;
      expect(predict.connectTimeout, const Duration(seconds: 4));
      expect(predict.sendTimeout, const Duration(seconds: 6));
      expect(predict.receiveTimeout, const Duration(seconds: 8));

      for (final action in [
        NodeActions.imeReportSelection,
        NodeActions.imeSyncUserModel,
        NodeActions.clipboardPush,
        NodeActions.clipboardList,
        NodeActions.clipboardDelete,
        NodeActions.clipboardClear,
        NodeActions.clipboardSetConfig,
      ]) {
        final options = nodes.nodeCallOptionsForActionForTest(action)!;
        for (final timeout in [
          options.connectTimeout,
          options.sendTimeout,
          options.receiveTimeout,
        ]) {
          expect(timeout, isNotNull, reason: action);
          expect(
            timeout!.inSeconds,
            inInclusiveRange(1, 30),
            reason: '$action 超时应在 30 秒以内且大于 0',
          );
        }
      }
    });

    test('写操作不得换节点重放，读操作允许重放', () {
      for (final action in [
        NodeActions.imeReportSelection,
        NodeActions.imeUserDictManage,
        NodeActions.clipboardPush,
        NodeActions.clipboardDelete,
        NodeActions.clipboardClear,
        NodeActions.clipboardSetConfig,
      ]) {
        expect(
          NodeActionTimeouts.preventsFallback(action),
          isTrue,
          reason: '$action 是写操作，不得换地址重放',
        );
      }
      for (final action in [
        NodeActions.imeDictionaryManifest,
        NodeActions.imePredict,
        NodeActions.imeSyncUserModel,
        NodeActions.clipboardList,
        NodeActions.clipboardGetConfig,
      ]) {
        expect(
          NodeActionTimeouts.preventsFallback(action),
          isFalse,
          reason: '$action 是读操作，允许安全重放',
        );
      }
    });

    test('写操作附带 operation_id，读操作不带', () {
      for (final action in [
        NodeActions.imeReportSelection,
        NodeActions.imeUserDictManage,
        NodeActions.clipboardPush,
        NodeActions.clipboardDelete,
        NodeActions.clipboardClear,
        NodeActions.clipboardSetConfig,
      ]) {
        expect(
          NodeActionIdempotency.isWriteAction(action),
          isTrue,
          reason: action,
        );
      }
      for (final action in [
        NodeActions.imeDictionaryManifest,
        NodeActions.imePredict,
        NodeActions.imeSyncUserModel,
        NodeActions.clipboardList,
        NodeActions.clipboardGetConfig,
      ]) {
        expect(
          NodeActionIdempotency.isWriteAction(action),
          isFalse,
          reason: action,
        );
      }
    });

    test('旧节点未知 action 判定为预期不支持（不记成节点故障）', () {
      expect(
        NodeActions.isExpectedUnsupported(
          NodeActions.imeDictionaryManifest,
          Exception('ime_unknown_action: 未知输入法动作'),
        ),
        isTrue,
      );
      expect(
        NodeActions.isExpectedUnsupported(
          NodeActions.clipboardList,
          Exception('clipboard_unknown_action: 未知剪切板动作'),
        ),
        isTrue,
      );
      expect(
        NodeActions.isExpectedUnsupported(
          NodeActions.clipboardList,
          _timeoutError(),
        ),
        isFalse,
      );
    });
  });
}

Map<String, dynamic> _entryJson(
  String id, {
  required bool deleted,
  String kind = 'text',
}) {
  return <String, dynamic>{
    'item_id': id,
    'kind': kind,
    'mime': kind == 'image' ? 'image/png' : 'text/plain; charset=utf-8',
    'size': 12,
    'sha256': 'ab' * 32,
    'nonce': base64Encode(List<int>.generate(12, (i) => i)),
    'created_at': 1767225600,
    'device_id': 'dev-test',
    'deleted': deleted,
    if (!deleted) 'blob_path': '/node/clipboard/blob?item_id=$id',
  };
}
