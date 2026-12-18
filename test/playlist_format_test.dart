import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:slime_works/core/utils/playlist_format.dart';
import 'package:slime_works/view_models/music_player_viewmodel.dart';

class _FakePlaylistViewModel extends MusicPlayerViewModel {
  final List<String> importedPaths = <String>[];

  @override
  Future<void> importMusicPaths(List<String> paths) async {
    importedPaths.addAll(paths);
  }
}

void main() {
  test('解析 M3U：BOM、EXTINF、多注释与相对路径', () {
    const content = '\uFEFF#EXTM3U\r\n'
        '#EXTINF:123,歌曲 A\r\n'
        'music/a.mp3\r\n'
        '# 注释\r\n'
        'file:///tmp/b.mp3\r\n'
        'plain.mp3\r\n';
    final entries = parseM3uContent(content, baseDirectory: '/home/u/list');
    expect(entries.length, 3);
    expect(entries[0].path, '/home/u/list/music/a.mp3');
    expect(entries[0].title, '歌曲 A');
    expect(entries[0].durationSeconds, 123);
    expect(entries[1].path, '/tmp/b.mp3');
    expect(entries[1].title, isNull);
    expect(entries[2].path, '/home/u/list/plain.mp3');
  });

  test('解析 PLS：无序键、标题与时长', () {
    const content = '''
[playlist]
Length2=60
File1=one.mp3
Title1=第一首
File2=/abs/two.flac
Title2=第二首
Length1=10
NumberOfEntries=2
Version=2
''';
    final entries = parsePlsContent(content, baseDirectory: '/music');
    expect(entries.length, 2);
    expect(entries[0].path, '/music/one.mp3');
    expect(entries[0].title, '第一首');
    expect(entries[0].durationSeconds, 10);
    expect(entries[1].path, '/abs/two.flac');
    expect(entries[1].title, '第二首');
    expect(entries[1].durationSeconds, 60);
  });

  test('生成 M3U/PLS 支持相对路径并可完整回读', () {
    final entries = [
      const PlaylistEntry(
        path: '/music/album/a.mp3',
        title: 'A, 标题',
        durationSeconds: 30,
      ),
      const PlaylistEntry(path: '/music/b.mp3'),
    ];
    final m3u = generateM3uContent(entries, baseDirectory: '/music');
    expect(m3u, startsWith('#EXTM3U\n#EXTINF:30,A, 标题\nalbum/a.mp3'));
    final parsedM3u = parseM3uContent(m3u, baseDirectory: '/music');
    expect(parsedM3u.map((e) => e.path).toList(), [
      '/music/album/a.mp3',
      '/music/b.mp3',
    ]);

    final pls = generatePlsContent(entries, baseDirectory: '/music');
    expect(pls, contains('File1=album/a.mp3'));
    expect(pls, contains('NumberOfEntries=2'));
    final parsedPls = parsePlsContent(pls, baseDirectory: '/music');
    expect(parsedPls.map((e) => e.path).toList(), [
      '/music/album/a.mp3',
      '/music/b.mp3',
    ]);
    expect(parsedPls.first.durationSeconds, 30);
    expect(parsedPls[1].title, isNull);
  });

  test('导入播放列表跳过缺失文件并去重，仅导入存在的本地音频', () async {
    final dir = Directory.systemTemp.createTempSync('sw_playlist_test_');
    addTearDown(() => dir.deleteSync(recursive: true));
    File('${dir.path}/song.mp3').writeAsBytesSync([1, 2, 3]);
    final playlist = File('${dir.path}/list.m3u')
      ..writeAsStringSync(
        '#EXTM3U\n'
        '#EXTINF:10,本地\n'
        'song.mp3\n'
        'song.mp3\n'
        'missing.mp3\n'
        'https://example.com/a.mp3\n',
      );

    final vm = _FakePlaylistViewModel();
    vm.currentPlaylistId.value = 'playlist-1';
    final summary = await vm.importPlaylistFile(playlist.path);
    expect(summary.total, 4);
    expect(summary.imported, 1);
    expect(summary.missing, 2);
    expect(summary.duplicates, 1);
    expect(vm.importedPaths, ['${dir.path}/song.mp3']);
  });
}
