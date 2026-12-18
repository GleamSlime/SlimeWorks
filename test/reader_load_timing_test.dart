import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/utils/reader_load_timing.dart';
import 'package:slime_works/pages/novel_reader/components/reader_content.dart';
import 'package:slime_works/view_models/novel_reader_viewmodel.dart';

import 'helpers/page_golden.dart';

void main() {
  test('分页日志包含章节、模式、字符数、页数和毫秒耗时', () {
    final before = Loggers.allLogs.length;

    ReaderLoadTiming.pagination(
      chapter: 3,
      sourceLength: 200,
      html: false,
      async: true,
      pages: 12,
      elapsed: const Duration(milliseconds: 1234),
    );

    final line = Loggers.allLogs.sublist(before).single;
    expect(line, contains('[ReaderLoad]'));
    expect(line, contains('chapter=3'));
    expect(line, contains('stage=pagination'));
    expect(line, contains('type=text'));
    expect(line, contains('mode=async'));
    expect(line, contains('chars=200'));
    expect(line, contains('pages=12'));
    expect(line, contains('elapsed=1234ms'));
    expect(line, isNot(contains('正文正文')));
  });

  test('HTML 预处理与首屏日志能和同一章节关联', () {
    final before = Loggers.allLogs.length;

    ReaderLoadTiming.htmlText(
      chapter: 7,
      inputChars: 500,
      outputChars: 400,
      elapsed: const Duration(milliseconds: 12),
    );
    ReaderLoadTiming.firstFrame(
      chapter: 7,
      pages: 20,
      pageIndex: 4,
      async: false,
      elapsed: const Duration(milliseconds: 16),
    );

    final lines = Loggers.allLogs.sublist(before);
    expect(lines, hasLength(2));
    expect(lines.first, contains('stage=html_text'));
    expect(lines.first, contains('input=500 output=400 elapsed=12ms'));
    expect(lines.last, contains('stage=first_frame'));
    expect(lines.last, contains('chapter=7'));
    expect(lines.last, contains('pages=20 index=4 mode=sync'));
    expect(lines.last, contains('elapsed=16ms'));
  });

  testWidgets('真实移动端正文首屏记录 HTML、分页和首帧阶段', (tester) async {
    final vm = NovelReaderViewModel(
      NovelMetadata(
        id: 'timing-local',
        title: '计时测试',
        filePath: '/mock/timing.txt',
        format: NovelFormat.txt,
        fileSize: BigInt.one,
        modifiedAt: 0,
        addedAt: 0,
        progress: 0,
        isFavorite: false,
        tags: const [],
      ),
    );
    vm.chapters.add(NovelChapter(id: 'c0', title: '第一章', index: BigInt.zero));
    vm.currentChapterIndex.value = 0;
    vm.currentContent.value = List.generate(
      80,
      (index) => '<p>第$index段：用于验证首屏加载阶段日志的正文内容。</p>',
    ).join();
    final before = Loggers.allLogs.length;

    await pumpAppPage(
      tester,
      Scaffold(body: ReaderContent(controller: vm, paginated: true)),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final lines = Loggers.allLogs.sublist(before);
    expect(lines.any((line) => line.contains('stage=html_text')), isTrue);
    final pagination = lines.firstWhere(
      (line) => line.contains('stage=pagination'),
    );
    expect(pagination, contains('chapter=0'));
    expect(pagination, contains('type=text'));
    expect(pagination, contains('mode=sync'));
    expect(pagination, contains('pages='));
    expect(lines.any((line) => line.contains('stage=first_frame')), isTrue);

    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('大章节异步分页记录 mode=async 和首屏耗时', (tester) async {
    final vm = NovelReaderViewModel(
      NovelMetadata(
        id: 'timing-async',
        title: '异步计时测试',
        filePath: '/mock/timing-async.txt',
        format: NovelFormat.txt,
        fileSize: BigInt.one,
        modifiedAt: 0,
        addedAt: 0,
        progress: 0,
        isFavorite: false,
        tags: const [],
      ),
    );
    vm.chapters.add(NovelChapter(id: 'c0', title: '长章', index: BigInt.zero));
    vm.currentChapterIndex.value = 0;
    vm.currentContent.value = List.generate(
      1800,
      (index) => '第$index段：这是用于触发异步分片分页的较长正文内容。',
    ).join('\n');
    expect(vm.currentContent.value.length, greaterThan(40000));
    final before = Loggers.allLogs.length;

    await pumpAppPage(
      tester,
      Scaffold(body: ReaderContent(controller: vm, paginated: true)),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle(const Duration(milliseconds: 16));

    final lines = Loggers.allLogs.sublist(before);
    final pagination = lines.firstWhere(
      (line) => line.contains('stage=pagination'),
    );
    expect(pagination, contains('chapter=0'));
    expect(pagination, contains('mode=async'));
    expect(pagination, contains('pages='));
    final firstFrame = lines.firstWhere(
      (line) => line.contains('stage=first_frame'),
    );
    expect(firstFrame, contains('mode=async'));

    await unmountPage(tester);
    vm.onClose();
  });
}
