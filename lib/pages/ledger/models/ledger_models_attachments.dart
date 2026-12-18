part of 'ledger_models.dart';

/// 流水附件。
///
/// [bytes] 只用于新建流水尚未落库时的本地暂存，序列化时不会带上。
class LedgerAttachment {
  const LedgerAttachment({
    this.id = 0,
    this.txId = 0,
    this.fileName = '',
    this.mimeType = '',
    this.sizeBytes = 0,
    this.path = '',
    this.bytes,
  });

  final int id;
  final int txId;
  final String fileName;
  final String mimeType;
  final int sizeBytes;
  final String path;

  /// 待上传的原始字节；已落库附件为 null
  final List<int>? bytes;

  bool get isImage => mimeType.startsWith('image/');

  String get sizeLabel {
    if (sizeBytes <= 0) return '';
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) return '${(sizeBytes / 1024).toStringAsFixed(0)} KB';
    return '${(sizeBytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'tx_id': txId,
    'file_name': fileName,
    'mime_type': mimeType,
    'size_bytes': sizeBytes,
    'path': path,
  };

  factory LedgerAttachment.fromJson(Map<String, dynamic> j) => LedgerAttachment(
    id: _i(j, 'id'),
    txId: _i(j, 'tx_id'),
    fileName: _s(j, 'file_name'),
    mimeType: _s(j, 'mime_type'),
    sizeBytes: _i(j, 'size_bytes'),
    path: _s(j, 'path'),
  );
}

/// 一次备份的元信息
class LedgerBackup {
  const LedgerBackup({
    this.id = 0,
    this.fileName = '',
    this.sizeBytes = 0,
    this.createdAt = '',
  });

  final int id;
  final String fileName;
  final int sizeBytes;
  final String createdAt;

  String get sizeLabel {
    if (sizeBytes < 1024 * 1024) return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    return '${(sizeBytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'file_name': fileName,
    'size_bytes': sizeBytes,
    'created_at': createdAt,
  };

  factory LedgerBackup.fromJson(Map<String, dynamic> j) => LedgerBackup(
    id: _i(j, 'id'),
    fileName: _s(j, 'file_name'),
    sizeBytes: _i(j, 'size_bytes'),
    createdAt: _s(j, 'created_at'),
  );
}
