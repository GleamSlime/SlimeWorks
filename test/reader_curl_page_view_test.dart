import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/novel_reader/components/reader_curl_effect.dart';
import 'package:slime_works/pages/novel_reader/components/reader_curl_fold_geometry.dart';
import 'package:slime_works/core/utils/reader_annotation_render.dart';
import 'package:slime_works/pages/novel_reader/components/reader_curl_page_view.dart';

Widget _host({
  required PageController controller,
  required int itemCount,
  required ValueChanged<int> onPageChanged,
  VoidCallback? onNextChapter,
  bool enabled = true,
  ScrollPhysics? physics,
  Map<int, ScrollController>? pageScrollControllers,
  bool Function(int pointer)? canStartDrag,
  bool transparentPages = false,
  bool selectableText = false,
}) {
  return MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: 240,
        height: 420,
        child: ReaderCurlPageView(
          controller: controller,
          enabled: enabled,
          physics: physics,
          itemCount: itemCount,
          onPageChanged: onPageChanged,
          canStartDrag: canStartDrag,
          onNextChapter: onNextChapter,
          itemBuilder: (context, index) => KeyedSubtree(
            key: ValueKey<String>('page-$index'),
            child: ColoredBox(
              color: transparentPages
                  ? const Color(0x00000000)
                  : Color(0xFFFFFFFF - index * 0x00111111),
              child: selectableText
                  ? Center(
                      child: SelectableText(
                        'page $index line one\nline two\nline three',
                      ),
                    )
                  : pageScrollControllers == null
                  ? Center(child: Text('page $index'))
                  : SingleChildScrollView(
                      controller: pageScrollControllers[index],
                      child: SizedBox(
                        height: 800,
                        child: Center(child: Text('page $index')),
                      ),
                    ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('仿真模式左拖超过阈值后换到下一页并只通知一次', (tester) async {
    final controller = PageController();
    final pages = <int>[];
    await tester.pumpWidget(
      _host(
        controller: controller,
        itemCount: 3,
        onPageChanged: pages.add,
        onNextChapter: () {},
      ),
    );

    final gesture = await tester.startGesture(const Offset(210, 220));
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(-18, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(pages, [1]);
    expect(controller.page, 1);
  });

  testWidgets('右侧中部起手左拖也显示折角，而不是直接叠页', (tester) async {
    final controller = PageController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(controller: controller, itemCount: 3, onPageChanged: (_) {}),
    );

    final gesture = await tester.startGesture(const Offset(220, 210));
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      await gesture.moveBy(const Offset(-16, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump();

    final effect = tester.state<ReaderCurlEffectState>(
      find.byType(ReaderCurlEffect),
    );
    expect(effect.isActive, isTrue);
    final clip = tester.widget<ClipPath>(find.byType(ClipPath));
    final clipper = clip.clipper as ReaderCurlFrontClipper;
    expect(clipper.fold.isSideDrag, isTrue);
    final path = clipper.getClip(const Size(240, 420));
    final fullPage = Path()..addRect(const Rect.fromLTWH(0, 0, 240, 420));
    final removed = Path.combine(PathOperation.difference, fullPage, path);
    expect(removed.getBounds().width, greaterThan(20));
    expect(removed.getBounds().height, greaterThan(20));
    expect(find.byType(CustomPaint), findsWidgets);

    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('仿真模式不预构建相邻正文页，避免共用选区监听冲突', (tester) async {
    final controller = PageController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(controller: controller, itemCount: 3, onPageChanged: (_) {}),
    );

    final pageView = tester.widget<PageView>(find.byType(PageView));
    expect(pageView.allowImplicitScrolling, isFalse);
    expect(find.text('page 1'), findsNothing);
  });

  testWidgets('关闭仿真效果后保留原 PageView 跟手滑动', (tester) async {
    final controller = PageController();
    final pages = <int>[];
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        controller: controller,
        itemCount: 3,
        enabled: false,
        physics: const BouncingScrollPhysics(),
        onPageChanged: pages.add,
      ),
    );

    final pageView = tester.widget<PageView>(find.byType(PageView));
    expect(pageView.physics, isA<BouncingScrollPhysics>());
    expect(pageView.allowImplicitScrolling, isFalse);

    await tester.drag(find.byType(PageView), const Offset(-260, 0));
    await tester.pumpAndSettle();

    expect(pages, [1]);
    expect(controller.page, 1);
    expect(
      tester
          .state<ReaderCurlEffectState>(find.byType(ReaderCurlEffect))
          .isActive,
      isFalse,
    );
  });

  testWidgets('第二页右拖可以回到上一页', (tester) async {
    final controller = PageController(initialPage: 1);
    final pages = <int>[];
    await tester.pumpWidget(
      _host(controller: controller, itemCount: 3, onPageChanged: pages.add),
    );
    expect(controller.page, 1);

    final gesture = await tester.startGesture(const Offset(30, 220));
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(18, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 500));

    expect(pages, [0]);
    expect(controller.page, 0);
  });

  testWidgets('拖动期间目标页只挂载一次，不重复使用同一滚动控制器', (tester) async {
    final controller = PageController();
    final scrollControllers = <int, ScrollController>{
      for (var i = 0; i < 3; i++) i: ScrollController(),
    };
    addTearDown(() {
      controller.dispose();
      for (final scrollController in scrollControllers.values) {
        scrollController.dispose();
      }
    });
    await tester.pumpWidget(
      _host(
        controller: controller,
        itemCount: 3,
        onPageChanged: (_) {},
        pageScrollControllers: scrollControllers,
      ),
    );
    // 让 PageView 预构建相邻页，模拟真实阅读器中控制器已挂载的情况。
    await tester.drag(find.byType(PageView), const Offset(-40, 0));
    await tester.pumpAndSettle();
    controller.jumpToPage(0);
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(const Offset(210, 220));
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(-18, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(scrollControllers[1]!.positions.length, lessThanOrEqualTo(1));
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('长按选择开始后不接管横向拖动，抬手不翻页', (tester) async {
    final controller = PageController();
    final pages = <int>[];
    var selectionStarted = false;
    await tester.pumpWidget(
      _host(
        controller: controller,
        itemCount: 3,
        onPageChanged: pages.add,
        canStartDrag: (_) => !selectionStarted,
      ),
    );

    final gesture = await tester.startGesture(const Offset(210, 220));
    await tester.pump(const Duration(milliseconds: 600));
    selectionStarted = true;
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(-18, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(find.byType(ReaderCurlEffect), findsOneWidget);
    final effect = tester.state<ReaderCurlEffectState>(
      find.byType(ReaderCurlEffect),
    );
    expect(effect.isActive, isFalse);
    expect(pages, isEmpty);
    expect(controller.page, 0);
  });

  testWidgets('拖动时下一页已预构建并作为底图显示', (tester) async {
    final controller = PageController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(controller: controller, itemCount: 3, onPageChanged: (_) {}),
    );

    final gesture = await tester.startGesture(const Offset(210, 220));
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(-18, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final images = tester.widgetList<RawImage>(find.byType(RawImage)).toList();
    expect(images, hasLength(2));
    expect(images[0].image, isNotNull);
    expect(images[1].image, isNotNull);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('带选区翻页提交时不触发滚动菜单的失效 selection 断言', (tester) async {
    final controller = PageController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(
        controller: controller,
        itemCount: 3,
        onPageChanged: (_) {},
        selectableText: true,
        canStartDrag: (_) => true,
      ),
    );

    final editable = tester.state<EditableTextState>(
      find.byType(EditableText).first,
    );
    editable.userUpdateTextEditingValue(
      editable.textEditingValue.copyWith(
        selection: const TextSelection(baseOffset: 0, extentOffset: 5),
      ),
      SelectionChangedCause.longPress,
    );
    await tester.pumpAndSettle();
    editable.showToolbar();
    await tester.pump();

    clearReaderTextSelections(tester.element(find.byType(ReaderCurlPageView)));
    expect(editable.selectionOverlay?.toolbarIsVisible, isFalse);
    final gesture = await tester.startGesture(const Offset(210, 220));
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(-18, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pump();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(controller.page, 1);
  });

  testWidgets('卷曲快照显示时隐藏底层正文，提交跳页后再恢复', (tester) async {
    final controller = PageController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(controller: controller, itemCount: 3, onPageChanged: (_) {}),
    );
    Opacity baseOpacity() => tester.widget<Opacity>(
      find.byKey(const ValueKey<String>('reader-curl-base-opacity')),
    );
    expect(baseOpacity().opacity, 1);

    final gesture = await tester.startGesture(const Offset(210, 220));
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(-18, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 500));
    expect(baseOpacity().opacity, 0);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.page, 1);
    expect(baseOpacity().opacity, 1);
  });

  testWidgets('右下角、侧面、左上角起手可互相切换对应卷曲方式', (tester) async {
    final controller = PageController();
    final pages = <int>[];
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _host(controller: controller, itemCount: 3, onPageChanged: pages.add),
    );

    Future<void> dragFrom(
      Offset start,
      Offset step,
      ReaderCurlFoldRegion region,
    ) async {
      final gesture = await tester.startGesture(start);
      await tester.pump();
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(step);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump();
      final clipper =
          tester.widget<ClipPath>(find.byType(ClipPath)).clipper
              as ReaderCurlFrontClipper;
      expect(clipper.fold.region, region);
      expect(clipper.fold.isSideDrag, region == ReaderCurlFoldRegion.side);
      expect(clipper.mirror, step.dx > 0);
      await gesture.up();
      await tester.pumpAndSettle();
    }

    // 右下角起手向前翻一页。
    await dragFrom(
      const Offset(215, 395),
      const Offset(-18, 0),
      ReaderCurlFoldRegion.bottomCorner,
    );
    expect(controller.page, 1);

    // 右侧中部起手切到侧面卷曲，再向前翻一页。
    await dragFrom(
      const Offset(225, 210),
      const Offset(-18, 0),
      ReaderCurlFoldRegion.side,
    );
    expect(controller.page, 2);

    // 左上角起手切到向后翻页，回到上一页。
    await dragFrom(
      const Offset(18, 25),
      const Offset(18, 0),
      ReaderCurlFoldRegion.topCorner,
    );
    expect(controller.page, 1);
    expect(pages, [1, 2, 1]);
  });

  testWidgets('短拖松手回弹，不改变页码也不通知', (tester) async {
    final controller = PageController();
    final pages = <int>[];
    await tester.pumpWidget(
      _host(controller: controller, itemCount: 3, onPageChanged: pages.add),
    );

    final gesture = await tester.startGesture(const Offset(210, 220));
    await tester.pump();
    await gesture.moveBy(const Offset(-20, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(pages, isEmpty);
    expect(controller.page, 0);
  });
}
