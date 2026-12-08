import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/pages/novel_library/components/novel_card.dart';

void main() {
  testWidgets('拖拽浮影 / 原位占位卡不响应点击与删除', (tester) async {
    var taps = 0;
    var deletes = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 240,
              height: 420,
              child: NovelCard(
                title: '拖拽中的书',
                author: '作者',
                format: 'TXT',
                progress: 0,
                // 浮影与 childWhenDragging 没有真实业务动作可接；
                // 空回调会让卡片看起来可点，却什么都不发生。
                interactionsEnabled: false,
                onTap: () => taps++,
                onDelete: () => deletes++,
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(NovelCard));
    await tester.pump();

    expect(taps, 0);
    expect(deletes, 0);
    expect(find.byTooltip('删除'), findsNothing);
  });

  testWidgets('普通卡片仍可点击并显示删除入口', (tester) async {
    var taps = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 240,
              height: 420,
              child: NovelCard(
                title: '正常书',
                author: '作者',
                format: 'TXT',
                progress: 0,
                onTap: () => taps++,
                onDelete: () {},
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byTooltip('删除'), findsOneWidget);
    await tester.tap(find.text('正常书').first);
    await tester.pump();
    expect(taps, 1);
  });
}
