import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response, FormData, MultipartFile;
import 'package:get_it/get_it.dart';

import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/pages/collection/picture/components/media_browse_grid.dart';
import 'package:slime_works/view_models/media_library_viewmodel.dart';

import 'helpers/page_golden.dart';

/// 本机模式过滤节点故障提示、远程模式保留节点错误态的页面级回归。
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

  testWidgets('本机模式下节点附加来源失败不展示断开提示', (tester) async {
    const windowSize = Size(1200, 800);
    await pumpAppPage(
      tester,
      Obx(
        () => Column(
          children: [
            if (vm.showBrowseInlineError)
              AsyncInlineError(
                error: vm.browseInlineError!,
                onRetry: () {},
              ),
            Expanded(child: buildGrid()),
          ],
        ),
      ),
      size: windowSize,
      designSize: windowSize,
    );
    await tester.pump();
    expect(find.text('媒体库为空'), findsOneWidget);

    vm.remoteLibraryError.value = StateError(
      '部分节点内容暂时无法访问，请检查节点连接后重试',
    );
    await tester.pump();

    expect(find.text('媒体库为空'), findsOneWidget);
    expect(find.byType(AsyncErrorView), findsNothing);
    expect(find.byType(AsyncInlineError), findsNothing);
    expect(find.text('部分节点内容暂时无法访问，请检查节点连接后重试'), findsNothing);
    expect(find.textContaining('Bad state'), findsNothing);
  });

  testWidgets('远程模式下节点失败仍展示节点错误态', (tester) async {
    const windowSize = Size(1200, 800);
    final nodes = getIt<NodeSettingsService>();
    nodes.remoteNodes.add(
      const NodeEndpoint(
        id: 'node-a',
        name: '节点A',
        apiBaseUrl: 'http://127.0.0.1:17888',
      ),
    );
    nodes.activeNodeId.value = 'node-a';
    await pumpAppPage(
      tester,
      buildGrid(),
      size: windowSize,
      designSize: windowSize,
    );
    await tester.pump();

    vm.remoteLibraryError.value = StateError('节点连接中断，请检查节点状态');
    await tester.pump();

    expect(find.byType(AsyncErrorView), findsOneWidget);
    expect(find.textContaining('节点连接中断'), findsOneWidget);
  });
}
