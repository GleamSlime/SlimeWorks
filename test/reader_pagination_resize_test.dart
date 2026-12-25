import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/pages/collection/library/components/remote_novel_reader_dialog.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';

import 'helpers/page_golden.dart';

const _pixel =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

class _StubNodeService extends NodeSettingsService {
  _StubNodeService(this.text);
  final String text;

  @override
  Future<Map<String, dynamic>> callNodeAction({
    required String nodeId,
    required String action,
    Map<String, dynamic> params = const <String, dynamic>{},
    bool silent = false,
  }) async {
    if (action == 'list_novel_annotations') {
      return <String, dynamic>{'data': <dynamic>[]};
    }
    throw StateError('未实现: $action');
  }

  @override
  Future<List<Map<String, dynamic>>> fetchNodeNovelContent({
    required String nodeId,
    required String filePath,
  }) async => <Map<String, dynamic>>[
    <String, dynamic>{'title': '第一章', 'index': 0},
  ];

  @override
  Future<String> fetchNodeChapterContent({
    required String nodeId,
    required String filePath,
    required int chapterIndex,
    bool inlineImages = false,
  }) async => text;

  @override
  Future<void> updateNodeNovelProgress({
    required String nodeId,
    required String novelId,
    required double progress,
  }) async {}
}

int _paginationLogCount() => Loggers.allLogs
    .where((String line) => line.contains('stage=pagination'))
    .length;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('窗口连续变化时合并分页重排，稳定后只重排一次', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await getIt.reset();
    final text = List.generate(
      40,
      (i) => '<p>第$i段：用于验证桌面窗口连续缩放时的正文分页重排行为。</p>',
    ).join();
    getIt.registerSingleton<NodeSettingsService>(
      _StubNodeService('$text<p><img src="$_pixel" height="80"/></p>'),
    );
    final metadata = NovelMetadata(
      id: 'remote:node-1:raw-book',
      title: '探针书',
      filePath: '/books/test.txt',
      format: NovelFormat.txt,
      fileSize: BigInt.from(1024),
      modifiedAt: 0,
      addedAt: 0,
      progress: 0,
      isFavorite: false,
      tags: const <String>[],
    );
    await pumpAppPage(
      tester,
      RemoteNovelReaderPage(
        metadata: metadata,
        nodeId: 'node-1',
        nodeName: '测试节点',
      ),
      size: const Size(1440, 900),
      designSize: const Size(1920, 1080),
    );
    await tester.pumpAndSettle();
    expect(_paginationLogCount(), 1, reason: '首屏正常分页一次');

    // 模拟拖动窗口/贴靠动画：每帧改一次视口宽度，持续约 120ms。
    for (var i = 0; i < 30; i++) {
      tester.view.physicalSize = Size(1440.0 + i, 900);
      tester.view.devicePixelRatio = 1;
      await tester.pump(const Duration(milliseconds: 4));
    }
    expect(
      _paginationLogCount(),
      1,
      reason: '连续视口变化期间不逐帧同步重排',
    );

    // 布局稳定后合并器触发一次重建并重新分页。
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(_paginationLogCount(), 2, reason: '稳定后只补一次重排');

    // 清理本次改过的测试视口。
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
