import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pointycastle/export.dart';

/// macOS 本机加密文件凭据后端。
///
/// 经典登录钥匙串的 ACL 与应用签名身份绑定，本地 ad-hoc 包、CI 自签证书
/// 和正式 Developer ID 之间切换时可能反复要求输入钥匙串密码。这个后端把
/// 凭据放到 App 支持目录，使用机器标识派生密钥和 AES-GCM 加密，完全不调用
/// Security.framework，因此不会弹钥匙串授权框。
///
/// 安全边界：密文文件和 0600 权限只能防止文件被直接复制后读取；它不能抵御
/// 同一用户会话中能够读取进程内存/模拟进程的恶意程序。
class MacOSFileSecretStore {
  MacOSFileSecretStore({
    Future<Directory> Function()? directoryProvider,
    Future<String> Function()? machineIdProvider,
  }) : _directoryProvider = directoryProvider ?? _defaultDirectoryProvider,
       _machineIdProvider = machineIdProvider ?? _defaultMachineIdProvider;

  static const String _fileName = 'secure_store.json';
  static const String _machineKeyFileName = '.secure_store_machine_key';
  static const String _keyDomain = 'SlimeWorks.macOS.credentials.v1';

  final Future<Directory> Function() _directoryProvider;
  final Future<String> Function() _machineIdProvider;
  final Random _random = Random.secure();
  Future<void> _queue = Future<void>.value();
  Future<Uint8List>? _masterKey;

  Future<Directory> get _directory => _directoryProvider();

  Future<File> get _file async {
    final dir = await _directory;
    return File('${dir.path}/$_fileName');
  }

