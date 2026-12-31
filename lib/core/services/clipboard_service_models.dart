part of 'clipboard_service.dart';

/// 剪切板操作失败原因：界面需要把「节点不支持 / 不可达 / 条目已删除 /
/// 密钥不匹配或密文损坏 / 超出大小上限」等原因明确区分。
enum ClipboardErrorKind {
  unsupported,
  unauthorized,
  unreachable,
  invalidInput,
  invalidResponse,
  invalidContent,
  deleted,
  keyMissing,
  decryptFailed,
  integrity,
  tooLarge,
  stale,
  unknown,
}

/// 剪切板业务异常：只带可展示的中文原因，不含明文、密钥或密文内容。
class ClipboardException implements Exception {
  const ClipboardException(
    this.message, {
    this.kind = ClipboardErrorKind.unknown,
  });

  final String message;
  final ClipboardErrorKind kind;

  @override
  String toString() => message;

  /// 把节点传输层/密码学异常归类为界面可区分的剪切板错误。
  factory ClipboardException.from(Object error) {
    if (error is ClipboardException) return error;
    if (error is ClipboardCryptoException) {
      return ClipboardException(
        error.message,
        kind: ClipboardErrorKind.decryptFailed,
      );
    }
    final kind = switch (ImeService.classifyNodeError(error)) {
      ImeErrorKind.unsupported => ClipboardErrorKind.unsupported,
      ImeErrorKind.unauthorized => ClipboardErrorKind.unauthorized,
      ImeErrorKind.unreachable ||
      ImeErrorKind.stale => ClipboardErrorKind.unreachable,
      _ => ClipboardErrorKind.unknown,
    };
    final message = switch (kind) {
      ClipboardErrorKind.unsupported => '节点版本不支持剪切板同步，请升级节点',
      ClipboardErrorKind.unauthorized => '节点授权失败，请核对授权码',
      ClipboardErrorKind.unreachable => '节点不可达，请检查节点是否运行或网络连接',
      _ => ImeService.cleanErrorMessage(error),
    };
    return ClipboardException(message, kind: kind);
  }
}

/// 剪切板条目的元数据（节点只返回元数据，不含明文）。
class ClipboardEntry {
  const ClipboardEntry({
    required this.itemId,
    required this.kind,
    required this.mime,
    required this.size,
    required this.sha256,
    required this.nonce,
    required this.createdAt,
    required this.deviceId,
    required this.deleted,
    this.blobPath,
  });

  final String itemId;

  /// `text` 或 `image`。
  final String kind;
  final String mime;

  /// 明文大小（字节）。
  final int size;

  /// 明文 SHA-256（小写十六进制）。
  final String sha256;

  /// AES-GCM 随机数（Base64，12 字节）。
  final String nonce;

  /// 创建时间（Unix 秒）。
  final int createdAt;
  final String deviceId;

  /// 已删除墓碑：只保留用于多端同步的元数据，密文已清理。
  final bool deleted;
  final String? blobPath;

  bool get isImage => kind == 'image';
  bool get isText => kind == 'text';

  factory ClipboardEntry.fromJson(Map<String, dynamic> json) {
    final rawPath = json['blob_path']?.toString() ?? '';
    return ClipboardEntry(
      itemId: (json['item_id'] ?? '').toString(),
      kind: (json['kind'] ?? '').toString(),
      mime: (json['mime'] ?? '').toString(),
      size: (json['size'] as num?)?.toInt() ?? 0,
      sha256: (json['sha256'] ?? '').toString(),
      nonce: (json['nonce'] ?? '').toString(),
      createdAt: (json['created_at'] as num?)?.toInt() ?? 0,
      deviceId: (json['device_id'] ?? '').toString(),
      deleted: json['deleted'] == true,
      blobPath: rawPath.isEmpty ? null : rawPath,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'item_id': itemId,
    'kind': kind,
    'mime': mime,
    'size': size,
    'sha256': sha256,
    'nonce': nonce,
    'created_at': createdAt,
    'device_id': deviceId,
    'deleted': deleted,
    if (blobPath != null) 'blob_path': blobPath,
  };
}

/// `clipboard_list` 分页拉取后的完整结果。
class ClipboardListResult {
  const ClipboardListResult({
    required this.entries,
    required this.cursor,
    required this.pagesLoaded,
  });

  final List<ClipboardEntry> entries;
  final int cursor;
  final int pagesLoaded;
}

/// 剪切板保留策略（与 Rust `ClipboardConfig` 一致：默认 100 条 / 7 天）。
class ClipboardConfig {
  const ClipboardConfig({
    this.maxItems = defaultMaxItems,
    this.retentionDays = defaultRetentionDays,
  });

  static const int defaultMaxItems = 100;
  static const int defaultRetentionDays = 7;
  static const int minItems = 1;
  static const int maxItemsLimit = 5000;
  static const int minRetentionDays = 1;
  static const int maxRetentionDays = 365;

  static const ClipboardConfig defaults = ClipboardConfig();

  final int maxItems;
  final int retentionDays;

  /// 校验保留策略取值：合法返回 null，否则返回可展示的中文错误。
  static String? validateValues({int? maxItems, int? retentionDays}) {
    if (maxItems != null && (maxItems < minItems || maxItems > maxItemsLimit)) {
      return '保留条数需在 $minItems–$maxItemsLimit 之间';
    }
    if (retentionDays != null &&
        (retentionDays < minRetentionDays ||
            retentionDays > maxRetentionDays)) {
      return '保留天数需在 $minRetentionDays–$maxRetentionDays 天之间';
    }
    return null;
  }

  String? validate() =>
      validateValues(maxItems: maxItems, retentionDays: retentionDays);

  factory ClipboardConfig.fromJson(Map<String, dynamic> json) {
    return ClipboardConfig(
      maxItems: (json['max_items'] as num?)?.toInt() ?? defaultMaxItems,
      retentionDays:
          (json['retention_days'] as num?)?.toInt() ?? defaultRetentionDays,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'max_items': maxItems,
    'retention_days': retentionDays,
  };

  @override
  bool operator ==(Object other) =>
      other is ClipboardConfig &&
      other.maxItems == maxItems &&
      other.retentionDays == retentionDays;

  @override
  int get hashCode => Object.hash(maxItems, retentionDays);
}

/// `clipboard_push` 结果。
class ClipboardPushResult {
  const ClipboardPushResult({
    required this.accepted,
    required this.duplicate,
    required this.cursor,
    required this.itemId,
  });

  final bool accepted;
  final bool duplicate;
  final int cursor;
  final String itemId;
}

/// 解密后的内存内容：文本或图片字节，调用方只能在内存中展示，禁止落盘或打日志。
class ClipboardDecryptedContent {
  const ClipboardDecryptedContent({required this.kind, this.text, this.bytes});

  final String kind;
  final String? text;
  final Uint8List? bytes;

  bool get isText => kind == 'text' && text != null;
  bool get isImage => kind == 'image' && bytes != null;
}

