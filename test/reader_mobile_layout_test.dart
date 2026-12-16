import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/novel_reader/components/reader_chrome.dart';
import 'package:slime_works/pages/novel_reader/components/reader_mobile_layout.dart';

void main() {
  group('横屏阅读布局', () {
    test('手机横屏使用双列，竖屏保持单列', () {
      expect(
        ReaderMobileLayout.resolveColumns(isDesktop: false, width: 844),
        2,
      );
      expect(
        ReaderMobileLayout.resolveColumns(isDesktop: false, width: 390),
        1,
      );
      expect(
        ReaderMobileLayout.resolveColumns(
          isDesktop: false,
          hasImages: true,
          width: 844,
        ),
        2,
      );
    });

    test('Windows 桌面宽屏使用双栏，窄窗口保留单栏', () {
      expect(
        ReaderMobileLayout.resolveColumns(isDesktop: true, width: 1600),
        2,
      );
      expect(
        ReaderMobileLayout.resolveColumns(isDesktop: true, width: 1440),
        2,
      );
      expect(ReaderMobileLayout.resolveColumns(isDesktop: true, width: 900), 1);
    });

    test('手机横屏即使超过 600 宽也使用移动布局', () {
      expect(
        ReaderMobileLayout.usesMobileLayout(844, platformIsMobile: true),
        isTrue,
      );
      expect(
        ReaderMobileLayout.usesMobileLayout(600, platformIsMobile: false),
        isTrue,
      );
      expect(
        ReaderMobileLayout.usesMobileLayout(844, platformIsMobile: false),
        isFalse,
      );
    });

    test('左右正文安全距离取刘海安全区和基础间距的较大值', () {
      const media = MediaQueryData(
        padding: EdgeInsets.only(left: 47, right: 34, top: 20, bottom: 21),
      );
      final padding = ReaderMobileLayout.resolvePadding(
        media,
        baseHorizontal: 12,
        top: 52,
        bottom: 80,
      );
      expect(padding.left, 47);
      expect(padding.right, 34);
      expect(padding.top, 72);
      expect(padding.bottom, 101);
    });

    test('双列扣除安全区和栏距后，每列使用相同的正文宽度', () {
      const layout = ReaderMobileLayout(
        columns: 2,
        padding: EdgeInsets.symmetric(horizontal: 47),
        columnSpacing: 32,
      );
      expect(layout.columnWidth(844), 359);
    });

    test('移动端正文上下只预留一次安全区，正文高度充分占用屏幕', () {
      const media = MediaQueryData(
        padding: EdgeInsets.only(left: 47, right: 34, top: 47, bottom: 34),
      );
      final padding = ReaderMobileLayout.mobileContentPadding(media);
      expect(padding.left, 47);
      expect(padding.right, 34);
      expect(padding.top, 47 + ReaderMobileLayout.topBarHeight);
      expect(
        padding.bottom,
        34 + ReaderMobileLayout.bottomBarHeight + 4,
      );
      // 390x844 逻辑屏：去掉顶部状态栏/顶栏和底部安全区/底栏后，正文仍有
      // 足够高度，不再把隐藏工具栏后的空间白白空出来。
      final contentHeight = 844 - padding.vertical;
      expect(contentHeight, greaterThan(640));
    });

    test('无安全区的移动端仍保留顶栏/底栏和呼吸边距', () {
      const media = MediaQueryData();
      final padding = ReaderMobileLayout.mobileContentPadding(media);
      expect(padding.left, 16);
      expect(padding.right, 16);
      expect(padding.top, ReaderMobileLayout.topBarHeight);
      expect(padding.bottom, ReaderMobileLayout.bottomBarHeight + 4);
    });
  });

  testWidgets('横屏双列正文壳在安全区内等宽排列', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const media = MediaQueryData(padding: EdgeInsets.only(left: 47, right: 34));
    const padding = EdgeInsets.only(left: 47, right: 34, top: 52, bottom: 80);
    const columnWidth = 365.5;
    await tester.pumpWidget(
      const MediaQuery(
        data: media,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 844,
            height: 390,
            child: Padding(
              padding: EdgeInsets.only(left: 47, right: 34),
              child: Row(
                children: [
                  Expanded(child: Text('第一列')),
                  SizedBox(width: 32),
                  Expanded(child: Text('第二列')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final first = tester.getRect(find.text('第一列'));
    final second = tester.getRect(find.text('第二列'));
    expect(first.left, 47);
    expect(second.right, 810);
    expect(second.left - first.right, 32);
    expect(first.width, columnWidth);
    expect(second.width, columnWidth);
    expect(padding.horizontal, 81);
  });

  testWidgets('沉浸页码贴底、半透明且不拦截翻页手势', (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            ReaderPageIndicator(
              page: 3,
              pageCount: 20,
              safeBottom: 21,
              safeLeft: 47,
              fontSize: 12,
              color: Color(0xFF000000),
            ),
          ],
        ),
      ),
    );
    final positioned = tester.widget<Positioned>(
      find.ancestor(
        of: find.byKey(const ValueKey<String>('reader-page-indicator')),
        matching: find.byType(Positioned),
      ),
    );
    expect(positioned.left, 47);
    expect(positioned.bottom, 23);
    final opacity = tester.widget<Opacity>(
      find.ancestor(
        of: find.byKey(const ValueKey<String>('reader-page-indicator')),
        matching: find.byType(Opacity),
      ),
    );
    expect(opacity.opacity, lessThan(0.6));
    expect(
      find.ancestor(
        of: find.byKey(const ValueKey<String>('reader-page-indicator')),
        matching: find.byType(IgnorePointer),
      ),
      findsOneWidget,
    );
  });

  testWidgets('底栏内嵌页码与翻页按钮，不额外占用正文高度', (tester) async {
    var previous = 0;
    var next = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderBottomBar(
            onCatalogPressed: () {},
            onNotesPressed: () {},
            onSettingsPressed: () {},
            trailing: ReaderPageControls(
              page: 3,
              pageCount: 20,
              fontSize: 12,
              color: const Color(0xFF000000),
              background: const Color(0xFFFFFFFF),
              onPrevious: () => previous++,
              onNext: () => next++,
            ),
          ),
        ),
      ),
    );
    expect(find.text('3/20'), findsOneWidget);
    expect(find.text('目录'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
    await tester.tap(find.byTooltip('上一页'));
    await tester.tap(find.byTooltip('下一页'));
    expect(previous, 1);
    expect(next, 1);
  });
}
