import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/pages/motion_studio_lab/catalog/catalog.dart';
import 'package:slime_works/pages/motion_studio_lab/motion_studio_lab_screen.dart';

import 'helpers/page_golden.dart' show loadAppFonts;

/// 组件的舞台主题挂了三套未随应用打包的字族；测试里用仓库自带字体顶名，
/// 否则 flutter_test 的测试字会把文案撑宽、把演示撑溢出
Future<void> _loadStageFonts() async {
  await loadAppFonts();
  final bytes = File('assets/fonts/FZLanTingYuanS-R-GB.ttf').readAsBytesSync();
  for (final family in const ['Schibsted Grotesk', 'Literata']) {
    final loader = FontLoader(family)
      ..addFont(Future.value(ByteData.view(bytes.buffer)));
    await loader.load();
  }
}

void main() {
  setUpAll(_loadStageFonts);

  test('组件库清单收录全部 206 个组件且 id 唯一', () {
    expect(catalog.length, 206);
    expect(catalog.map((e) => e.id).toSet().length, 206);
    expect(categories.length, MotionCategory.values.length);
    expect(
      catalog.every((e) => e.component.isNotEmpty && e.summary.isNotEmpty),
      isTrue,
    );
  });

  testWidgets('组件库实验室：列出全部组件、可筛选分类并可放大交互', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: MotionStudioLabScreen())),
    );
    await tester.pump();

    expect(find.text('组件库实验室'), findsOneWidget);
    expect(find.textContaining('206 / 206 个组件'), findsOneWidget);
    expect(find.byType(GridView), findsOneWidget);
    expect(find.text(catalog.first.name), findsWidgets);

    // 按分类筛选：Authentication 有 12 个组件
    final auth = MotionCategory.authentication;
    final authCount = catalog.where((e) => e.category == auth).length;
    expect(authCount, 12);
    await tester.tap(find.text('${auth.label} $authCount'));
    await tester.pump();
    expect(find.textContaining('$authCount / 206 个组件'), findsOneWidget);
    expect(
      find.text(catalog
          .firstWhere((e) => e.category == auth)
          .name),
      findsOneWidget,
    );

    // 点开第一格进入放大层
    await tester.tap(
      find.text(catalog.firstWhere((e) => e.category == auth).name),
    );
    await tester.pump();
    expect(find.text('重播'), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);

    // 关闭放大层
    await tester.tap(find.text('关闭'));
    await tester.pump();
    expect(find.text('重播'), findsNothing);
  });
}
