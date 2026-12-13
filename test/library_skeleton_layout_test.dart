import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/pages/ledger/components/ledger_filter_controls.dart';
import 'package:slime_works/pages/ledger/components/ledger_records_states.dart';
import 'package:slime_works/pages/ledger/components/ledger_shared.dart';
import 'package:slime_works/pages/ledger/components/ledger_tx_row_layout.dart';
import 'package:slime_works/pages/ledger/components/ledger_tx_tile.dart';
import 'package:slime_works/pages/ledger/models/ledger_models.dart';
import 'package:slime_works/pages/markdown/widgets/markdown_library_tile.dart';
import 'package:slime_works/pages/markdown/widgets/markdown_load_states.dart';

import 'helpers/page_golden.dart';

void main() {
  setUpAll(() async {
    await loadAppFonts();
  });

  Future<void> pumpMetrics(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(1440, 900),
        builder: (context, _) => MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: SingleChildScrollView(
              child: Center(child: SizedBox(width: 720, child: child)),
            ),
          ),
        ),
      ),
    );
    // 骨架微光是无限循环动画，不能用 pumpAndSettle 等待。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
  }

  testWidgets('账本首屏骨架行与真实流水行等高', (tester) async {
    const tx = LedgerTx(
      merchant: '超市',
      categoryName: '餐饮',
      accountName: '储蓄卡',
      amount: 36,
      occurredAt: '',
    );
    await pumpMetrics(
      tester,
      const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LedgerTxTile(key: ValueKey('real-ledger-row'), tx: tx),
          LedgerRecordsSkeleton(rowKeys: [ValueKey('skeleton-ledger-row')]),
        ],
      ),
    );

    final real = tester.getSize(find.byKey(const ValueKey('real-ledger-row')));
    final skeleton = tester.getSize(
      find.byKey(const ValueKey('skeleton-ledger-row')),
    );
    expect(skeleton.height, closeTo(real.height, 0.5));
  });

  testWidgets('账本骨架每一行都保留副标题，不出现交替行高', (tester) async {
    await pumpMetrics(
      tester,
      const SizedBox(height: 900, child: LedgerRecordsSkeleton()),
    );

    final rows = tester.widgetList<LedgerTxRowLayout>(
      find.byType(LedgerTxRowLayout),
    );
    expect(rows, hasLength(6));
    for (final row in rows) {
      final subtitle = row.subtitle as SkeletonMask;
      final placeholder = subtitle.placeholder as LedgerRowText;
      expect(placeholder.data, '类别 · 时间 · 账户');
    }
  });

  testWidgets('账本筛选胶囊与搜索框骨架复用真实尺寸', (tester) async {
    await pumpMetrics(
      tester,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LedgerFilterPillContent(
            key: const ValueKey('real-filter-pill'),
            label: '全部时间',
            icon: StrokeIcons.calendarMonth,
            active: false,
          ),
          LedgerFilterPillPlaceholder(
            key: const ValueKey('skeleton-filter-pill'),
            label: '全部时间',
            icon: StrokeIcons.calendarMonth,
          ),
          SizedBox(
            width: scaleW(200),
            child: const LedgerRecordSearchField(
              key: ValueKey('real-ledger-search'),
            ),
          ),
          SizedBox(
            width: scaleW(200),
            child: const LedgerRecordSearchField(
              key: ValueKey('skeleton-ledger-search'),
              placeholder: true,
            ),
          ),
        ],
      ),
    );

    final realPill = tester.getSize(
      find.byKey(const ValueKey('real-filter-pill')),
    );
    final skeletonPill = tester.getSize(
      find.byKey(const ValueKey('skeleton-filter-pill')),
    );
    expect(skeletonPill, equals(realPill));

    final realSearch = tester.getSize(
      find.byKey(const ValueKey('real-ledger-search')),
    );
    final skeletonSearch = tester.getSize(
      find.byKey(const ValueKey('skeleton-ledger-search')),
    );
    expect(skeletonSearch.height, closeTo(realSearch.height, 0.5));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('skeleton-ledger-search')),
        matching: find.byType(SkeletonMask),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Markdown 首屏骨架行与真实文档行等高', (tester) async {
    await pumpMetrics(
      tester,
      const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          MarkdownDocumentTilePreview(
            key: ValueKey('real-markdown-row'),
            title: '一篇文档',
            subtitle: 'Markdown · 刚刚更新',
          ),
          MarkdownLibrarySkeleton(rowKeys: [ValueKey('skeleton-markdown-row')]),
        ],
      ),
    );

    final real = tester.getSize(
      find.byKey(const ValueKey('real-markdown-row')),
    );
    final skeleton = tester.getSize(
      find.byKey(const ValueKey('skeleton-markdown-row')),
    );
    expect(skeleton.height, closeTo(real.height, 0.5));
  });

  testWidgets('账本日期分组头骨架与真实头等高', (tester) async {
    await pumpMetrics(
      tester,
      Column(
        children: [
          const LedgerDayHeader(
            key: ValueKey('real-ledger-day-header'),
            date: '2026-12-13',
            income: 128,
            expense: 64,
            count: 3,
          ),
          SizedBox(height: 400, child: const LedgerRecordsSkeleton()),
        ],
      ),
    );

    final real = tester.getSize(
      find.byKey(const ValueKey('real-ledger-day-header')),
    );
    final skeleton = tester.getSize(
      find.byKey(const ValueKey('skeleton-ledger-day-header')),
    );
    expect(skeleton.height, closeTo(real.height, 0.5));
  });

  testWidgets('Markdown 工具栏骨架与真实控件区等高', (tester) async {
    await pumpMetrics(
      tester,
      Column(
        children: [
          Padding(
            key: const ValueKey('real-markdown-toolbar'),
            padding: EdgeInsets.symmetric(
              horizontal: AppTheme.metrics.kSpace16,
              vertical: AppTheme.metrics.kSpace10,
            ),
            child: Row(
              children: [
                const MarkdownBreadcrumbButton(label: '当前目录', current: true),
                const Spacer(),
                SizedBox(
                  width: scaleW(190),
                  child: const MarkdownLibrarySearchField(),
                ),
              ],
            ),
          ),
          const MarkdownListToolbarSkeleton(),
        ],
      ),
    );

    final real = tester.getSize(
      find.byKey(const ValueKey('real-markdown-toolbar')),
    );
    final skeleton = tester.getSize(
      find.byKey(const ValueKey('skeleton-markdown-toolbar')),
    );
    expect(skeleton.height, closeTo(real.height, 0.5));

    final searchMask = tester.widget<SkeletonMask>(
      find.descendant(
        of: find.byType(MarkdownLibrarySearchField).last,
        matching: find.byType(SkeletonMask),
      ),
    );
    expect(searchMask.placeholder, isA<Text>());
    final maskedText = searchMask.placeholder as Text;
    expect(maskedText.data, '搜索当前目录');
  });

  testWidgets('Markdown 骨架列表不额外吞掉 iOS 顶部安全区', (tester) async {
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(393, 852),
        builder: (context, _) => MaterialApp(
          theme: AppTheme.lightTheme,
          home: MediaQuery(
            data: const MediaQueryData(
              padding: EdgeInsets.only(top: 59, bottom: 34),
            ),
            child: Scaffold(
              body: Column(
                children: const [
                  SizedBox(height: 100),
                  Expanded(child: MarkdownLibrarySkeleton(itemCount: 1)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final list = tester.widget<ListView>(find.byType(ListView));
    expect(
      list.padding,
      EdgeInsets.symmetric(vertical: AppTheme.metrics.kSpace8),
    );
    final firstTileTop = tester
        .getTopLeft(find.byType(MarkdownLibraryTile).first)
        .dy;
    expect(firstTileTop, closeTo(100 + AppTheme.metrics.kSpace8, 0.5));
  });

  testWidgets('Markdown 文件夹树骨架与真实节点等高', (tester) async {
    await pumpMetrics(
      tester,
      Column(
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace8),
            child: const MarkdownTreeTile(
              key: ValueKey('real-tree-tile'),
              label: '文件夹',
              icon: StrokeIcons.folder,
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace8),
            child: const MarkdownTreeTile(
              key: ValueKey('skeleton-tree-tile'),
              label: '文件夹',
              icon: StrokeIcons.folder,
              placeholder: true,
            ),
          ),
        ],
      ),
    );

    final real = tester.getSize(find.byKey(const ValueKey('real-tree-tile')));
    final skeleton = tester.getSize(
      find.byKey(const ValueKey('skeleton-tree-tile')),
    );
    expect(skeleton.height, closeTo(real.height, 0.5));
  });

  testWidgets('SkeletonMask 在紧宽度约束下仍保留比例', (tester) async {
    await pumpMetrics(
      tester,
      Align(
        alignment: Alignment.centerLeft,
        child: SizedBox(
          width: 200,
          child: Builder(
            builder: (context) => SkeletonMask(
              widthFactor: 0.5,
              placeholder: Text('标题', style: AppTextStyles.rowTitle(context)),
            ),
          ),
        ),
      ),
    );

    final mask = tester.getSize(
      find.descendant(
        of: find.byType(SkeletonMask),
        matching: find.byType(FractionallySizedBox),
      ),
    );
    expect(mask.width, closeTo(100, 0.5));
  });

  testWidgets('账本与 Markdown 骨架沿用统一微光容器', (tester) async {
    await pumpMetrics(
      tester,
      const Column(
        children: [
          LedgerRecordsSkeleton(),
          MarkdownLibrarySkeleton(itemCount: 1),
          MarkdownFolderTreeSkeleton(),
          MarkdownListToolbarSkeleton(),
        ],
      ),
    );

    expect(find.byType(AppSkeleton), findsNWidgets(4));
  });
}
