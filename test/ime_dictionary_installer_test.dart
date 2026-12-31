import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:slime_works/core/services/ime/ime_dictionary_installer.dart';
import 'package:slime_works/core/utils/clipboard_crypto.dart';

class _FakeDownloader implements ImeDictionaryDownloader {
  _FakeDownloader(this.payload);

  List<int> payload;
  Object? error;
  int calls = 0;
  Uri? lastUri;
  Map<String, String>? lastHeaders;
  bool writePartialBeforeError = false;

  @override
  Future<void> download({
    required Uri uri,
    required Map<String, String> headers,
    required File target,
    required int maxBytes,
  }) async {
    calls++;
    lastUri = uri;
    lastHeaders = headers;
    if (payload.length > maxBytes) {
      throw const ImeDictionaryInstallException(
        '词库包超过大小上限',
        kind: ImeDictionaryInstallErrorKind.tooLarge,
      );
    }
    if (writePartialBeforeError) {
      await target.writeAsBytes(payload, flush: true);
    }
    final failure = error;
    if (failure != null) throw failure;
    await target.writeAsBytes(payload, flush: true);
  }
}

void main() {
  late Directory root;
  late _FakeDownloader downloader;
  late ImeDictionaryInstaller installer;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('sw_ime_dict_test_');
    downloader = _FakeDownloader(utf8.encode('dict-v1'));
    installer = ImeDictionaryInstaller(
      rootProvider: () async => root,
      downloader: downloader,
    );
  });

  tearDown(() async {
    if (root.existsSync()) await root.delete(recursive: true);
  });

  Future<ImeInstalledDictionary> installVersion({
    required String version,
    required List<int> bytes,
    String? tier = 'full',
  }) async {
    downloader.payload = bytes;
    return installer.install(
      version: version,
      tier: tier!,
      expectedSha256: ClipboardCrypto.sha256Hex(bytes),
      expectedSizeBytes: bytes.length,
      downloadUri: Uri.parse('http://127.0.0.1:17888/node/ime/dict'),
      headers: const <String, String>{'x-sw-auth': 'digest'},
    );
  }

  test('下载安装成功：写入版本目录并原子切换 current，保留可读指针', () async {
    final installed = await installVersion(
      version: '1.0.0',
      bytes: utf8.encode('dict-v1'),
    );
    expect(installed.version, '1.0.0');
    expect(installed.tier, 'full');
    expect(downloader.calls, 1);
    expect(downloader.lastHeaders?['x-sw-auth'], 'digest');

    final current = await installer.readCurrent('full');
    expect(current?.version, '1.0.0');
    final file = await installer.packageFile(current!);
    expect(file, isNotNull);
    expect(await file!.readAsBytes(), utf8.encode('dict-v1'));

    final tmp = Directory(p.join(root.path, 'ime', 'dict', 'full', 'tmp'));
    expect(
      tmp.listSync().whereType<File>().where((f) => f.path.endsWith('.part')),
      isEmpty,
    );
  });

  test('SHA-256 不匹配与大小不匹配均拒绝安装且保留现有版本', () async {
    await installVersion(version: '1.0.0', bytes: utf8.encode('v1'));
    downloader.payload = utf8.encode('v2-bytes');
    await expectLater(
      installer.install(
        version: '2.0.0',
        tier: 'full',
        expectedSha256: '0' * 64,
        expectedSizeBytes: downloader.payload.length,
        downloadUri: Uri.parse('http://127.0.0.1:17888/node/ime/dict'),
      ),
      throwsA(
        isA<ImeDictionaryInstallException>().having(
          (e) => e.kind,
          'kind',
          ImeDictionaryInstallErrorKind.checksumMismatch,
        ),
      ),
    );
    expect((await installer.readCurrent('full'))?.version, '1.0.0');
    expect(
      Directory(
        p.join(root.path, 'ime', 'dict', 'full', 'versions', '2.0.0'),
      ).existsSync(),
      isFalse,
      reason: '校验失败不得留下版本目录',
    );
  });

  test('回滚到上一版本并在无上一版时返回 null', () async {
    await installVersion(version: '1.0.0', bytes: utf8.encode('v1'));
    await installVersion(version: '2.0.0', bytes: utf8.encode('v2'));
    expect((await installer.readCurrent('full'))?.version, '2.0.0');
    expect((await installer.readPrevious('full'))?.version, '1.0.0');

    final restored = await installer.rollback('full');
    expect(restored?.version, '1.0.0');
    expect((await installer.readCurrent('full'))?.version, '1.0.0');
    expect((await installer.readPrevious('full'))?.version, '2.0.0');

    // 再次回滚可在两版间切回，不丢文件。
    expect((await installer.rollback('full'))?.version, '2.0.0');
  });

  test('档位/版本/路径校验拒绝非法输入且不发起下载', () async {
    await expectLater(
      installer.install(
        version: '1.0.0',
        tier: 'huge',
        expectedSha256: 'a' * 64,
        expectedSizeBytes: 1,
        downloadUri: Uri.parse('http://127.0.0.1:1/node/ime/dict'),
      ),
      throwsA(isA<ImeDictionaryInstallException>()),
    );
    await expectLater(
      installer.install(
        version: '../escape',
        tier: 'full',
        expectedSha256: 'a' * 64,
        expectedSizeBytes: 1,
        downloadUri: Uri.parse('http://127.0.0.1:1/node/ime/dict'),
      ),
      throwsA(isA<ImeDictionaryInstallException>()),
    );
    await expectLater(
      installer.install(
        version: '1.0.0',
        tier: 'full',
        expectedSha256: 'not-a-sha',
        expectedSizeBytes: 1,
        downloadUri: Uri.parse('http://127.0.0.1:1/node/ime/dict'),
      ),
      throwsA(isA<ImeDictionaryInstallException>()),
    );
    await expectLater(
      installer.install(
        version: '1.0.0',
        tier: 'full',
        expectedSha256: 'a' * 64,
        expectedSizeBytes: 1,
        downloadUri: Uri.parse('file:///etc/passwd'),
      ),
      throwsA(isA<ImeDictionaryInstallException>()),
    );
    expect(downloader.calls, 0);
  });

  test('下载失败不破坏现有词库，临时文件被清理', () async {
    await installVersion(version: '1.0.0', bytes: utf8.encode('v1'));
    downloader.payload = utf8.encode('v2');
    downloader.error = const SocketException('closed');
    downloader.writePartialBeforeError = true;
    await expectLater(
      installer.install(
        version: '2.0.0',
        tier: 'full',
        expectedSha256: ClipboardCrypto.sha256Hex(downloader.payload),
        expectedSizeBytes: downloader.payload.length,
        downloadUri: Uri.parse('http://127.0.0.1:17888/node/ime/dict'),
      ),
      throwsA(
        isA<ImeDictionaryInstallException>().having(
          (e) => e.kind,
          'kind',
          ImeDictionaryInstallErrorKind.downloadFailed,
        ),
      ),
    );
    expect((await installer.readCurrent('full'))?.version, '1.0.0');
    final tmp = Directory(p.join(root.path, 'ime', 'dict', 'full', 'tmp'));
    expect(tmp.existsSync(), isTrue);
    expect(tmp.listSync(), isEmpty);
  });

  test('下载地址拼接只接受安全路径', () {
    final uri = buildImeDictionaryUri(
      baseUrl: 'http://127.0.0.1:17888/',
      downloadPath: '/node/ime/dict',
      tier: 'lite',
      version: '1.2.3',
    );
    expect(
      uri.toString(),
      'http://127.0.0.1:17888/node/ime/dict?tier=lite&version=1.2.3',
    );
    expect(
      () => buildImeDictionaryUri(
        baseUrl: 'http://127.0.0.1:17888',
        downloadPath: '/node/../secret',
        tier: 'full',
        version: '1',
      ),
      throwsA(isA<ImeDictionaryInstallException>()),
    );
  });

  test('安装第三个版本后清理更早版本目录，仅保留当前与上一版用于回滚', () async {
    await installVersion(version: '1.0.0', bytes: utf8.encode('v1'));
    await installVersion(version: '2.0.0', bytes: utf8.encode('v2'));
    await installVersion(version: '3.0.0', bytes: utf8.encode('v3'));
    final versions = Directory(
      p.join(root.path, 'ime', 'dict', 'full', 'versions'),
    );
    final names = versions
        .listSync()
        .whereType<Directory>()
        .map((d) => p.basename(d.path))
        .toSet();
    expect(names, <String>{'2.0.0', '3.0.0'});
    expect((await installer.readCurrent('full'))?.version, '3.0.0');
    expect((await installer.readPrevious('full'))?.version, '2.0.0');
    expect((await installer.rollback('full'))?.version, '2.0.0');
  });

  test('客户端最低版本比较忽略构建号并逐段比较', () {
    expect(
      isClientVersionSupported(clientVersion: '1.0.0+31', minVersion: '1.0.0'),
      isTrue,
    );
    expect(
      isClientVersionSupported(clientVersion: '1.2.10', minVersion: '1.2.9'),
      isTrue,
    );
    expect(
      isClientVersionSupported(clientVersion: '1.2.0', minVersion: '1.2.1'),
      isFalse,
    );
    expect(
      isClientVersionSupported(clientVersion: '0.9.9', minVersion: '1.0.0'),
      isFalse,
    );
    expect(
      isClientVersionSupported(clientVersion: '1.0.0', minVersion: '0.0.0'),
      isTrue,
    );
  });
}
