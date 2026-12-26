import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/asr/subtitle_parser.dart';

void main() {
  group('parseSrt', () {
    test('解析标准 SRT 并支持多行正文', () {
      final cues = parseSrt(
        '1\n00:00:01,000 --> 00:00:03,500\n你好\n世界\n\n'
        '2\n00:00:04,000 --> 00:00:05,200\n<i>下一句</i>\n',
      );

      expect(cues, hasLength(2));
      expect(cues[0].start, const Duration(seconds: 1));
      expect(cues[0].end, const Duration(milliseconds: 3500));
      expect(cues[0].text, '你好\n世界');
      expect(cues[1].text, '下一句');
    });

    test('兼容 BOM、CRLF 与点号毫秒', () {
      final cues = parseSrt('\uFEFF1\r\n00:00:01.5 --> 00:00:02.25\r\n测试\r\n');

      expect(cues, hasLength(1));
      expect(cues.single.start, const Duration(milliseconds: 1500));
      expect(cues.single.end, const Duration(milliseconds: 2250));
    });

    test('跳过坏块与空正文，结果按时间排序', () {
      final cues = parseSrt(
        '坏块\n\n'
        '2\n00:00:05,000 --> 00:00:06,000\n后一句\n\n'
        '3\n00:00:02,000 --> 00:00:03,000\n\n'
        '4\n00:00:01,000 --> 00:00:02,000\n前一句\n',
      );

      expect(cues.map((c) => c.text), ['前一句', '后一句']);
    });
  });

  group('subtitleTextAt', () {
    final cues = parseSrt(
      '1\n00:00:01,000 --> 00:00:03,000\n第一句\n\n'
      '2\n00:00:03,000 --> 00:00:05,000\n第二句\n',
    );

    test('命中区间边界', () {
      expect(subtitleTextAt(cues, 0), '');
      expect(subtitleTextAt(cues, 1000), '第一句');
      expect(subtitleTextAt(cues, 2999), '第一句');
      expect(subtitleTextAt(cues, 3000), '第二句');
      expect(subtitleTextAt(cues, 5000), '');
    });

    test('重叠条目合并显示', () {
      final overlapped = parseSrt(
        '1\n00:00:01,000 --> 00:00:04,000\n原文\n\n'
        '2\n00:00:02,000 --> 00:00:03,000\n译文\n',
      );
      expect(subtitleTextAt(overlapped, 2500), '原文\n译文');
    });
  });
}
