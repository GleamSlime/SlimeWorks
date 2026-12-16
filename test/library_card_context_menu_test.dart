import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/collection/library/components/library_book_card.dart';
import 'package:slime_works/pages/collection/library/components/library_folder_card.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

import 'helpers/page_golden.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NovelLibraryViewModel vm;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await getIt.reset();
    getIt.registerSingleton<NodeSettingsService>(NodeSettingsService());
    vm = Get.put(NovelLibraryViewModel());
    NovelLibraryViewModel.coverExistenceChecker = (paths) async {
      return <String, bool>{for (final path in paths) path: false};
    };
  });

  tearDown(() async {
    Get.delete<NovelLibraryViewModel>(force: true);
    await getIt.reset();
  });

  testWidgets('书籍卡桌面右键打开统一悬浮菜单', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final book = _book('context-book', '右键菜单书');
    await _mountBookCard(tester, vm, book);

    await _secondaryClickBookCard(tester);

    expect(
      find.byKey(const ValueKey('media-menu-quick-info')),
      findsOneWidget,
    );
    expect(find.text('书籍信息'), findsNothing);
    expect(find.text('删除'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('media-menu-quick-favorite')),
      findsOneWidget,
    );
    // 封面快捷入口与编辑图标相邻：使用项目相册图标并提供 tooltip 提示。
    final coverQuick = find.byKey(const ValueKey('media-menu-quick-cover'));
    expect(coverQuick, findsOneWidget);
    expect(
      find.descendant(of: coverQuick, matching: find.byType(DrawIcon)),
      findsOneWidget,
    );
    expect(find.byTooltip('更换封面'), findsOneWidget);
    expect(vm.isSelecting.value, isFalse);
  });

  testWidgets('书籍卡移动端长按打开快捷菜单而不是直接进入多选', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final book = _book('context-mobile', '长按菜单书');
    await _mountBookCard(
      tester,
      vm,
      book,
      size: const Size(390, 844),
      designSize: const Size(375, 812),
    );

    await tester.longPress(find.byType(LibraryBookCard));
    await _settleBookMenu(tester);

    expect(
      find.byKey(const ValueKey('media-menu-quick-rename')),
      findsOneWidget,
    );
    expect(find.text('移动到文件夹'), findsOneWidget);
    expect(vm.isSelecting.value, isFalse);

    await tester.tap(find.byKey(const ValueKey('media-menu-quick-rename')));
    await _settleBookMenu(tester);
    expect(find.text('重命名书籍'), findsOneWidget);
  });

  testWidgets('快捷栏进入多选后保留选中状态并关闭菜单', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final book = _book('context-enter-select', '快捷多选书');
    await _mountBookCard(tester, vm, book);

    await tester.longPress(find.byType(LibraryBookCard));
    await _settleBookMenu(tester);
    await tester.tap(
      find.byKey(const ValueKey('media-menu-quick-select')),
    );
    await _settleBookMenu(tester);

    expect(vm.isSelecting.value, isTrue);
    expect(vm.selectedIds, contains(book.id));
    expect(
      find.byKey(const ValueKey('media-menu-quick-select')),
      findsNothing,
    );
  });

  testWidgets('书库文件夹移动端长按打开统一菜单', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    var selected = 0;
    await pumpAppPage(
      tester,
      Center(
        child: SizedBox(
          width: 220,
          height: 220,
          child: LibraryFolderCard(
            folder: NovelFolder(
              id: 'folder-menu',
              name: '菜单文件夹',
              createdAt: 0,
              order: 0,
            ),
            viewModel: vm,
            isSelected: false,
            isSelecting: false,
            onDoubleTap: () {},
            onLongPress: () => selected++,
            onTap: () {},
          ),
        ),
      ),
      size: const Size(390, 844),
      designSize: const Size(375, 812),
    );

    await tester.longPress(find.byType(LibraryFolderCard));
    await _settleBookMenu(tester);

    expect(
      find.byKey(const ValueKey('media-menu-quick-folder_rename')),
      findsOneWidget,
    );
    expect(find.text('删除文件夹'), findsOneWidget);
    expect(selected, 0);
  });

  testWidgets('桌面端保留长按进入多选，不依赖移动长按菜单', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final book = _book('context-desktop-longpress', '桌面长按书');
    await _mountBookCard(tester, vm, book);

    await tester.longPress(find.byType(LibraryBookCard));
    await tester.pump(const Duration(milliseconds: 300));

    expect(vm.isSelecting.value, isTrue);
    expect(vm.selectedIds, contains(book.id));
    expect(
      find.byKey(const ValueKey('media-menu-quick-rename')),
      findsNothing,
    );
  });

  testWidgets('选择模式下长按书籍仍只用于多选，不打开悬浮菜单', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final book = _book('context-selecting', '多选模式书');
    vm.enterSelection(book.id);
    await _mountBookCard(tester, vm, book);

    await tester.longPress(find.byType(LibraryBookCard));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('书籍信息'), findsNothing);
    expect(
      find.byKey(const ValueKey('media-menu-quick-rename')),
      findsNothing,
    );
    expect(vm.isSelecting.value, isTrue);
    expect(vm.selectedIds, contains(book.id));
  });
}

NovelMetadata _book(String id, String title) => NovelMetadata(
      id: id,
      title: title,
      filePath: '/books/$id.txt',
      format: NovelFormat.txt,
      fileSize: BigInt.from(1024),
      modifiedAt: 0,
      addedAt: 0,
      progress: 0,
      isFavorite: false,
      tags: const <String>[],
    );

Future<void> _mountBookCard(
  WidgetTester tester,
  NovelLibraryViewModel vm,
  NovelMetadata book, {
  Size size = const Size(1200, 850),
  Size designSize = const Size(1920, 1080),
}) async {
  await pumpAppPage(
    tester,
    Center(
      child: SizedBox(
        width: 240,
        height: 360,
        child: LibraryBookCard(metadata: book, viewModel: vm),
      ),
    ),
    size: size,
    designSize: designSize,
  );
  await tester.pump();
}

Future<void> _secondaryClickBookCard(WidgetTester tester) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.byType(LibraryBookCard)),
    buttons: kSecondaryButton,
  );
  await tester.pump(const Duration(milliseconds: 50));
  await gesture.up();
  await _settleBookMenu(tester);
}

Future<void> _settleBookMenu(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 80));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }
}
