import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/pages/collection/picture/components/media_item_tile.dart';
import 'package:slime_rust/rust/api/media_collection.dart' as media_api;

void main() {
  setUp(() {
    final getIt = GetIt.instance;
    if (!getIt.isRegistered<MediaPrefsService>()) {
      getIt.registerSingleton<MediaPrefsService>(MediaPrefsService());
    }
  });

  tearDown(() async {
    await GetIt.instance.reset();
  });

  testWidgets('书籍卡片显示书籍类型并响应点击，不把 TXT 当封面解码', (tester) async {
    var taps = 0;
    final item = media_api.MediaItem(
      id: 'book-1',
      collectionId: 'collection-1',
      title: '测试书籍',
      filePath: '/tmp/novel.txt',
      kind: media_api.MediaKind.book,
      fileSize: BigInt.from(1024),
      modifiedAt: 0,
      order: 0,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 220,
            height: 360,
            child: MediaItemTile(
              item: item,
              source: item.filePath,
              onTap: () => taps++,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('测试书籍'), findsOneWidget);
    expect(find.text('书籍'), findsOneWidget);
    expect(find.byType(Image), findsNothing);

    await tester.tap(find.byType(MediaItemTile));
    await tester.pump();
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });
}
