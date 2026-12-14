import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response, FormData, MultipartFile;
import 'package:get_it/get_it.dart';

import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/collection/picture/components/media_browse_grid.dart';
import 'package:slime_works/pages/collection/picture/components/media_folder_card.dart';
import 'package:slime_works/view_models/media_library_viewmodel.dart';
import 'package:slime_rust/rust/api/media_collection.dart' as media_api;

import 'helpers/page_golden.dart';

/// 浏览网格在 AnimatedSwitcher 松约束下的布局回归。
void main() {
  final getIt = GetIt.instance;
  late MediaLibraryViewModel vm;
  late ScrollController scrollController;

  setUp(() async {
    await getIt.reset();
    getIt
      ..registerSingleton<NodeSettingsService>(NodeSettingsService())
      ..registerSingleton<MediaPrefsService>(MediaPrefsService());
    vm = MediaLibraryViewModel();
    scrollController = ScrollController();
  });

  tearDown(() async {
    vm.onClose();
    scrollController.dispose();
    await getIt.reset();
  });

  Widget buildGrid() {
    return MediaBrowseGridView(
      viewModel: vm,
      scrollController: scrollController,
      onEnterFolder: (_) {},
      onEnterCollection: (_) {},
      onRenameFolderDialog: (_, _) {},
      onConfirmDeleteFolder: (_, _) {},
      onRenameSmartFolderDialog: (_, _) {},
      onEditSmartFolder: (_, {bool isRemote = false}) {},
      onDeleteSmartFolder: (_, _, {bool isRemote = false}) {},
      onRenameCollection: (_, _) {},
      onDeleteCollection: (_, _) {},
      onMoveCollection: (_, _) {},
      onOpenFolder: (_, {bool isRemote = false}) {},
      onDeleteCollectionFolder: (_, _, _) {},
      onDeleteNodeLocalFilesForFolder: (_, _) {},
      onDeleteNodeLocalFilesForCollection: (_, _) {},
      onOpenConfigDir: (_) {},
    );
  }

  testWidgets('空态后远程文件夹到达，松约束下仍占满浏览区域并显示卡片', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const windowSize = Size(390, 844);
    await pumpAppPage(
      tester,
      // AnimatedSwitcher 的自定义 Stack 给子页面的是松约束。Align 的
      // heightFactor=1 保留这一约束特征：若网格自收缩，它的高度会变成 0。
      Align(
        alignment: Alignment.topLeft,
        heightFactor: 1,
        child: buildGrid(),
      ),
      size: windowSize,
      designSize: windowSize,
    );
    await tester.pump();

    expect(find.text('媒体库为空'), findsOneWidget);

    vm.remoteFolders.assignAll([
      media_api.MediaFolder(
        id: 'remote-media-folder:node-a:f-1',
        name: '远程文件夹',
        createdAt: 0,
        order: 0,
      ),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final grid = find.byType(GridView);
    expect(grid, findsOneWidget);
    expect(tester.getSize(grid).height, greaterThan(100));
    expect(find.byType(MediaFolderCard), findsOneWidget);
    expect(find.text('远程文件夹'), findsWidgets);
  });
}
