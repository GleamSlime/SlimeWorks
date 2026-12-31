import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart';

/// 剪切板加解密失败（密钥不匹配、密文被篡改、密文格式非法等）。
///
/// 只携带可展示的中文原因，不包含密钥、明文或密文内容，可直接写日志。
class ClipboardCryptoException implements Exception {
  const ClipboardCryptoException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 跨端加密剪切板的客户端密码学原语（HKDF-SHA256 + AES-256-GCM）。
///
/// 与 Rust `clipboard_module::crypto` 保持逐字节一致：
/// - 密钥：HKDF-SHA256(ikm = UTF-8 授权码明文, salt = `slimeworks-clipboard-v1`,
///   info = `clipboard-e2e-aes-256-gcm`, len = 32)
/// - 加密：AES-256-GCM，12 字节 nonce，16 字节 tag 附在密文末尾
/// - AAD：`slimeworks-clipboard-v1|<item_id>|<kind>`
///
/// 该实现只做纯计算，不读写文件、不打日志；界面只能把解密结果留在内存里。
abstract final class ClipboardCrypto {
  /// HKDF 固定盐与上下文信息：改动会导致历史密文无法解密，必须保持稳定。
  static const String keySalt = 'slimeworks-clipboard-v1';
  static const String keyInfo = 'clipboard-e2e-aes-256-gcm';
  static const String aadPrefix = 'slimeworks-clipboard-v1';

  static const int keyLength = 32;
  static const int nonceLength = 12;
  static const int tagLength = 16;
  static const int tagBits = 128;

  /// 从节点共享凭据（授权码明文）派生 32 字节密钥。
  static Uint8List deriveKey(String secret) => hkdfSha256(
    ikm: utf8.encode(secret),
    salt: utf8.encode(keySalt),
    info: utf8.encode(keyInfo),
  );

  /// 派生密钥并返回小写十六进制（黄金向量对齐用）。
  static String deriveKeyHex(String secret) => bytesToHex(deriveKey(secret));

  /// HKDF-SHA256（RFC 5869）：一次 Extract + 一次 Expand，输出长度 [length]。
  static Uint8List hkdfSha256({
    required List<int> ikm,
    List<int> salt = const <int>[],
    List<int> info = const <int>[],
    int length = keyLength,
  }) {
    if (length <= 0 || length > 255 * 32) {
      throw ArgumentError.value(length, 'length', 'HKDF 输出长度超出范围');
    }
    final effectiveSalt = salt.isEmpty ? List<int>.filled(32, 0) : salt;
    // HKDF-Extract: PRK = HMAC-SHA256(salt, IKM)
    final prk = crypto.Hmac(crypto.sha256, effectiveSalt).convert(ikm).bytes;
    // HKDF-Expand: T(i) = HMAC-SHA256(PRK, T(i-1) || info || i)
    final output = <int>[];
    var previous = const <int>[];
    var counter = 1;
    while (output.length < length) {
      final hmac = crypto.Hmac(crypto.sha256, prk);
      final digest = hmac.convert(<int>[...previous, ...info, counter]).bytes;
      output.addAll(digest);
      previous = digest;
      counter++;
    }
    return Uint8List.fromList(output.sublist(0, length));
  }

  /// 关联数据：把条目 ID 与类型绑定进认证标签，防止密文被跨条目挪用。
  static Uint8List aad(String itemId, String kind) =>
      Uint8List.fromList(utf8.encode('$aadPrefix|$itemId|$kind'));

  /// 生成密码学安全的 12 字节随机 nonce。
  static Uint8List randomNonce([Random? random]) {
    final rng = random ?? Random.secure();
    final nonce = Uint8List(nonceLength);
    for (var i = 0; i < nonce.length; i++) {
      nonce[i] = rng.nextInt(256);
    }
    return nonce;
  }

  /// 使用指定 nonce 加密，返回「密文 + 16 字节认证标签」。
  ///
  /// 供确定性黄金向量测试与随机 nonce 入口共用。
  static Uint8List encryptWithNonce({
    required List<int> key,
    required List<int> nonce,
    required String itemId,
    required String kind,
    required List<int> plaintext,
  }) {
    _checkKeyAndNonce(key, nonce);
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        true,
        AEADParameters(
          KeyParameter(Uint8List.fromList(key)),
          tagBits,
          Uint8List.fromList(nonce),
          aad(itemId, kind),
        ),
      );
    try {
      return cipher.process(Uint8List.fromList(plaintext));
    } catch (_) {
      throw const ClipboardCryptoException('剪切板内容加密失败');
    }
  }

  /// 随机 nonce 加密：返回 `(nonce, 密文含 16 字节标签)`。
  static ({Uint8List nonce, Uint8List ciphertext}) encrypt({
    required List<int> key,
    required String itemId,
    required String kind,
    required List<int> plaintext,
    Random? random,
  }) {
    final nonce = randomNonce(random);
    final ciphertext = encryptWithNonce(
      key: key,
      nonce: nonce,
      itemId: itemId,
      kind: kind,
      plaintext: plaintext,
    );
    return (nonce: nonce, ciphertext: ciphertext);
  }

  /// 解密并校验关联数据；密钥不匹配、密文被篡改或格式非法都抛
  /// [ClipboardCryptoException]，错误文案不泄露任何内容。
  static Uint8List decryptWithNonce({
    required List<int> key,
    required List<int> nonce,
    required String itemId,
    required String kind,
    required List<int> ciphertext,
  }) {
    _checkKeyAndNonce(key, nonce);
    if (ciphertext.length < tagLength) {
      throw const ClipboardCryptoException('剪切板密文长度无效');
    }
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        false,
        AEADParameters(
          KeyParameter(Uint8List.fromList(key)),
          tagBits,
          Uint8List.fromList(nonce),
          aad(itemId, kind),
        ),
      );
    try {
      return cipher.process(Uint8List.fromList(ciphertext));
    } catch (_) {
      // 认证失败无法区分「密钥不匹配」与「密文被改动」，统一按同一条提示处理。
      throw const ClipboardCryptoException('剪切板条目解密失败：密钥不匹配或密文损坏');
    }
  }

  /// 内容 SHA-256（明文），小写十六进制，用于去重与完整性校验。
  static String sha256Hex(List<int> data) =>
      crypto.sha256.convert(data).toString();

  static String bytesToHex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static Uint8List hexToBytes(String hex) {
    final normalized = hex.trim().toLowerCase();
    if (normalized.length.isOdd) {
      throw const FormatException('十六进制长度必须为偶数');
    }
    final result = Uint8List(normalized.length ~/ 2);
    for (var i = 0; i < result.length; i++) {
      final byte = int.tryParse(
        normalized.substring(i * 2, i * 2 + 2),
        radix: 16,
      );
      if (byte == null) {
        throw const FormatException('十六进制内容非法');
      }
      result[i] = byte;
    }
    return result;
  }

  static void _checkKeyAndNonce(List<int> key, List<int> nonce) {
    if (key.length != keyLength) {
      throw const ClipboardCryptoException('剪切板密钥长度必须为 32 字节');
    }
    if (nonce.length != nonceLength) {
      throw const ClipboardCryptoException('剪切板随机数长度必须为 12 字节');
    }
  }
}
