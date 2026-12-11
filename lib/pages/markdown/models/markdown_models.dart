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
  if (ref.isEmpty ||
      ref.length > 160 ||
      ref.contains('?') ||
      ref.contains('#') ||
      ref.contains('%')) {
    return false;
  }
  final name = ref.replaceAll('\\', '/');
  if (name != ref || name == '.' || name == '..' || name.contains('/')) {
    return false;
  }
  return RegExp(
    r'^[A-Za-z0-9_-]+\.(?:png|jpg|gif|webp)$',
    caseSensitive: false,
  ).hasMatch(ref);
}

class MarkdownFolder {
  const MarkdownFolder({
    required this.id,
    required this.parentId,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String parentId;
  final String name;
  final int createdAt;
  final int updatedAt;

  factory MarkdownFolder.fromJson(Map<String, dynamic> json) => MarkdownFolder(
    id: json['id']?.toString() ?? '',
    parentId: json['parent_id']?.toString() ?? '',
    name: json['name']?.toString() ?? '',
    createdAt: markdownInt(json['created_at']),
    updatedAt: markdownInt(json['updated_at']),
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
  });

  final String id;
  final String folderId;
  final String title;
  final int version;
  final int size;
  final int createdAt;
  final int updatedAt;

  String get displayTitle => markdownDisplayTitle(title);

  MarkdownDocument copyWith({String? folderId, String? title, int? version, int? size}) {
    return MarkdownDocument(
      id: id,
      folderId: folderId ?? this.folderId,
      title: title ?? this.title,
      version: version ?? this.version,
      size: size ?? this.size,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }

  factory MarkdownDocument.fromJson(Map<String, dynamic> json) => MarkdownDocument(
    id: json['id']?.toString() ?? '',
    folderId: json['folder_id']?.toString() ?? '',
    title: json['title']?.toString() ?? '',
    version: markdownInt(json['version']),
    size: markdownInt(json['size']),
    createdAt: markdownInt(json['created_at']),
    updatedAt: markdownInt(json['updated_at']),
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
  const MarkdownDocumentContent({required this.document, required this.content});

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
  const MarkdownImageUpload({required this.ref, required this.markdown});

  final String ref;
  final String markdown;

  factory MarkdownImageUpload.fromJson(Map<String, dynamic> json) =>
      MarkdownImageUpload(
        ref: json['ref']?.toString() ?? '',
        markdown: json['markdown']?.toString() ?? '',
      );
}

class MarkdownException implements Exception {
  const MarkdownException(this.message, {this.code = 'markdown_error'});

  final String message;
  final String code;

  bool get isConflict => code == 'markdown_version_conflict';

  factory MarkdownException.from(Object error) {
    final text = error.toString().replaceFirst('Exception: ', '').trim();
    final separator = text.indexOf(':');
    final possibleCode = separator > 0 ? text.substring(0, separator) : text;
    final code = possibleCode.startsWith('markdown_')
        ? possibleCode
        : 'markdown_error';
    return MarkdownException(text, code: code);
  }

  @override
  String toString() => message;
}
