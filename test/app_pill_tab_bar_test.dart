import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';

import 'helpers/page_golden.dart';

const Key _indicatorKey = ValueKey<String>('app-pill-tab-indicator');

/// WCAG 相对亮度对比度，用于锁定文字与背景的可读性。
double _contrastRatio(Color foreground, Color background) {
  final double fg = foreground.computeLuminance();
  final double bg = background.computeLuminance();
  final double lighter = fg > bg ? fg : bg;
  final double darker = fg > bg ? bg : fg;
  return (lighter + 0.05) / (darker + 0.05);
}

BoxDecoration _itemDecoration(WidgetTester tester, String label) {
  final AnimatedContainer container = tester.widget<AnimatedContainer>(
    find.descendant(
      of: find.byKey(ValueKey('app-pill-tab-$label')),
      matching: find.byType(AnimatedContainer),
    ),
  );
  return container.decoration! as BoxDecoration;
}

/// 读取高亮层（AnimatedContainer）的矩形，用于断言悬停水洗层几何。
Rect _highlightRect(WidgetTester tester, String label) {
  return tester.getRect(
    find.descendant(
      of: find.byKey(ValueKey('app-pill-tab-$label')),
      matching: find.byType(AnimatedContainer),
    ),
  );
}

/// 读取指定键高亮层的矩形。
Rect _highlightRectByKey(WidgetTester tester, Key key) {
  return tester.getRect(
    find.descendant(of: find.byKey(key), matching: find.byType(AnimatedContainer)),
  );
}

/// 读取高亮层组件，用于比较内边距与边框宽度。
AnimatedContainer _highlightBox(WidgetTester tester, String label) {
  return tester.widget<AnimatedContainer>(
    find.descendant(
      of: find.byKey(ValueKey('app-pill-tab-$label')),
      matching: find.byType(AnimatedContainer),
    ),
  );
}

/// 读取指定键的高亮层组件。
AnimatedContainer _highlightBoxByKey(WidgetTester tester, Key key) {
  return tester.widget<AnimatedContainer>(
    find.descendant(of: find.byKey(key), matching: find.byType(AnimatedContainer)),
  );
}

/// 读取独立跟手指示层的装饰，选中底色由它承载。
BoxDecoration _indicatorDecoration(WidgetTester tester) {
  final DecoratedBox box = tester.widget<DecoratedBox>(
    find.byKey(_indicatorKey),
  );
  return box.decoration as BoxDecoration;
}

/// 读取独立跟手指示层的矩形。
Rect _indicatorRect(WidgetTester tester) {
  return tester.getRect(find.byKey(_indicatorKey));
}

BoxDecoration _itemDecorationByKey(WidgetTester tester, Key key) {
  final AnimatedContainer container = tester.widget<AnimatedContainer>(
    find.descendant(
      of: find.byKey(key),
      matching: find.byType(AnimatedContainer),
    ),
  );
  return container.decoration! as BoxDecoration;
}

