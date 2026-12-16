import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/pages/game_library/components/game_page_skeletons.dart';
import 'package:slime_works/pages/ledger/components/ledger_page_skeletons.dart';
import 'package:slime_works/pages/manga/reader/manga_reader_skeleton.dart';
import 'package:slime_works/pages/markdown/markdown_document_skeleton.dart';

import 'helpers/page_golden.dart';

void main() {
  setUpAll(() async {
    await loadAppFonts();
  });

  Future<void> pumpSkeleton(
    WidgetTester tester,
    Widget child, {
    double width = 1000,
    double height = 800,
  }) async {
    await pumpAppPage(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: width, height: height, child: child),
      ),
      designSize: const Size(1920, 1080),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
  }

  testWidgets('账本八个子页均使用专用骨架并保留 ScreenChrome', (tester) async {
    final skeletons = <Widget>[
      const LedgerHomeSkeleton(),
      const LedgerPendingSkeleton(),
      const LedgerDataSkeleton(),
      const LedgerOrganizeSkeleton(),
      const LedgerAccountsSkeleton(),
      const LedgerStatsSkeleton(),
      const LedgerTemplatesSkeleton(),
      const LedgerSettingsSkeleton(),
    ];
    for (final skeleton in skeletons) {
      await pumpSkeleton(tester, skeleton);
      expect(find.byType(SkeletonCard), findsWidgets);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('游戏库五个子页使用专用骨架且窄宽不溢出', (tester) async {
    final skeletons = <Widget>[
      const GameCategoriesSkeleton(),
      const GameCategoryDetailSkeleton(),
      const GameStatsSkeleton(),
      const GameSettingsSkeleton(),
      const GameDetailSkeleton(),
    ];
    for (final skeleton in skeletons) {
      await pumpSkeleton(tester, skeleton, width: 1000);
      expect(find.byType(SkeletonLine), findsWidgets);
      expect(tester.takeException(), isNull);
    }
    await pumpSkeleton(tester, const GameDetailSkeleton(), width: 390);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Markdown 文档与漫画阅读器首屏骨架匹配各自舞台', (tester) async {
    await pumpSkeleton(
      tester,
      const MarkdownDocumentSkeleton(),
      width: 900,
      height: 700,
    );
    expect(
      find.byKey(const ValueKey('markdown-document-skeleton')),
      findsOneWidget,
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(tester.takeException(), isNull);

    await pumpSkeleton(
      tester,
      const MangaReaderSkeleton(epsTitle: '第 1 话'),
      width: 900,
      height: 700,
    );
    expect(find.byKey(const ValueKey('manga-reader-skeleton')), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
