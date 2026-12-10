import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:slime_works/core/widgets/breadcrumb.dart';

void main() {
  Widget host(List<BreadcrumbEntry> entries, {bool reduceMotion = false}) {
    return MediaQuery(
      data: MediaQueryData(reduceMotion: reduceMotion),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(width: 500, child: Breadcrumb(entries: entries)),
      ),
    );
  }

  testWidgets('只给末端当前项做换脸：过渡中旧叶与新叶并存，结束后只剩新叶', (tester) async {
    await tester.pumpWidget(
      host(const [BreadcrumbEntry('书库'), BreadcrumbEntry('旧书名')]),
    );

    await tester.pumpWidget(
      host(const [BreadcrumbEntry('书库'), BreadcrumbEntry('新书名')]),
    );
    await tester.pump();

    expect(find.text('旧书名'), findsOneWidget);
    expect(find.text('新书名'), findsOneWidget);
    expect(find.text('书库'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    expect(find.text('旧书名'), findsNothing);
    expect(find.text('新书名'), findsOneWidget);
    expect(find.text('书库'), findsOneWidget);
  });

  testWidgets('减弱动态效果时末端不做位移与模糊', (tester) async {
    await tester.pumpWidget(
      host(const [
        BreadcrumbEntry('书库'),
        BreadcrumbEntry('旧'),
      ], reduceMotion: true),
    );
    await tester.pumpWidget(
      host(const [
        BreadcrumbEntry('书库'),
        BreadcrumbEntry('新'),
      ], reduceMotion: true),
    );

    expect(find.byType(ImageFiltered), findsNothing);
    expect(find.byType(Transform), findsNothing);
  });
}
