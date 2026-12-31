import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/ime/ime_dictionary_installer.dart';
import 'package:slime_works/core/services/ime/ime_shared_contract.dart';
import 'package:slime_works/core/services/ime_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';

class _FakeNodes extends NodeSettingsService {
  Map<String, dynamic> Function(String action, Map<String, dynamic> params)?
  handler;
  Object? error;

  @override
  bool get isRemoteMode => false;

  @override
  Future<Map<String, dynamic>> callLocalNodeAction({
    required String action,
    Map<String, dynamic> params = const {},
    bool silent = true,
  }) async {
    final failure = error;
    if (failure != null) throw failure;
    final data = handler?.call(action, params) ?? <String, dynamic>{};
    return <String, dynamic>{'success': true, 'data': data};
  }

  @override
  Future<Map<String, dynamic>> callNodeAction({
    required String nodeId,
    required String action,
    Map<String, dynamic> params = const {},
    bool silent = false,
  }) async => throw StateError('不应调用远程节点');
}

class _FakeInstaller extends ImeDictionaryInstaller {
  _FakeInstaller() : super(rootProvider: () async => Directory.systemTemp);

  final List<
    ({
      String version,
      String tier,
      String sha,
      int size,
      Uri uri,
      Map<String, String> headers,
    })
  >
  calls =
      <
        ({
          String version,
          String tier,
          String sha,
          int size,
          Uri uri,
          Map<String, String> headers,
        })
      >[];
  Object? failure;

  @override
  Future<ImeInstalledDictionary> install({
    required String version,
    required String tier,
    required String expectedSha256,
    required int expectedSizeBytes,
    required Uri downloadUri,
    Map<String, String> headers = const <String, String>{},
    void Function(double progress)? onProgress,
  }) async {
    calls.add((
      version: version,
      tier: tier,
      sha: expectedSha256,
      size: expectedSizeBytes,
      uri: downloadUri,
      headers: headers,
    ));
    onProgress?.call(1.0);
    final failure = this.failure;
    if (failure != null) throw failure;
    return ImeInstalledDictionary(
      version: version,
      tier: tier,
      sha256: expectedSha256,
      fileName: 'dict-$tier-$version.pkg',
      sizeBytes: expectedSizeBytes,
      installedAtMs: 123456,
    );
  }

  @override
  Future<ImeInstalledDictionary?> rollback(String tier) async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('slime_works/ime_shared');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  String? writtenJson;
  List<String>? writtenKeys;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    writtenJson = null;
    writtenKeys = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'imeSharedContainerPath':
          return '/tmp/sw_ime_shared_test';
        case 'writeImeSharedConfig':
          final args = call.arguments as Map;
          writtenJson = args['json'] as String;
          final decoded = jsonDecode(writtenJson!) as Map<String, dynamic>;
          writtenKeys = decoded.keys.toList();
          return '/tmp/sw_ime_shared_test/ime_config.json';
        case 'readImeSharedConfig':
          return writtenJson;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('共享快照只写非敏感配置并随偏好变化刷新', () async {
    final nodes = _FakeNodes();
    final service = ImeService(nodes);
    await service.init();
    await service.setSkin(ImeKeyboardSkin.blackCatPink);
    await service.setMascotEnabled(false);
    await service.setNodePredictEnabled(false);

    final ok = await service.refreshSharedSnapshot();
    expect(ok, isTrue);
    expect(service.sharedSnapshotSynced.value, isTrue);
    expect(writtenJson, isNotNull);
    final decoded = ImeSharedConfig.decode(writtenJson!)!;
    expect(decoded.skinId, ImeSkinId.blackCatPink);
    expect(decoded.mascotEnabled, isFalse);
    expect(decoded.nodePredictEnabled, isFalse);
    expect(decoded.nodeMode, ImeNodeMode.local);
    expect(decoded.nodeId, ImeSharedConfig.localNodeId);
    expect(decoded.dictVersion, '0.0.0');
    expect(writtenKeys, isNot(contains('auth_code')));
    expect(writtenKeys, isNot(contains('key')));
    expect(writtenJson, isNot(contains('auth_code')));
  });