  static Future<Directory> _defaultDirectoryProvider() async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/secure_credentials');
  }

  static Future<String> _defaultMachineIdProvider() async {
    try {
      final info = await DeviceInfoPlugin().macOsInfo;
      final guid = info.systemGUID?.trim() ?? '';
      if (guid.isNotEmpty) return 'guid:$guid';
    } catch (_) {
      // 某些受限环境可能拿不到 IOPlatformUUID，下面退回本地随机机器密钥。
    }
    return 'local-key';
  }

  Future<Uint8List> _loadOrCreateLocalMachineKey(Directory dir) async {
    final file = File('${dir.path}/$_machineKeyFileName');
    if (await file.exists()) {
      final bytes = await file.readAsBytes();
      if (bytes.length == 32) return bytes;
      throw StateError('本机凭据机器密钥损坏');
    }
    final bytes = Uint8List(32);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = _random.nextInt(256);
    }
    await _writeBytesAtomically(file, bytes);
    return bytes;
  }

  Future<Uint8List> _masterKeyBytes() {
    return _masterKey ??= () async {
      final machineId = await _machineIdProvider();
      var material = utf8.encode('$_keyDomain|$machineId');
      if (machineId == 'local-key') {
        final dir = await _directory;
        await dir.create(recursive: true);
        await _chmodDirectory0700(dir);
        material = await _loadOrCreateLocalMachineKey(dir);
      }
      return Uint8List.fromList(sha256.convert(material).bytes);
    }();
  }

  Future<T> _serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, stack) {
        completer.completeError(e, stack);
      }
    });
    return completer.future;
  }

  Future<Map<String, String>> _readEntries() async {
    final file = await _file;
    if (!await file.exists()) return <String, String>{};
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) {
      throw StateError('凭据文件为空，拒绝覆盖');
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic> || decoded['version'] != 1) {
      throw StateError('凭据文件格式或版本不受支持');
    }
    final rawEntries = decoded['entries'];
    if (rawEntries is! Map) {
      throw StateError('凭据文件 entries 字段无效');
    }
    final key = await _masterKeyBytes();
    final result = <String, String>{};
    for (final entry in rawEntries.entries) {
      final name = entry.key;
      final box = entry.value;
      if (name is! String || box is! String) {
        throw StateError('凭据条目格式无效');
      }
      result[name] = _decryptValue(key, name, box);
    }
    return result;
  }

  String _encryptValue(Uint8List key, String entryKey, String value) {
    final nonce = Uint8List(12);
    for (var i = 0; i < nonce.length; i++) {
      nonce[i] = _random.nextInt(256);
    }
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        true,
        AEADParameters(
          KeyParameter(key),
          128,
          nonce,
          Uint8List.fromList(utf8.encode('$_keyDomain|$entryKey')),
        ),
      );
    final encrypted = cipher.process(Uint8List.fromList(utf8.encode(value)));
    final box = Uint8List(nonce.length + encrypted.length)
      ..setRange(0, nonce.length, nonce)
      ..setRange(nonce.length, nonce.length + encrypted.length, encrypted);
    return base64Encode(box);
  }

  String _decryptValue(Uint8List key, String entryKey, String encoded) {
    final box = base64Decode(encoded);
    if (box.length <= 12 + 16) {
      throw StateError('凭据密文长度无效: $entryKey');
    }
    final nonce = Uint8List.sublistView(box, 0, 12);
    final ciphertext = Uint8List.sublistView(box, 12);
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        false,
        AEADParameters(
          KeyParameter(key),
          128,
          nonce,
          Uint8List.fromList(utf8.encode('$_keyDomain|$entryKey')),
        ),
      );
    try {
      final plain = cipher.process(ciphertext);
      return utf8.decode(plain);
    } catch (_) {
      // 不把 key 以外的密文/明文写进日志；调用方决定保留旧明文以便恢复。
      throw StateError('凭据解密或完整性校验失败: $entryKey');
    }
  }

  Future<void> _writeEntries(Map<String, String> entries) async {
    final dir = await _directory;
    await dir.create(recursive: true);
    await _chmodDirectory0700(dir);
    final key = await _masterKeyBytes();
    final encrypted = <String, String>{};
    for (final entry in entries.entries) {
      encrypted[entry.key] = _encryptValue(key, entry.key, entry.value);
    }
    final payload = const JsonEncoder.withIndent(
      '  ',
    ).convert(<String, dynamic>{'version': 1, 'entries': encrypted});
    final file = await _file;
    await _writeStringAtomically(file, payload);
  }

  Future<void> _chmodDirectory0700(Directory dir) async {
    if (!Platform.isMacOS) return;
    final result = await Process.run('/bin/chmod', ['700', dir.path]);
    if (result.exitCode != 0) {
      throw StateError('设置凭据目录权限失败');
    }
  }

  Future<void> _writeStringAtomically(File target, String content) async {
    await _writeBytesAtomically(
      target,
      Uint8List.fromList(utf8.encode(content)),
    );
  }

  Future<void> _writeBytesAtomically(File target, List<int> bytes) async {
    final parent = target.parent;
    final temp = File(
      '${parent.path}/.${target.uri.pathSegments.last}.tmp-'
      '${_random.nextInt(1 << 32).toRadixString(16)}',
    );
    try {
      await temp.writeAsBytes(bytes, flush: true);
      if (Platform.isMacOS) {
        final result = await Process.run('/bin/chmod', ['600', temp.path]);
        if (result.exitCode != 0) {
          throw StateError('设置凭据文件权限失败');
        }
      }
      await temp.rename(target.path);
    } finally {
      if (await temp.exists()) {
        await temp.delete();
      }
    }
  }

  Future<String?> read(String key) => _serialized(() async {
    final entries = await _readEntries();
    return entries[key];
  });

  Future<Map<String, String>> readAll() => _serialized(_readEntries);

  Future<bool> write(String key, String value) => _serialized(() async {
    try {
      // 先完整读取并验证旧文件；任何一条损坏都拒绝覆盖，避免丢掉其他凭据。
      final entries = await _readEntries();
      if (value.isEmpty) {
        if (entries.remove(key) != null) await _writeEntries(entries);
        return true;
      }
      if (entries[key] == value) return true;
      entries[key] = value;
      await _writeEntries(entries);
      return true;
    } catch (_) {
      // 调用方（SecureStore）会据此保留 SharedPreferences 中的旧明文，
      // 不能在密文损坏/密钥不匹配时继续覆盖整个文件。
      return false;
    }
  });

  Future<void> delete(String key) => _serialized(() async {
    final entries = await _readEntries();
    if (entries.remove(key) != null) {
      await _writeEntries(entries);
    }
  });

  Future<void> deleteAll() => _serialized(() async {
    final file = await _file;
    if (await file.exists()) await file.delete();
  });
}

/// 适配 flutter_secure_storage 的平台接口，使现有直接调用也自动走文件后端。
class MacOSFileSecureStorage extends FlutterSecureStoragePlatform {
  MacOSFileSecureStorage({MacOSFileSecretStore? store})
    : _store = store ?? MacOSFileSecretStore();

  final MacOSFileSecretStore _store;

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) => _store.read(key);

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async {
    final ok = await _store.write(key, value);
    if (!ok) {
      // SecureStore 只有收到异常才会保留 SharedPreferences 里的旧明文。
      throw StateError('加密凭据写入失败: $key');
    }
  }

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) => _store.delete(key);

  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) async => (await _store.read(key))?.isNotEmpty ?? false;

  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) =>
      _store.readAll();

  @override
  Future<void> deleteAll({required Map<String, String> options}) =>
      _store.deleteAll();
}
