import 'package:path/path.dart' as p;

import 'package:slime_works/core/utils/text_encoding.dart';

/// 播放列表中的一条曲目信息。
class PlaylistEntry {
  /// 曲目路径（解析后可能已转为绝对路径）。
  final String path;

  /// 标题（可选）。
  final String? title;

  /// 时长秒数（可选，-1 表示未知）。
  final int? durationSeconds;

  const PlaylistEntry({
    required this.path,
    this.title,
    this.durationSeconds,
  });
}

bool _isAbsolutePlaylistPath(String path) {
  if (path.isEmpty) return false;
  if (p.isAbsolute(path)) return true;
  // 兼容在非 Windows 平台解析 Windows 绝对路径
  return RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path);
}

String _normalizeFileUri(String raw) {
  if (!raw.toLowerCase().startsWith('file:')) return raw;
  try {
    return Uri.parse(raw).toFilePath();
  } catch (_) {
    return raw;
  }
}

String _resolvePlaylistPath(String raw, String? baseDirectory) {
  var path = _normalizeFileUri(raw.trim());
  if (path.isEmpty) return path;
  if (baseDirectory != null &&
      baseDirectory.isNotEmpty &&
      !_isAbsolutePlaylistPath(path)) {
    path = p.normalize(p.join(baseDirectory, path));
  }
  return path;
}

String _formattedPlaylistPath(String path, String? baseDirectory) {
  if (baseDirectory != null &&
      baseDirectory.isNotEmpty &&
      _isAbsolutePlaylistPath(path)) {
    return p.relative(path, from: baseDirectory);
  }
  return path;
}

/// 解析 M3U/M3U8 文本并解析相对路径与 UTF 编码。
List<PlaylistEntry> parseM3uContent(
  String content, {
  String? baseDirectory,
}) {
  final text = stripTextBom(content);
  final entries = <PlaylistEntry>[];
  int? pendingDuration;
  String? pendingTitle;
  for (final rawLine in text.split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXTINF:')) {
      final body = line.substring('#EXTINF:'.length);
      final comma = body.indexOf(',');
      final durationRaw = comma >= 0 ? body.substring(0, comma) : body;
      final title = comma >= 0 ? body.substring(comma + 1).trim() : '';
      final duration = int.tryParse(durationRaw.trim());
      pendingDuration = duration != null && duration >= 0 ? duration : null;
      pendingTitle = title.isEmpty ? null : title;
      continue;
    }
    if (line.startsWith('#')) continue;
    entries.add(
      PlaylistEntry(
        path: _resolvePlaylistPath(line, baseDirectory),
        title: pendingTitle,
        durationSeconds: pendingDuration,
      ),
    );
    pendingDuration = null;
    pendingTitle = null;
  }
  return entries;
}

/// 解码并解析 M3U/M3U8 文件字节。
List<PlaylistEntry> parseM3uBytes(
  List<int> bytes, {
  String? baseDirectory,
}) {
  return parseM3uContent(
    decodeTextBytes(bytes),
    baseDirectory: baseDirectory,
  );
}

/// 解析 PLS 文本并解析相对路径与小节配置。
List<PlaylistEntry> parsePlsContent(
  String content, {
  String? baseDirectory,
}) {
  final text = stripTextBom(content);
  final files = <int, String>{};
  final titles = <int, String>{};
  final lengths = <int, int>{};
  final fileKey = RegExp(r'^file(\d+)$', caseSensitive: false);
  final titleKey = RegExp(r'^title(\d+)$', caseSensitive: false);
  final lengthKey = RegExp(r'^length(\d+)$', caseSensitive: false);
  for (final rawLine in text.split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('[') || line.startsWith(';')) {
      continue;
    }
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    final key = line.substring(0, eq).trim();
    final value = line.substring(eq + 1).trim();
    final fileMatch = fileKey.firstMatch(key);
    if (fileMatch != null) {
      files[int.parse(fileMatch.group(1)!)] = value;
      continue;
    }
    final titleMatch = titleKey.firstMatch(key);
    if (titleMatch != null) {
      if (value.isNotEmpty) {
        titles[int.parse(titleMatch.group(1)!)] = value;
      }
      continue;
    }
    final lengthMatch = lengthKey.firstMatch(key);
    if (lengthMatch != null) {
      final parsed = int.tryParse(value);
      if (parsed != null && parsed >= 0) {
        lengths[int.parse(lengthMatch.group(1)!)] = parsed;
      }
    }
  }
  final indices = files.keys.toList()..sort();
  return [
    for (final index in indices)
      PlaylistEntry(
        path: _resolvePlaylistPath(files[index]!, baseDirectory),
        title: titles[index],
        durationSeconds: lengths[index],
      ),
  ];
}

/// 解码并解析 PLS 文件字节。
List<PlaylistEntry> parsePlsBytes(
  List<int> bytes, {
  String? baseDirectory,
}) {
  return parsePlsContent(
    decodeTextBytes(bytes),
    baseDirectory: baseDirectory,
  );
}

/// 生成 M3U 文本；提供 baseDirectory 时输出相对路径。
String generateM3uContent(
  List<PlaylistEntry> entries, {
  String? baseDirectory,
}) {
  final buffer = StringBuffer('#EXTM3U');
  for (final entry in entries) {
    final duration = entry.durationSeconds ?? -1;
    final title = (entry.title ?? '').replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    buffer
      ..write('\n')
      ..write('#EXTINF:$duration,$title')
      ..write('\n')
      ..write(_formattedPlaylistPath(entry.path, baseDirectory));
  }
  return buffer.toString();
}

/// 生成 PLS 文本；提供 baseDirectory 时输出相对路径。
String generatePlsContent(
  List<PlaylistEntry> entries, {
  String? baseDirectory,
}) {
  final buffer = StringBuffer('[playlist]\n');
  for (var i = 0; i < entries.length; i++) {
    final index = i + 1;
    final entry = entries[i];
    final title = (entry.title ?? '').replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
    buffer
      ..write(
        'File$index=${_formattedPlaylistPath(entry.path, baseDirectory)}\n',
      )
      ..write('Title$index=$title\n')
      ..write('Length$index=${entry.durationSeconds ?? -1}\n');
  }
  buffer
    ..write('NumberOfEntries=${entries.length}\n')
    ..write('Version=2\n');
  return buffer.toString();
}