  test('共享快照使用本地持久化的剪切板开关与保留策略', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'clipboard_enabled': true,
      'clipboard_realtime_enabled': false,
      'clipboard_max_items': 250,
      'clipboard_retention_days': 14,
    });
    final service = ImeService(_FakeNodes());
    await service.init();
    final ok = await service.refreshSharedSnapshot();
    expect(ok, isTrue);
    final config = ImeSharedConfig.decode(writtenJson!)!;
    expect(config.clipboardEnabled, isTrue);
    expect(config.clipboardRealtime, isFalse);
    expect(config.clipboardMaxItems, 250);
    expect(config.clipboardRetentionDays, 14);
  });

  test('节点词库要求更高客户端版本时拒绝下载', () async {
    final nodes = _FakeNodes();
    nodes.handler = (action, params) => <String, dynamic>{
      'supported': true,
      'ready': true,
      'version': '9.0.0',
      'tier': 'full',
      'sha256': 'c' * 64,
      'size_bytes': 10,
      'min_client_version': '99.0.0',
      'schemas': <String>['luna_pinyin'],
      'download_path': '/node/ime/dict',
    };
    final installer = _FakeInstaller();
    final service = ImeService(nodes, dictionaryInstaller: installer);
    await service.init();
    await expectLater(
      service.syncDictionary(),
      throwsA(
        isA<ImeException>().having(
          (e) => e.kind,
          'kind',
          ImeErrorKind.invalidResponse,
        ),
      ),
    );
    expect(installer.calls, isEmpty);
    expect(service.dictionaryError.value, contains('升级应用'));
  });

  test('词库同步使用当前节点地址与授权摘要，安装后刷新共享快照', () async {
    final nodes = _FakeNodes();
    nodes.handler = (action, params) {
      if (action == 'ime_dictionary_manifest') {
        return <String, dynamic>{
          'supported': true,
          'ready': true,
          'version': '2.1.0',
          'tier': 'full',
          'sha256': 'a' * 64,
          'size_bytes': 1024,
          'min_client_version': '1.0.0',
          'schemas': <String>['luna_pinyin'],
          'download_path': '/node/ime/dict',
          'schema': 'luna_pinyin',
          'platform': 'macos',
        };
      }
      return <String, dynamic>{};
    };
    nodes.localNodeAuthCode.value = ' test-secret ';
    final installer = _FakeInstaller();
    final service = ImeService(nodes, dictionaryInstaller: installer);
    await service.init();

    final installed = await service.syncDictionary();
    expect(installed.version, '2.1.0');
    expect(installer.calls, hasLength(1));
    final call = installer.calls.single;
    expect(call.tier, 'full');
    expect(call.version, '2.1.0');
    expect(call.sha, 'a' * 64);
    expect(call.uri.toString(), contains('/node/ime/dict'));
    expect(call.uri.queryParameters['tier'], 'full');
    expect(call.uri.queryParameters['version'], '2.1.0');
    expect(call.headers['X-SW-Auth'], isNotNull);
    await Future<void>.delayed(Duration.zero);
    final snapshot = ImeSharedConfig.decode(writtenJson!)!;
    expect(snapshot.dictVersion, '2.1.0');
    expect(snapshot.dictTier, 'full');
    expect(snapshot.dictSha256, 'a' * 64);
  });

  test('校验失败保留旧快照并给出可展示错误', () async {
    final nodes = _FakeNodes();
    nodes.handler = (action, params) => <String, dynamic>{
      'supported': true,
      'ready': true,
      'version': '3.0.0',
      'tier': 'full',
      'sha256': 'b' * 64,
      'size_bytes': 10,
      'schemas': <String>['luna_pinyin'],
      'download_path': '/node/ime/dict',
    };
    final installer = _FakeInstaller()
      ..failure = const ImeDictionaryInstallException(
        '词库 SHA-256 校验失败，已拒绝安装并保留现有词库',
        kind: ImeDictionaryInstallErrorKind.checksumMismatch,
      );
    final service = ImeService(nodes, dictionaryInstaller: installer);
    await service.init();
    await expectLater(
      service.syncDictionary(),
      throwsA(
        isA<ImeException>().having(
          (e) => e.kind,
          'kind',
          ImeErrorKind.invalidResponse,
        ),
      ),
    );
    expect(service.dictionaryError.value, contains('SHA-256'));
    expect(service.installedDictionary.value, isNull);
  });

  test('节点不支持时不下载并给出旧节点提示', () async {
    final nodes = _FakeNodes()
      ..error = Exception('ime_unknown_action: 未知输入法动作');
    final installer = _FakeInstaller();
    final service = ImeService(nodes, dictionaryInstaller: installer);
    await service.init();
    await expectLater(
      service.syncDictionary(),
      throwsA(
        isA<ImeException>().having(
          (e) => e.kind,
          'kind',
          ImeErrorKind.unsupported,
        ),
      ),
    );
    expect(installer.calls, isEmpty);
    expect(service.nodeStatus.value, ImeNodeStatus.unsupported);
    expect(service.dictionaryError.value, '节点版本不支持，请升级节点');
  });
}
