import 'package:slime_works/core/utils/text_encoding.dart';

/// 解析后的一行 LRC 歌词。
class LrcLine {
  final int startMs;
  final String text;

  const LrcLine({required this.startMs, required this.text});
}

final RegExp _lrcTimeTag = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
final RegExp _lrcOffsetTag = RegExp(
  r'\[offset:\s*([+-]?\d+)\s*\]',
  caseSensitive: false,
);

/// 解析 LRC 文本：支持一行多个时间标签、毫秒/厘秒、offset 偏移与 BOM。
List<LrcLine> parseLrc(String content) {
  final text = stripTextBom(content);
  var offsetMs = 0;
  final offsetMatch = _lrcOffsetTag.firstMatch(text);
  if (offsetMatch != null) {
    offsetMs = int.tryParse(offsetMatch.group(1)!) ?? 0;
  }
  final lines = <LrcLine>[];
  for (final rawLine in text.split(RegExp(r'\r?\n'))) {
    final matches = _lrcTimeTag.allMatches(rawLine).toList();
    if (matches.isEmpty) continue;
    final lyricText = rawLine.replaceAll(_lrcTimeTag, '').trim();
    if (lyricText.isEmpty) continue;
    for (final match in matches) {
      final minutes = int.parse(match.group(1)!);
      final seconds = int.parse(match.group(2)!);
      final fraction = match.group(3);
      var millis = 0;
      if (fraction != null) {
        if (fraction.length == 1) {
          millis = int.parse(fraction) * 100;
        } else if (fraction.length == 2) {
          millis = int.parse(fraction) * 10;
        } else {
          millis = int.parse(fraction.substring(0, 3));
        }
      }
      final start = minutes * 60 * 1000 + seconds * 1000 + millis - offsetMs;
      lines.add(LrcLine(startMs: start < 0 ? 0 : start, text: lyricText));
    }
  }
  lines.sort((a, b) {
    final cmp = a.startMs.compareTo(b.startMs);
    return cmp != 0 ? cmp : a.text.compareTo(b.text);
  });
  return lines;
}
