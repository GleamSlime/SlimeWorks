import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/collection/picture/components/media_collection_detail.dart';
import 'package:slime_works/pages/collection/picture/components/media_item_tile.dart';
import 'package:slime_works/pages/collection/picture/components/media_novel_opener.dart';
import 'package:slime_works/pages/collection/picture/components/media_viewer_page.dart';
import 'package:slime_works/view_models/media_library_viewmodel.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'helpers/page_golden.dart';
import 'package:slime_rust/rust/api/media_collection.dart' as media_api;
import 'package:slime_rust/rust/api/novel_reader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    if (!getIt.isRegistered<NodeSettingsService>()) {
      getIt.registerSingleton<NodeSettingsService>(NodeSettingsService());
    }
    if (!getIt.isRegistered<MediaPrefsService>()) {
      getIt.registerSingleton<MediaPrefsService>(MediaPrefsService());
    }
    Get.reset();
    Get.put<NovelLibraryViewModel>(NovelLibraryViewModel());
  });

  tearDown(() async {
    debugMediaNovelOpenerOverride = null;
    Get.reset();
    await getIt.reset();
  });

  testWidgets('集合详情点击书籍走阅读器，不打开媒体查看器', (tester) async {
    final library = Get.find<NovelLibraryViewModel>();
    final novel = NovelMetadata(
      id: 'book-1',
      title: '测试书籍',
      filePath: '/books/test.epub',
      format: NovelFormat.epub,
      fileSize: BigInt.from(100),
      modifiedAt: 0,
      addedAt: 0,
      progress: 0,
      isFavorite: false,
      tags: const [],
    );
    library.novels.add(novel);
    var opened = 0;
    debugMediaNovelOpenerOverride = (metadata, {required remote}) async {
      expect(metadata.id, novel.id);
      expect(remote, isFalse);
      opened++;
    };

    final media = MediaLibraryViewModel();
    media.currentCollectionId.value = 'collection-1';
    media.currentItems.add(
      media_api.MediaItem(
        id: 'media-1',
        collectionId: 'collection-1',
        title: '测试书籍',
        filePath: novel.filePath,
        kind: media_api.MediaKind.book,
        fileSize: BigInt.from(100),
        modifiedAt: 0,
        order: 0,
      ),
    );

    await pumpAppPage(
      tester,
      MediaCollectionDetailView(
        viewModel: media,
        columnCount: 2,
        onConfirmDelete: (_) async {},
      ),
      size: const Size(900, 900),
      designSize: const Size(900, 900),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.byType(MediaItemTile));
    await tester.pump();

    expect(opened, 1);
    expect(find.byType(MediaViewerPage), findsNothing);
  });
}
