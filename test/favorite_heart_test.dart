import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/pages/collection/library/components/library_selection_bar.dart';
import 'package:slime_works/pages/novel_reader/components/reader_chrome.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

import 'helpers/page_golden.dart';

NovelMetadata _book(String id, {required bool isFavorite}) => NovelMetadata(
  id: id,
  title: '收藏两态测试书',
  filePath: '/books/$id.txt',
  format: NovelFormat.txt,
  fileSize: BigInt.from(1024),
  modifiedAt: 0,
  addedAt: 0,
  progress: 0,
  isFavorite: isFavorite,
  tags: const <String>[],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('阅读顶栏收藏统一为爱心，两态大小一致且已收藏走强调色', (tester) async {
    await pumpAppPage(
      tester,
      const Scaffold(body: ReaderTopBar()),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    final semantic = AppSemantic.of(tester.element(find.byType(ReaderTopBar)));
    final offIcon = find.descendant(
      of: find.byTooltip('收藏'),
      matching: find.byType(DrawIcon),
    );
    final off = tester.widget<DrawIcon>(offIcon);
    expect(off.icon, StrokeIcons.favoriteBorder);
    expect(off.color, isNull);

    await unmountPage(tester);
    await pumpAppPage(
      tester,
      const Scaffold(body: ReaderTopBar(isBookmarked: true)),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    final onIcon = find.descendant(
      of: find.byTooltip('取消收藏'),
      matching: find.byType(DrawIcon),
    );
    final on = tester.widget<DrawIcon>(onIcon);
    expect(on.icon, StrokeIcons.favorite);
    expect(on.color, semantic.accent);
    expect(on.size, off.size);
    await unmountPage(tester);
  });

  testWidgets('多选栏收藏入口使用爱心两态与强调色', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await getIt.reset();
    getIt.registerSingleton<NodeSettingsService>(NodeSettingsService());
    final vm = Get.put(NovelLibraryViewModel());
    addTearDown(() async {
      Get.delete<NovelLibraryViewModel>(force: true);
      await getIt.reset();
    });

    vm.novels.assignAll([_book('f-on', isFavorite: true)]);
    vm.enterSelection('f-on');
    await pumpAppPage(
      tester,
      Scaffold(body: LibrarySelectionBar(viewModel: vm)),
    );
    final semantic = AppSemantic.of(
      tester.element(find.byType(LibrarySelectionBar)),
    );
    final on = tester.widget<DrawIcon>(
      find.descendant(
        of: find.byTooltip('取消收藏'),
        matching: find.byType(DrawIcon),
      ),
    );
    expect(on.icon, StrokeIcons.favorite);
    expect(on.color, semantic.accent);

    vm.exitSelection();
    vm.novels.assignAll([_book('f-off', isFavorite: false)]);
    vm.enterSelection('f-off');
    await tester.pump();
    final off = tester.widget<DrawIcon>(
      find.descendant(
        of: find.byTooltip('加入收藏'),
        matching: find.byType(DrawIcon),
      ),
    );
    expect(off.icon, StrokeIcons.favoriteBorder);
    expect(off.color, isNull);
    expect(off.size, on.size);
  });
}
