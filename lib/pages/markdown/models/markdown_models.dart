import 'dart:convert';
import 'dart:typed_data';

int markdownInt(Object? value) => switch (value) {
  final num number => number.toInt(),
  final String text => int.tryParse(text.trim()) ?? 0,
  _ => 0,
};

bool markdownBool(Object? value) => switch (value) {
  final bool boolean => boolean,
  final num number => number != 0,
  final String text => text == 'true' || text == '1',
  _ => false,
};

Map<String, dynamic> markdownMap(Object? value) => switch (value) {
  final Map<String, dynamic> map => map,
  final Map map => map.map((key, value) => MapEntry(key.toString(), value)),
  _ => const <String, dynamic>{},
};

List<dynamic> markdownList(Object? value) => value is List ? value : const [];

String markdownDisplayTitle(String title) {
  final trimmed = title.trim();
  if (trimmed.toLowerCase().endsWith('.md')) {
    return trimmed.substring(0, trimmed.length - 3);
  }
  return trimmed;
}

bool isMarkdownAssetRef(String ref) {
  if (ref.isEmpty || ref.length > 160) return false;
  final name = ref.replaceAll('\\', '/');
  if (name != ref || name == '.' || name == '..' || name.contains('/')) {
    return false;
  }
  // 服务端会再次校验 UUID 引用并绑定当前文档；这里只拒绝路径、控制字符
  // 和 URL 分隔符，不能按扩展名限制 PDF/ZIP 等任意附件。
  return RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(ref) && !ref.contains('..');
}

bool isMarkdownImageRef(String ref) =>
    isMarkdownAssetRef(ref) &&
    RegExp(r'\.(?:png|jpg|jpeg|gif|webp)$', caseSensitive: false).hasMatch(ref);

class MarkdownFolder {
  const MarkdownFolder({
    required this.id,
    required this.parentId,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    this.vaultId = '',
    this.locked = false,
  });

  final String id;
  final String parentId;
  final String name;
  final int createdAt;
  final int updatedAt;
  final String vaultId;
  final bool locked;

  bool get encrypted => vaultId.isNotEmpty;

  MarkdownFolder copyWith({bool? locked}) => MarkdownFolder(
    id: id,
    parentId: parentId,
    name: name,
    createdAt: createdAt,
    updatedAt: updatedAt,
    vaultId: vaultId,
    locked: locked ?? this.locked,
  );

  factory MarkdownFolder.fromJson(Map<String, dynamic> json) => MarkdownFolder(
    id: json['id']?.toString() ?? '',
    parentId: json['parent_id']?.toString() ?? '',
    name: json['name']?.toString() ?? '',
    createdAt: markdownInt(json['created_at']),
    updatedAt: markdownInt(json['updated_at']),
    vaultId: json['encrypted'] == false
        ? ''
        : json['vault_id']?.toString() ?? '',
    locked: markdownBool(json['locked']),
  );
}

class MarkdownDocument {
  const MarkdownDocument({
    required this.id,
    required this.folderId,
    required this.title,
    required this.version,
    required this.size,
    required this.createdAt,
    required this.updatedAt,
    this.vaultId = '',
    this.locked = false,
  });

  final String id;
  final String folderId;
  final String title;
  final int version;
  final int size;
  final int createdAt;
  final int updatedAt;
  final String vaultId;
  final bool locked;

  bool get encrypted => vaultId.isNotEmpty;

  String get displayTitle => markdownDisplayTitle(title);

  MarkdownDocument copyWith({
    String? folderId,
    String? title,
    int? version,
    int? size,
    String? vaultId,
    bool? locked,
  }) {
    return MarkdownDocument(
      id: id,
      folderId: folderId ?? this.folderId,
      title: title ?? this.title,
      version: version ?? this.version,
      size: size ?? this.size,
      createdAt: createdAt,
      updatedAt: updatedAt,
      vaultId: vaultId ?? this.vaultId,
      locked: locked ?? this.locked,
    );
  }

  factory MarkdownDocument.fromJson(Map<String, dynamic> json) =>
      MarkdownDocument(
        id: json['id']?.toString() ?? '',
        folderId: json['folder_id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        version: markdownInt(json['version']),
        size: markdownInt(json['size']),
        createdAt: markdownInt(json['created_at']),
        updatedAt: markdownInt(json['updated_at']),
        vaultId: json['vault_id']?.toString() ?? '',
        locked: markdownBool(json['locked']),
      );
}

class MarkdownTree {
  const MarkdownTree({
    required this.revision,
    required this.folders,
    required this.documents,
  });

  final int revision;
  final List<MarkdownFolder> folders;
  final List<MarkdownDocument> documents;

  static const empty = MarkdownTree(revision: 0, folders: [], documents: []);