void main() {
  group('AppPillTabBar 公共胶囊页签', () {
    testWidgets('文字可见，选中态/悬停水洗/圆角/间距与对比度符合规范', (tester) async {
      int selected = 0;
      await pumpAppPage(
        tester,
        StatefulBuilder(
          builder: (BuildContext context, void Function(void Function()) setState) {
            return Center(
              child: SizedBox(
                width: 420,
                child: AppPillTabBar(
                  items: const <AppTabItem>[
                    AppTabItem(label: '概览'),
                    AppTabItem(label: '游戏库'),
                    AppTabItem(label: '设置'),
                  ],
                  selectedIndex: selected,
                  onSelected: (int index) => setState(() => selected = index),
                ),
              ),
            );
          },
        ),
        size: const Size(800, 400),
        designSize: const Size(800, 400),
      );
      await tester.pumpAndSettle();

      final BuildContext context = tester.element(find.byType(AppPillTabBar));
      final AppSemantic s = AppSemantic.of(context);
      final m = AppTheme.metrics;

      // 文字确实渲染出可见尺寸，且没有被父级裁剪。
      for (final String label in <String>['概览', '游戏库', '设置']) {
        final Rect textRect = tester.getRect(find.text(label));
        expect(textRect.height, greaterThan(10), reason: '$label 文字高度异常');
        expect(textRect.width, greaterThan(10), reason: '$label 文字宽度异常');
      }

      // 选中态：独立指示层绘制强调容器底 + 强调文字 + 胶囊圆角。
      final BoxDecoration selectedDecoration = _indicatorDecoration(tester);
      expect(selectedDecoration.color, s.accentContainer);
      expect(selectedDecoration.borderRadius, m.radiusPill);
      expect(_indicatorRect(tester), _highlightRect(tester, '概览'));
      expect(_itemDecoration(tester, '概览').color, Colors.transparent);
      expect(tester.widget<Text>(find.text('概览')).style?.color, s.accentText);
      expect(
        _contrastRatio(s.accentText, s.accentContainer),
        greaterThanOrEqualTo(4.5),
      );

      // 未选中态：次文字色压在玻璃底上保持 AA 对比度。
      final Color glassBlend = Color.alphaBlend(s.glassTint, s.canvas);
      expect(_itemDecoration(tester, '游戏库').color, Colors.transparent);
      expect(tester.widget<Text>(find.text('游戏库')).style?.color, s.textSecondary);
      expect(_contrastRatio(s.textSecondary, glassBlend), greaterThanOrEqualTo(4.5));

      // 间距：相邻胶囊之间有统一间隔，不贴在一起。
      final Rect first = tester.getRect(find.byKey(const ValueKey('app-pill-tab-概览')));
      final Rect second = tester.getRect(find.byKey(const ValueKey('app-pill-tab-游戏库')));
      expect(second.left - first.right, closeTo(m.kSpace4, 0.5));

      // 悬停：未选中项出现水洗层，文字提亮。
      final TestGesture mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('app-pill-tab-游戏库'))));
      await tester.pumpAndSettle();
      expect(_itemDecoration(tester, '游戏库').color, s.surfaceHover);
      expect(tester.widget<Text>(find.text('游戏库')).style?.color, s.textPrimary);

      // 点击后选中态切换，指示层落到目标项并保持与项矩形一致。
      await tester.tap(find.byKey(const ValueKey('app-pill-tab-游戏库')));
      await tester.pumpAndSettle();
      expect(selected, 1);
      expect(_indicatorDecoration(tester).color, s.accentContainer);
      expect(_indicatorRect(tester), _highlightRect(tester, '游戏库'));
      expect(_itemDecoration(tester, '游戏库').color, Colors.transparent);
      expect(_itemDecoration(tester, '概览').color, Colors.transparent);
    });

    testWidgets('选中态与悬停态高亮层矩形、内边距与字重完全一致', (tester) async {
      int selected = 0;
      const List<String> labels = <String>['概览', '游戏库', '设置'];
      await pumpAppPage(
        tester,
        StatefulBuilder(
          builder: (BuildContext context, void Function(void Function()) setState) {
            return Center(
              child: SizedBox(
                width: 420,
                child: AppPillTabBar(
                  items: const <AppTabItem>[
                    AppTabItem(label: '概览'),
                    AppTabItem(label: '游戏库'),
                    AppTabItem(label: '设置'),
                  ],
                  selectedIndex: selected,
                  onSelected: (int index) => setState(() => selected = index),
                ),
              ),
            );
          },
        ),
        size: const Size(800, 400),
        designSize: const Size(800, 400),
      );
      await tester.pumpAndSettle();

      final Map<String, Rect> initialItemRects = <String, Rect>{
        for (final String label in labels)
          label: tester.getRect(find.byKey(ValueKey('app-pill-tab-$label'))),
      };
      final Rect selectedRect = _indicatorRect(tester);
      final AnimatedContainer selectedBox = _highlightBox(tester, '概览');
      final TextStyle selectedStyle = tester.widget<Text>(find.text('概览')).style!;

      final TestGesture mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);

      // 悬停「游戏库」：记录悬停高亮矩形与样式。
      await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('app-pill-tab-游戏库'))));
      await tester.pumpAndSettle();
      final Rect hoverRect = _highlightRect(tester, '游戏库');
      final AnimatedContainer hoverBox = _highlightBox(tester, '游戏库');
      final TextStyle hoverStyle = tester.widget<Text>(find.text('游戏库')).style!;
      expect(hoverBox.padding, selectedBox.padding);
      expect(
        (hoverBox.decoration! as BoxDecoration).borderRadius,
        (selectedBox.decoration! as BoxDecoration).borderRadius,
      );
      expect(
        (hoverBox.decoration! as BoxDecoration).border!.top.width,
        (selectedBox.decoration! as BoxDecoration).border!.top.width,
      );
      expect(hoverStyle.fontWeight, selectedStyle.fontWeight);
      expect(hoverStyle.fontSize, selectedStyle.fontSize);

      // 点击同一项后选中：指示层矩形必须与悬停水洗层完全一致，其他项位置不抖动。
      await tester.tap(find.byKey(const ValueKey('app-pill-tab-游戏库')));
      await tester.pumpAndSettle();
      expect(selected, 1);
      expect(_indicatorRect(tester), hoverRect);
      for (final String label in labels) {
        expect(
          tester.getRect(find.byKey(ValueKey('app-pill-tab-$label'))),
          initialItemRects[label],
          reason: '$label 选中切换后位置不应变化',
        );
      }

      // 原选中项变为未选中后悬停：高亮矩形仍等于它选中时的矩形。
      await mouse.moveTo(tester.getCenter(find.byKey(const ValueKey('app-pill-tab-概览'))));
      await tester.pumpAndSettle();
      expect(_highlightRect(tester, '概览'), selectedRect);
      final AnimatedContainer hoveredOld = _highlightBox(tester, '概览');
      expect(hoveredOld.padding, selectedBox.padding);
      expect(
        (hoveredOld.decoration! as BoxDecoration).borderRadius,
        (selectedBox.decoration! as BoxDecoration).borderRadius,
      );
      expect(
        tester.widget<Text>(find.text('概览')).style!.fontWeight,
        selectedStyle.fontWeight,
      );
    });

    testWidgets('工具栏按推荐高度预留时文字不被裁掉，字号放大同样成立', (tester) async {
      await pumpAppPage(
        tester,
        Builder(
          builder: (BuildContext context) {
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.4),
              ),
              child: Builder(
                builder: (BuildContext scaledContext) {
                  final double scaledHeight =
                      AppPillTabBar.preferredHeight(scaledContext);
                  return Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      height: scaledHeight,
                      width: 360,
                      child: AppPillTabBar(
                        selectedIndex: 0,
                        onSelected: (_) {},
                        items: const <AppTabItem>[
                          AppTabItem(label: '主体设置'),
                          AppTabItem(label: '节点设置'),
                        ],
                      ),
                    ),
                  );
                },
              ),
            );
          },
        ),
        size: const Size(500, 300),
        designSize: const Size(500, 300),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final Rect barRect = tester.getRect(find.byType(AppPillTabBar));
      final Rect textRect = tester.getRect(find.text('主体设置'));
      expect(textRect.height, greaterThan(14));
      expect(textRect.top, greaterThanOrEqualTo(barRect.top));
      expect(textRect.bottom, lessThanOrEqualTo(barRect.bottom));
    });

    testWidgets('窄屏横向滚动且文字不换行、不溢出，指示块随内容滚动', (tester) async {
      await pumpAppPage(
        tester,
        Center(
          child: SizedBox(
            width: 240,
            child: AppPillTabBar(
              selectedIndex: 0,
              onSelected: (_) {},
              items: const <AppTabItem>[
                AppTabItem(label: '主体设置'),
                AppTabItem(label: '节点设置'),
                AppTabItem(label: '账户设置'),
                AppTabItem(label: '通知设置'),
                AppTabItem(label: '工具设置'),
                AppTabItem(label: '其他设置'),
              ],
            ),
          ),
        ),
        size: const Size(360, 300),
        designSize: const Size(360, 300),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      for (final String label in <String>['主体设置', '通知设置', '其他设置']) {
        final Text text = tester.widget<Text>(find.text(label));
        expect(text.maxLines, 1);
        expect(text.softWrap, isFalse);
        expect(tester.getRect(find.text(label)).height, lessThan(30));
      }
      final ScrollableState scrollable = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(AppPillTabBar),
          matching: find.byType(Scrollable),
        ),
      );
      expect(scrollable.position.maxScrollExtent, greaterThan(0));

      // 横向滚动时指示块与页签同处滚动内容，位移保持一致。
      final Rect itemBefore = _highlightRect(tester, '主体设置');
      final Rect indicatorBefore = _indicatorRect(tester);
      await tester.drag(
        find.descendant(of: find.byType(AppPillTabBar), matching: find.byType(Scrollable)),
        const Offset(-80, 0),
      );
      await tester.pumpAndSettle();
      final double itemDelta = _highlightRect(tester, '主体设置').left - itemBefore.left;
      expect(itemDelta, lessThan(-1));
      expect(_indicatorRect(tester).left - indicatorBefore.left, closeTo(itemDelta, 0.5));
      expect(_indicatorRect(tester).width, closeTo(_highlightRect(tester, '主体设置').width, 0.5));
    });

    testWidgets('紧凑等分模式（侧栏切换条）文字可见、选中/悬停正确且不溢出', (tester) async {
      int selected = 0;
      await pumpAppPage(
        tester,
        StatefulBuilder(
          builder: (BuildContext context, void Function(void Function()) setState) {
            final s = AppSemantic.of(context);
            final m = AppTheme.metrics;
            return Center(
              child: SizedBox(
                width: 220,
                height: 34,
                child: AppPillTabBar(
                  expand: true,
                  dense: true,
                  decoration: BoxDecoration(
                    color: s.surfaceSunken,
                    borderRadius: m.radiusPill,
                    border: Border.all(color: s.hairline, width: m.strokeHairline),
                  ),
                  selectedIndex: selected,
                  onSelected: (int index) => setState(() => selected = index),
                  items: const <AppTabItem>[
                    AppTabItem(label: '导航', key: ValueKey('sidebar-mode-main')),
                    AppTabItem(label: '播放列表', key: ValueKey('sidebar-mode-business')),
                  ],
                ),
              ),
            );
          },
        ),
        size: const Size(500, 300),
        designSize: const Size(500, 300),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final BuildContext context = tester.element(find.byType(AppPillTabBar));
      final AppSemantic s = AppSemantic.of(context);
      expect(tester.getRect(find.text('导航')).height, greaterThan(8));
      expect(tester.getRect(find.text('播放列表')).height, greaterThan(8));

      final Rect mainRect = tester.getRect(find.byKey(const ValueKey('sidebar-mode-main')));
      final Rect businessRect = tester.getRect(
        find.byKey(const ValueKey('sidebar-mode-business')),
      );
      expect((mainRect.width - businessRect.width).abs(), lessThan(1.0));
      expect(_indicatorDecoration(tester).color, s.accentContainer);
      expect(_indicatorRect(tester), mainRect);
      expect(
        _itemDecorationByKey(tester, const ValueKey('sidebar-mode-main')).color,
        Colors.transparent,
      );

      final TestGesture mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(businessRect.center);
      await tester.pumpAndSettle();
      expect(
        _itemDecorationByKey(tester, const ValueKey('sidebar-mode-business')).color,
        s.surfaceHover,
      );
      final Rect hoverRect = _highlightRectByKey(
        tester,
        const ValueKey('sidebar-mode-business'),
      );
      final AnimatedContainer hoverBox = _highlightBoxByKey(
        tester,
        const ValueKey('sidebar-mode-business'),
      );
      final TextStyle hoverStyle = tester.widget<Text>(find.text('播放列表')).style!;
      await tester.tap(find.byKey(const ValueKey('sidebar-mode-business')));
      await tester.pumpAndSettle();
      expect(selected, 1);
      expect(_indicatorDecoration(tester).color, s.accentContainer);
      // 紧凑等分模式下指示层与悬停水洗层几何同样保持一致。
      expect(_indicatorRect(tester), hoverRect);
      expect(
        _itemDecorationByKey(tester, const ValueKey('sidebar-mode-business')).color,
        Colors.transparent,
      );
      final AnimatedContainer selectedBox = _highlightBoxByKey(
        tester,
        const ValueKey('sidebar-mode-business'),
      );
      expect(selectedBox.padding, hoverBox.padding);
      expect(
        (selectedBox.decoration! as BoxDecoration).borderRadius,
        (hoverBox.decoration! as BoxDecoration).borderRadius,
      );
      expect(
        tester.widget<Text>(find.text('播放列表')).style!.fontWeight,
        hoverStyle.fontWeight,
      );
    });

    testWidgets('绑定 TabController 时点击与滑动都能同步选中态', (tester) async {
      final TabController controller = TabController(
        length: 3,
        vsync: const TestVSync(),
      );
      addTearDown(controller.dispose);

      await pumpAppPage(
        tester,
        Center(
          child: SizedBox(
            width: 360,
            child: AppPillTabBar(
              controller: controller,
              items: const <AppTabItem>[
                AppTabItem(label: '统计'),
                AppTabItem(label: '编辑'),
                AppTabItem(label: '启动'),
              ],
            ),
          ),
        ),
        size: const Size(500, 300),
        designSize: const Size(500, 300),
      );
      await tester.pumpAndSettle();

      final BuildContext context = tester.element(find.byType(AppPillTabBar));
      final AppSemantic s = AppSemantic.of(context);
      await tester.tap(find.byKey(const ValueKey('app-pill-tab-编辑')));
      await tester.pumpAndSettle();
      expect(controller.index, 1);
      expect(_indicatorDecoration(tester).color, s.accentContainer);
      expect(_indicatorRect(tester), _highlightRect(tester, '编辑'));
      expect(_itemDecoration(tester, '编辑').color, Colors.transparent);

      controller.animateTo(2, duration: AppMotion.base, curve: AppMotion.standard);
      await tester.pumpAndSettle();
      expect(_indicatorDecoration(tester).color, s.accentContainer);
      expect(_indicatorRect(tester), _highlightRect(tester, '启动'));
      expect(_itemDecoration(tester, '编辑').color, Colors.transparent);
    });

    testWidgets('拖动 TabBarView 时指示块连续跟随、宽度插值，松手吸附到最近项', (tester) async {
      final TabController controller = TabController(
        length: 3,
        vsync: const TestVSync(),
        animationDuration: AppMotion.base,
      );
      addTearDown(controller.dispose);

      await pumpAppPage(
        tester,
        Center(
          child: SizedBox(
            width: 360,
            height: 320,
            child: Column(
              children: <Widget>[
                AppPillTabBar(
                  controller: controller,
                  items: const <AppTabItem>[
                    AppTabItem(label: '概览'),
                    AppTabItem(label: '游戏库'),
                    AppTabItem(label: '设置'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    controller: controller,
                    children: const <Widget>[
                      ColoredBox(color: Colors.red),
                      ColoredBox(color: Colors.green),
                      ColoredBox(color: Colors.blue),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        size: const Size(500, 400),
        designSize: const Size(500, 400),
      );
      await tester.pumpAndSettle();

      final Rect item0 = _highlightRect(tester, '概览');
      final Rect item1 = _highlightRect(tester, '游戏库');
      final Rect start = _indicatorRect(tester);
      expect(start.left, closeTo(item0.left, 0.5));
      expect(start.width, closeTo(item0.width, 0.5));

      // 拖动未过半松手：回弹到原页。
      final TestGesture backGesture = await tester.startGesture(
        tester.getCenter(find.byType(TabBarView)),
      );
      await backGesture.moveBy(const Offset(-40, 0));
      await tester.pump();
      expect(_indicatorRect(tester).left, greaterThan(start.left + 0.5));
      await backGesture.up();
      await tester.pumpAndSettle();
      expect(controller.index, 0);
      expect(_indicatorRect(tester).left, closeTo(item0.left, 0.5));

      // 拖动过程逐段采样：指示块位置连续变化且宽度按比例插值。
      final TestGesture gesture = await tester.startGesture(
        tester.getCenter(find.byType(TabBarView)),
      );
      await gesture.moveBy(const Offset(-80, 0));
      await tester.pump();
      final Rect mid1 = _indicatorRect(tester);
      await gesture.moveBy(const Offset(-80, 0));
      await tester.pump();
      final Rect mid2 = _indicatorRect(tester);
      expect(mid1.left, greaterThan(item0.left + 1));
      expect(mid2.left, greaterThan(mid1.left + 1));
      expect(mid1.left, lessThan(item1.left));
      expect(mid1.width, greaterThan(item0.width));
      expect(mid1.width, lessThan(item1.width));
      expect(mid2.width, greaterThan(mid1.width));
      expect(mid2.width, lessThanOrEqualTo(item1.width));

      // 越过一半松手：吸附到最近项。
      await gesture.moveBy(const Offset(-60, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(controller.index, 1);
      final Rect end = _indicatorRect(tester);
      expect(end.left, closeTo(item1.left, 0.5));
      expect(end.width, closeTo(item1.width, 0.5));
    });

    testWidgets('绑定 PageController 时拖动 PageView 连续跟随并吸附，点击平滑过渡', (tester) async {
      final PageController pageController = PageController();
      addTearDown(pageController.dispose);

      await pumpAppPage(
        tester,
        Center(
          child: SizedBox(
            width: 360,
            height: 320,
            child: Column(
              children: <Widget>[
                AppPillTabBar(
                  pageController: pageController,
                  onSelected: (_) {},
                  items: const <AppTabItem>[
                    AppTabItem(label: '概览'),
                    AppTabItem(label: '游戏库'),
                    AppTabItem(label: '设置'),
                  ],
                ),
                Expanded(
                  child: PageView(
                    controller: pageController,
                    children: const <Widget>[
                      ColoredBox(color: Colors.red),
                      ColoredBox(color: Colors.green),
                      ColoredBox(color: Colors.blue),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        size: const Size(500, 400),
        designSize: const Size(500, 400),
      );
      await tester.pumpAndSettle();

      final Rect item0 = _highlightRect(tester, '概览');
      final Rect item1 = _highlightRect(tester, '游戏库');
      expect(_indicatorRect(tester).left, closeTo(item0.left, 0.5));

      final TestGesture gesture = await tester.startGesture(
        tester.getCenter(find.byType(PageView)),
      );
      await gesture.moveBy(const Offset(-90, 0));
      await tester.pump();
      final Rect mid1 = _indicatorRect(tester);
      await gesture.moveBy(const Offset(-90, 0));
      await tester.pump();
      final Rect mid2 = _indicatorRect(tester);
      expect(mid1.left, greaterThan(item0.left + 1));
      expect(mid2.left, greaterThan(mid1.left + 1));
      expect(mid1.left, lessThan(item1.left));
      expect(mid1.width, greaterThan(item0.width));
      expect(mid1.width, lessThan(item1.width));
      await gesture.moveBy(const Offset(-60, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(pageController.page!.round(), 1);
      expect(_indicatorRect(tester).left, closeTo(item1.left, 0.5));

      // 点击第三项：PageController 平滑滚动，指示块随页面进度移动。
      final Rect item2 = _highlightRect(tester, '设置');
      await tester.tap(find.byKey(const ValueKey('app-pill-tab-设置')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      final Rect midTap = _indicatorRect(tester);
      expect(midTap.left, greaterThan(item1.left + 1));
      expect(midTap.left, lessThan(item2.left - 1));
      await tester.pumpAndSettle();
      expect(pageController.page!.round(), 2);
      expect(_indicatorRect(tester).left, closeTo(item2.left, 0.5));
    });

    testWidgets('受控 selectedIndex 点击按 AppMotion.base 平滑过渡，不直接跳变', (tester) async {
      int selected = 0;
      await pumpAppPage(
        tester,
        StatefulBuilder(
          builder: (BuildContext context, void Function(void Function()) setState) {
            return Center(
              child: SizedBox(
                width: 360,
                child: AppPillTabBar(
                  selectedIndex: selected,
                  onSelected: (int index) => setState(() => selected = index),
                  items: const <AppTabItem>[
                    AppTabItem(label: '概览'),
                    AppTabItem(label: '游戏库'),
                    AppTabItem(label: '设置'),
                  ],
                ),
              ),
            );
          },
        ),
        size: const Size(500, 300),
        designSize: const Size(500, 300),
      );
      await tester.pumpAndSettle();

      final Rect item0 = _highlightRect(tester, '概览');
      final Rect item1 = _highlightRect(tester, '游戏库');
      await tester.tap(find.byKey(const ValueKey('app-pill-tab-游戏库')));
      await tester.pump();
      expect(_indicatorRect(tester).left, closeTo(item0.left, 0.5));
      await tester.pump(const Duration(milliseconds: 70));
      final Rect mid = _indicatorRect(tester);
      expect(mid.left, greaterThan(item0.left + 1));
      expect(mid.left, lessThan(item1.left - 1));
      await tester.pump(AppMotion.base);
      expect(_indicatorRect(tester).left, closeTo(item1.left, 0.5));
      expect(_indicatorRect(tester).width, closeTo(item1.width, 0.5));
    });

    testWidgets('MediaQuery.disableAnimations 时点击直接落位', (tester) async {
      int selected = 0;
      await pumpAppPage(
        tester,
        Builder(
          builder: (BuildContext context) {
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: StatefulBuilder(
                builder: (BuildContext context, void Function(void Function()) setState) {
                  return Center(
                    child: SizedBox(
                      width: 360,
                      child: AppPillTabBar(
                        selectedIndex: selected,
                        onSelected: (int index) => setState(() => selected = index),
                        items: const <AppTabItem>[
                          AppTabItem(label: '统计'),
                          AppTabItem(label: '编辑'),
                        ],
                      ),
                    ),
                  );
                },
              ),
            );
          },
        ),
        size: const Size(500, 300),
        designSize: const Size(500, 300),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('app-pill-tab-编辑')));
      await tester.pump();
      expect(_indicatorRect(tester), _highlightRect(tester, '编辑'));
    });
  });
}
