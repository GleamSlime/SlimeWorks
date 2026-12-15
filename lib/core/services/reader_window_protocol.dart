import 'package:slime_rust/rust/api/novel_reader.dart';

enum ReaderWindowKind { localReader, remoteReader }

/// macOS Runner 中隐藏整个应用窗口的原生通道，Swift 侧有同名常量。
const String kAppWindowVisibilityChannel = 'slime/app_window_visibility';
const String kHideAllWindowsMethod = 'hideAllWindows';

/// 主窗口传给第二阅读引擎的启动参数。
///
/// 只包含书目和节点标识；节点授权仍由第二进程从安全存储读取，不能把口令或
/// token 放进窗口参数、URL 或日志。
class ReaderWindowPayload {
  const ReaderWindowPayload._({
    required this.kind,
    required this.novel,
    this.nodeId,
    this.nodeName,
  });

  factory ReaderWindowPayload.local(NovelMetadata novel) =>
      ReaderWindowPayload._(kind: ReaderWindowKind.localReader, novel: novel);

  factory ReaderWindowPayload.remote(
    NovelMetadata novel, {
    required String nodeId,
    required String nodeName,
  }) => ReaderWindowPayload._(
    kind: ReaderWindowKind.remoteReader,
    novel: novel,
    nodeId: _required(nodeId, 'nodeId'),
    nodeName: nodeName.trim(),
  );

  factory ReaderWindowPayload.decode(Object? raw) {
    if (raw is! Map) throw const FormatException('窗口参数必须是 JSON 对象');
    final json = Map<String, Object?>.from(raw);
    if (json['version'] != currentVersion) {
      throw const FormatException('不支持的阅读窗口参数版本');
    }
    final kind = switch (json['kind']) {
      'local-reader' => ReaderWindowKind.localReader,
      'remote-reader' => ReaderWindowKind.remoteReader,
      _ => throw const FormatException('未知阅读窗口类型'),
    };
    final novelJson = json['novel'];
    if (novelJson is! Map) {
      throw const FormatException('缺少书籍元数据');
    }
    final novel = _decodeNovel(Map<String, Object?>.from(novelJson));
    if (kind == ReaderWindowKind.remoteReader) {
      return ReaderWindowPayload.remote(
        novel,
        nodeId: _required(json['nodeId'], 'nodeId'),
        nodeName: (json['nodeName'] ?? '').toString(),
      );
    }
    return ReaderWindowPayload.local(novel);
  }

  static const int currentVersion = 1;

  final ReaderWindowKind kind;
  final NovelMetadata novel;
  final String? nodeId;
  final String? nodeName;

  bool get isRemote => kind == ReaderWindowKind.remoteReader;

  String get rawNovelId {
    const prefix = 'remote:';
    if (!novel.id.startsWith(prefix)) return novel.id;
    final rest = novel.id.substring(prefix.length);
    final separator = rest.indexOf(':');
    return separator < 0 ? rest : rest.substring(separator + 1);
  }

  String get windowId => isRemote
      ? 'remote:${_required(nodeId, 'nodeId')}:$rawNovelId'
      : 'local:${novel.id}';

  Map<String, Object?> toJson() => {
    'version': currentVersion,
    'kind': switch (kind) {
      ReaderWindowKind.localReader => 'local-reader',
      ReaderWindowKind.remoteReader => 'remote-reader',
    },
    if (nodeId != null) 'nodeId': nodeId,
    if (nodeName != null) 'nodeName': nodeName,
    'novel': _encodeNovel(novel),
  };

  static Map<String, Object?> _encodeNovel(NovelMetadata novel) => {
    'id': novel.id,
    'title': novel.title,
    'author': novel.author,
    'filePath': novel.filePath,
    'format': novel.format.index,
    'fileSize': novel.fileSize.toString(),
    'modifiedAt': novel.modifiedAt.toString(),
    'addedAt': novel.addedAt.toString(),
    'progress': novel.progress,
    'lastReadAt': novel.lastReadAt?.toString(),
    'coverPath': novel.coverPath,
    'folderId': novel.folderId,
    'customOrder': novel.customOrder,
    'isFavorite': novel.isFavorite,
    'tags': novel.tags,
    'notes': novel.notes,
  };

  static NovelMetadata _decodeNovel(Map<String, Object?> json) {
    final formatIndex = _int(json['format'], 'format');
    if (formatIndex < 0 || formatIndex >= NovelFormat.values.length) {
      throw const FormatException('不支持的书籍格式');
    }
    final tags = json['tags'];
    if (tags is! List) throw const FormatException('书籍标签格式错误');
    return NovelMetadata(
      id: _required(json['id'], 'id'),
      title: _required(json['title'], 'title'),
      author: _optional(json['author']),
      filePath: _required(json['filePath'], 'filePath'),
      format: NovelFormat.values[formatIndex],
      fileSize:
          BigInt.tryParse(_required(json['fileSize'], 'fileSize')) ??
          (throw const FormatException('fileSize 无效')),
      modifiedAt: _int(json['modifiedAt'], 'modifiedAt'),
      addedAt: _int(json['addedAt'], 'addedAt'),
      progress: _double(json['progress'], 'progress'),
      lastReadAt: json['lastReadAt'] == null
          ? null
          : _int(json['lastReadAt'], 'lastReadAt'),
      coverPath: _optional(json['coverPath']),
      folderId: _optional(json['folderId']),
      customOrder: json['customOrder'] == null
          ? null
          : _int(json['customOrder'], 'customOrder'),
      isFavorite: json['isFavorite'] == true,
      tags: tags.map((tag) => tag.toString()).toList(growable: false),
      notes: _optional(json['notes']),
    );
  }

  static String _required(Object? value, String field) {
    if (value is! String || value.trim().isEmpty) {
      throw FormatException('$field 不能为空');
    }
    return value;
  }

  static String? _optional(Object? value) => value?.toString();

  static int _int(Object? value, String field) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ??
        (throw FormatException('$field 无效'));
  }

  static double _double(Object? value, String field) {
    final parsed = value is num
        ? value.toDouble()
        : double.tryParse(value?.toString() ?? '');
    if (parsed == null || !parsed.isFinite) {
      throw FormatException('$field 无效');
    }
    return parsed.clamp(0.0, 1.0);
  }
}