  factory MarkdownTree.fromJson(Map<String, dynamic> json) => MarkdownTree(
    revision: markdownInt(json['revision']),
    folders: [
      for (final item in markdownList(json['folders']))
        if (markdownMap(item)['id']?.toString().isNotEmpty ?? false)
          MarkdownFolder.fromJson(markdownMap(item)),
    ],
    documents: [
      for (final item in markdownList(json['documents']))
        if (markdownMap(item)['id']?.toString().isNotEmpty ?? false)
          MarkdownDocument.fromJson(markdownMap(item)),
    ],
  );
}

class MarkdownDocumentContent {
  const MarkdownDocumentContent({
    required this.document,
    required this.content,
  });

  final MarkdownDocument document;
  final String content;

  factory MarkdownDocumentContent.fromJson(Map<String, dynamic> json) {
    return MarkdownDocumentContent(
      document: MarkdownDocument.fromJson(markdownMap(json['document'])),
      content: json['content']?.toString() ?? '',
    );
  }
}

class MarkdownSaveResult {
  const MarkdownSaveResult({required this.saved, this.document, this.conflict});

  final bool saved;
  final MarkdownDocument? document;
  final MarkdownDocumentContent? conflict;

  factory MarkdownSaveResult.fromJson(Map<String, dynamic> json) {
    final conflictJson = markdownMap(json['conflict']);
    return MarkdownSaveResult(
      saved: markdownBool(json['saved']),
      document: json['document'] is Map
          ? MarkdownDocument.fromJson(markdownMap(json['document']))
          : null,
      conflict: conflictJson.isNotEmpty
          ? MarkdownDocumentContent.fromJson(conflictJson)
          : null,
    );
  }
}

class MarkdownImageUpload {
  const MarkdownImageUpload({
    required this.ref,
    required this.markdown,
    this.fileName = '',
    this.size = 0,
    this.sha256 = '',
    this.isImage = true,
  });

  final String ref;
  final String markdown;
  final String fileName;
  final int size;
  final String sha256;
  final bool isImage;

  factory MarkdownImageUpload.fromJson(Map<String, dynamic> json) =>
      MarkdownImageUpload(
        ref: json['ref']?.toString() ?? '',
        markdown: json['markdown']?.toString() ?? '',
        fileName: json['file_name']?.toString() ?? '',
        size: markdownInt(json['size']),
        sha256: json['sha256']?.toString() ?? '',
        isImage: json['is_image'] is bool
            ? json['is_image'] == true
            : json['kind']?.toString() == 'image' ||
                  markdownBool(json['image']),
      );
}

class MarkdownAssetChunk {
  const MarkdownAssetChunk({
    required this.bytes,
    required this.offset,
    required this.nextOffset,
    required this.size,
    required this.eof,
    this.fileName = '',
    this.sha256 = '',
  });

  final Uint8List bytes;
  final int offset;
  final int nextOffset;
  final int size;
  final bool eof;
  final String fileName;
  final String sha256;

  factory MarkdownAssetChunk.fromJson(Map<String, dynamic> json) {
    final encoded = json['content_base64']?.toString() ?? '';
    return MarkdownAssetChunk(
      bytes: base64Decode(encoded),
      offset: markdownInt(json['offset']),
      nextOffset: markdownInt(json['next_offset']),
      size: markdownInt(json['size']),
      eof: markdownBool(json['eof']),
      fileName: json['file_name']?.toString() ?? '',
      sha256: json['sha256']?.toString() ?? '',
    );
  }
}

/// 附件上传/下载的取消令牌，在分块循环中共享同一个取消状态。
class MarkdownTransferCancelToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() => _cancelled = true;

  /// 已取消时抛出统一错误码，由调用方清理会话和临时文件。
  void throwIfCancelled() {
    if (_cancelled) {
      throw const MarkdownException(
        '已取消传输',
        code: 'markdown_transfer_cancelled',
      );
    }
  }
}

/// 附件传输进度快照，total 为 0 时表示总大小未知。
class MarkdownTransferProgress {
  const MarkdownTransferProgress({this.transferred = 0, this.total = 0});

  final int transferred;
  final int total;

  double? get fraction => total > 0
      ? (transferred / total).clamp(0.0, 1.0).toDouble()
      : null;
}

class MarkdownException implements Exception {
  const MarkdownException(this.message, {this.code = 'markdown_error'});

  final String message;
  final String code;

  bool get isConflict => code == 'markdown_version_conflict';

  factory MarkdownException.from(Object error) {
    // toString 只暴露用户消息，不能把已携带的稳定错误码重新解析丢了。
    if (error is MarkdownException) return error;
    final text = error.toString().replaceFirst('Exception: ', '').trim();
    final separator = text.indexOf(':');
    final possibleCode = separator > 0 ? text.substring(0, separator) : text;
    final embedded = RegExp(r'(markdown_[a-z0-9_]+)').firstMatch(text);
    final code = possibleCode.startsWith('markdown_')
        ? possibleCode
        : embedded?.group(1) ?? 'markdown_error';
    return MarkdownException(text, code: code);
  }

  @override
  String toString() => message;
}
