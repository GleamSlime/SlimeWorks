import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:slime_works/core/utils/lrc_parser.dart';
import 'package:slime_works/core/utils/text_encoding.dart';
import 'package:slime_works/view_models/music_player_viewmodel.dart';

void main() {
  test('解析 LRC 多时间标签、毫秒与 offset 并排序', () {
    final lines = parseLrc('''
[ti:示例]
[offset:100]
[00:01.50]第一行
[00:03.2][00:05.250]第二行
[00:07]第三行
[00:09.00]
''');
    expect(lines.map((e) => e.startMs).toList(), [1400, 3100, 5150, 6900]);
    expect(lines.map((e) => e.text).toList(), ['第一行', '第二行', '第二行', '第三行']);
  });

  test('解析带 BOM 的 LRC 文本', () {
    final lines = parseLrc('\uFEFF[00:00.00]开始\n[00:02.00]继续');
    expect(lines.length, 2);
    expect(lines.first.text, '开始');
    expect(lines.last.startMs, 2000);
  });

  test('文本编码解码支持 UTF-8 BOM 与 UTF-16LE BOM', () {
    final utf8Bom = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode('你好')];
    expect(decodeTextBytes(utf8Bom), '你好');

    final le = <int>[0xFF, 0xFE];
    for (final unit in 'ab'.codeUnits) {
      le
        ..add(unit & 0xFF)
        ..add((unit >> 8) & 0xFF);
    }
    expect(decodeTextBytes(le), 'ab');
  });

  test('播放器加载同名 LRC 并随位置更新高亮', () {
    final dir = Directory.systemTemp.createTempSync('sw_lrc_test_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final audio = File('${dir.path}/track.mp3')..writeAsBytesSync([]);
    File('${dir.path}/track.lrc').writeAsStringSync(
      '[00:01.00]第一句\n[00:03.00]第二句\n',
    );

    final vm = MusicPlayerViewModel();
    vm.loadLyricsForFile(audio.path);
    expect(vm.currentLyrics.length, 2);
    expect(vm.currentLyrics.first.title, '第一句');
    expect(vm.currentLyrics.first.startMs.toInt(), 1000);
    expect(vm.currentLyrics.first.trackNumber, 1);
    expect(vm.currentLyrics.last.title, '第二句');
    expect(vm.currentLyrics.last.trackNumber, 2);
    expect(vm.currentLyricIndex.value, -1);

    vm.handlePlayerPosition(1500);
    expect(vm.currentLyricIndex.value, 0);
    vm.handlePlayerPosition(3500);
    expect(vm.currentLyricIndex.value, 1);
    vm.handlePlayerPosition(100);
    expect(vm.currentLyricIndex.value, -1);
  });
}
