/// 单条 SRT 字幕。
class SubtitleCue {
  const SubtitleCue({
    required this.start,
    required this.end,
    required this.text,
  });

  final Duration start;
  final Duration end;
  final String text;
}

final RegExp _srtTimeLine = RegExp(
  r'(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})\s*-->\s*(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})',
);

/// 解析 SRT 文本为按开始时间排序的字幕条目。
///
/// 兼容 BOM、CRLF、点号毫秒与可选的序号行；无法识别时间轴的块直接跳过，
/// 保留多行正文（如双语字幕）。
List<SubtitleCue> parseSrt(String content) {
  final normalized = content
      .replaceFirst('\uFEFF', '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  final cues = <SubtitleCue>[];
  for (final block in normalized.split(RegExp(r'\n[ \t]*\n'))) {
    final lines = block.split('\n');
    RegExpMatch? match;
    var timeLine = -1;
    for (var i = 0; i < lines.length && i < 2; i++) {
      final found = _srtTimeLine.firstMatch(lines[i]);
      if (found != null) {
        match = found;
        timeLine = i;
        break;
      }
    }
    if (match == null) continue;
    final start = _srtDuration(match, 1);
    final end = _srtDuration(match, 5);
    if (end <= start) continue;
    final text = lines
        .sublist(timeLine + 1)
        .join('\n')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .trim();
    if (text.isEmpty) continue;
    cues.add(SubtitleCue(start: start, end: end, text: text));
  }
  cues.sort((a, b) => a.start.compareTo(b.start));
  return cues;
}

/// 取指定播放位置应显示的字幕文本；无命中返回空串。
///
/// 同一时刻存在重叠条目时按开始顺序换行合并，避免只显示其中一条。
String subtitleTextAt(List<SubtitleCue> cues, int positionMs) {
  if (cues.isEmpty) return '';
  final active = <String>[];
  for (final cue in cues) {
    if (cue.start.inMilliseconds > positionMs) break;
    if (cue.end.inMilliseconds > positionMs) active.add(cue.text);
  }
  return active.join('\n');
}

Duration _srtDuration(RegExpMatch match, int offset) {
  final hours = int.tryParse(match.group(offset) ?? '') ?? 0;
  final minutes = int.tryParse(match.group(offset + 1) ?? '') ?? 0;
  final seconds = int.tryParse(match.group(offset + 2) ?? '') ?? 0;
  final msRaw = match.group(offset + 3) ?? '0';
  final ms = int.tryParse(msRaw.padRight(3, '0').substring(0, 3)) ?? 0;
  return Duration(
    hours: hours,
    minutes: minutes,
    seconds: seconds,
    milliseconds: ms,
  );
}
