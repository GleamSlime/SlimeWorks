import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/motion_lab/cases/case_47_bottom_sheet_detents.dart';

import 'helpers/lab_golden.dart';

void main() {
  testWidgets('轻点仍循环到下一档，不被随后的松手吸附覆盖', (tester) async {
    await mountLabCase(tester, const Case47BottomSheetDetents());
    Finder sheet() => find.byKey(const ValueKey<String>('motion-sheet-47'));
    Finder detent() => find.bySemanticsLabel('底部面板档位');

    await tester.tapAt(tester.getCenter(sheet()));
    await tester.pump();
    expect(tester.getSemantics(detent()).value, '1');
    await tester.pumpAndSettle();
    expect(tester.getSemantics(detent()).value, '1');
  });

  testWidgets('快速上甩可直接从低档到高档，动画中可再次抓住', (tester) async {
    await mountLabCase(tester, const Case47BottomSheetDetents());
    Finder sheet() => find.byKey(const ValueKey<String>('motion-sheet-47'));
    Finder detent() => find.bySemanticsLabel('底部面板档位');
    expect(tester.getSemantics(detent()).value, '0');

    final gesture = await tester.startGesture(tester.getCenter(sheet()));
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(const Offset(0, -28));
      await tester.pump(const Duration(milliseconds: 8));
    }
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.getSemantics(detent()).value, '2');

    final middle = tester.getTopLeft(sheet()).dy;
    final catching = await tester.startGesture(tester.getCenter(sheet()));
    await tester.pump();
    await catching.moveBy(const Offset(0, 26));
    await tester.pump();
    expect(tester.getTopLeft(sheet()).dy, greaterThan(middle));
    await catching.up();
    await tester.pumpAndSettle();
  });
}
