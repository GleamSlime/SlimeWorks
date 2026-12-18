import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:slime_works/pages/collection/library/components/library_reading_history.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';

import 'helpers/page_golden.dart';

NovelMetadata _book(
  String id,
  String title, {
  double progress = 0,
  int? lastReadAt,
  String? author,
}) {
  return NovelMetadata(
    id: id,
    title: title,
    author: author,
    filePath: '/books/$id.txt',
    format: NovelFormat.txt,
    fileSize: BigInt.from(1024),
    modifiedAt: 0,
    addedAt: 0,
    progress: progress,
    lastReadAt: lastReadAt,
    isFavorite: false,
    tags: const <String>[],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('阅读历史弹层显示进度与相对时间，点击返回所选书籍', (tester) async {
    final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final books = <NovelMetadata>[
      _book(
        'a',
        '最近读的书',
        progress: 0.45,
        lastReadAt: nowSeconds,
        author: '某作者',
      ),
      _book('b', '很早读的书', progress: 1.0, lastReadAt: nowSeconds - 86400 * 30),
    ];
    NovelMetadata? picked;

    await pumpAppPage(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () async {
                picked = await showDialog<NovelMetadata>(
                  context: context,
                  builder: (_) => LibraryReadingHistoryDialog(novels: books),
                );
              },
              child: const Text('打开历史'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开历史'));
    await tester.pumpAndSettle();

    expect(find.text('阅读历史'), findsOneWidget);
    expect(find.text('最近读的书'), findsOneWidget);
    expect(find.text('很早读的书'), findsOneWidget);
    expect(find.textContaining('已读 45%'), findsOneWidget);
    expect(find.textContaining('今天'), findsOneWidget);

    await tester.tap(find.text('最近读的书'));
    await tester.pumpAndSettle();
    expect(picked?.id, 'a');
    expect(find.text('最近读的书'), findsNothing); // 弹层已关闭
  });

  testWidgets('lastReadAt 为毫秒时间戳时也能正确显示相对时间', (tester) async {
    final books = <NovelMetadata>[
      _book(
        'a',
        '毫秒时间戳书籍',
        progress: 0.2,
        lastReadAt: DateTime.now().millisecondsSinceEpoch,
      ),
    ];
    await pumpAppPage(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showDialog<NovelMetadata>(
                context: context,
                builder: (_) => LibraryReadingHistoryDialog(novels: books),
              ),
              child: const Text('打开历史'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开历史'));
    await tester.pumpAndSettle();
    expect(find.textContaining('今天'), findsOneWidget);
    expect(find.textContaining('1970'), findsNothing);
  });

  testWidgets('点击关闭按钮不返回书籍', (tester) async {
    final books = <NovelMetadata>[
      _book('a', '书一', progress: 0.1, lastReadAt: 1000),
    ];
    NovelMetadata? picked;
    var dialogClosed = false;

    await pumpAppPage(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () async {
                picked = await showDialog<NovelMetadata>(
                  context: context,
                  builder: (_) => LibraryReadingHistoryDialog(novels: books),
                );
                dialogClosed = true;
              },
              child: const Text('打开历史'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开历史'));
    await tester.pumpAndSettle();
    // 点击遮罩关闭（与右上角关闭按钮同一出口，弹层不返回书籍）
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(picked, isNull);
    expect(dialogClosed, isTrue);
  });
}
