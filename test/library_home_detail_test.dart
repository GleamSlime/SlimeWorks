import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/pages/collection/library/components/library_book_detail_sections.dart';
import 'package:slime_works/pages/collection/library/components/library_home_view.dart';
import 'package:slime_works/pages/collection/library/library_book_detail_screen.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

import 'helpers/page_golden.dart';

class _FakeDetailsService extends NovelDetailsService {
  _FakeDetailsService(this.details);

  final NovelDetailsData details;

  @override
  Future<NovelDetailsData> fetch(NovelMetadata novel) async => details;
}

NovelMetadata _book(
  String id,
  String title, {
  String? author,
  NovelFormat format = NovelFormat.epub,
  double progress = 0,
  int? lastReadAt,
  String? coverPath,
}) => NovelMetadata(
  id: id,
  title: title,
  author: author,
  filePath: '/books/$id.${format.name}',
  format: format,
  fileSize: BigInt.from(2 * 1024 * 1024),
  modifiedAt: 0,
  addedAt: 0,
  progress: progress,
  lastReadAt: lastReadAt,
  isFavorite: false,
  tags: const <String>['科幻'],
  coverPath: coverPath,
);

const _pixelPng =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await getIt.reset();
    getIt.registerSingleton<NodeSettingsService>(NodeSettingsService());
  });

  tearDown(() async {
    Get.delete<NovelLibraryViewModel>(force: true);
    await getIt.reset();
  });

  test('解析远程合成 ID 与展示格式', () {
    final remote = parseRemoteNovelId('remote:node-a:raw-book-1');
    expect(remote?.nodeId, 'node-a');
    expect(remote?.rawId, 'raw-book-1');
    expect(parseRemoteNovelId('local-book'), isNull);
    expect(formatReadingDuration(0), '暂未阅读');
    expect(formatReadingDuration(30), '不足 1 分钟');
    expect(formatReadingDuration(125), '2 分钟');
    expect(formatReadingDuration(3660), '1 小时 1 分钟');
    expect(readingStatusLabel(0), '未读');
    expect(readingStatusLabel(0.3), '在读');
    expect(readingStatusLabel(1), '已读完');
  });

  test('书籍详情 JSON 解析包含字数、章节、EPUB 元数据与阅读时长', () {
    final details = NovelDetailsData.fromJson(<String, dynamic>{
      'novel_id': 'book-1',
      'reading_seconds': 3660,
      'word_count': 123456,
      'chapter_count': 2,
      'chapters': <Map<String, dynamic>>[
        <String, dynamic>{'index': 0, 'title': '第一章 启程'},
        <String, dynamic>{'index': 1, 'title': '第二章 星海'},
      ],
      'epub': <String, dynamic>{
        'publisher': '示例出版社',
        'language': 'zh-CN',
        'published_date': '2026-01-01',
        'identifier': 'isbn:9780000000001',
        'description': '一段内容简介',
        'subjects': <String>['科幻', '冒险'],
      },
    });
    expect(details.readingSeconds, 3660);
    expect(details.wordCount, 123456);
    expect(details.chapters.length, 2);
    expect(details.epub?.publisher, '示例出版社');
    expect(details.epub?.subjects, <String>['科幻', '冒险']);
  });

  testWidgets('书籍详情页把封面写入全局背景图、统计与章节入口', (tester) async {
    const details = NovelDetailsData(
      novelId: 'book-1',
      readingSeconds: 3660,
      wordCount: 123456,
      chapterCount: 2,
      chapters: <NovelChapterSummary>[
        NovelChapterSummary(index: 0, title: '第一章 启程'),
        NovelChapterSummary(index: 1, title: '第二章 星海'),
      ],
      epub: NovelEpubExtras(
        publisher: '示例出版社',
        language: 'zh-CN',
        publishedDate: '2026-01-01',
        description: '一段内容简介',
        subjects: <String>['科幻', '冒险'],
      ),
    );
    getIt.registerSingleton<NovelDetailsService>(
      _FakeDetailsService(details),
    );
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    final novel = _book(
      'book-1',
      '测试之书',
      author: '作者甲',
      progress: 0.35,
      coverPath: _pixelPng,
    );
    await pumpAppPage(tester, LibraryBookDetailScreen(novel: novel));
    await tester.pumpAndSettle();

    // 背景图走应用全局机制，页面内不再自绘一张只覆盖正文的模糊背景。
    expect(getIt<DesktopScreenProvider>().globalBackgroundPath.value, _pixelPng);
    expect(find.byType(ImageFiltered), findsNothing);
    expect(
      tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor,
      Colors.transparent,
    );
    expect(find.text('测试之书'), findsWidgets);
    expect(find.text('作者甲'), findsWidgets);
    expect(find.text('1 小时 1 分钟'), findsWidgets);
    expect(find.text('12.3 万字'), findsWidgets);
    expect(find.text('示例出版社'), findsOneWidget);
    expect(find.text('一段内容简介'), findsOneWidget);
    expect(find.byKey(const ValueKey('detail-start-reading')), findsNothing);
    expect(find.byKey(const ValueKey('detail-resume-reading')), findsOneWidget);
    expect(find.text('阅读 第一章 启程'), findsOneWidget);
    expect(find.byKey(const ValueKey('detail-chapter-list')), findsOneWidget);
    expect(find.text('第一章 启程'), findsOneWidget);
  });

  testWidgets('详情页阅读按钮未读显示开始阅读、读过显示最后阅读章节', (tester) async {
    const details = NovelDetailsData(
      novelId: 'book-1',
      readingSeconds: 60,
      wordCount: 1000,
      chapterCount: 2,
      chapters: <NovelChapterSummary>[
        NovelChapterSummary(index: 0, title: '第一章 启程'),
        NovelChapterSummary(index: 1, title: '第二章 星海'),
      ],
    );
    getIt.registerSingleton<NovelDetailsService>(
      _FakeDetailsService(details),
    );
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    final vm = Get.put(NovelLibraryViewModel());
    final unread = _book('book-1', '测试之书', author: '作者甲');
    vm.novels.assignAll(<NovelMetadata>[unread]);
    await pumpAppPage(tester, LibraryBookDetailScreen(novel: unread));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('detail-start-reading')), findsOneWidget);
    expect(find.byKey(const ValueKey('detail-resume-reading')), findsNothing);
    expect(find.text('开始阅读'), findsOneWidget);

    // 模拟阅读器保存进度后返回：详情页即使仍持有旧的 widget.novel，也要按 VM 实时进度显示最后章节。
    vm.applyReadingProgress(novelId: unread.id, progress: 0.6);
    await pumpAppPage(tester, LibraryBookDetailScreen(novel: unread));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('detail-start-reading')), findsNothing);
    expect(find.byKey(const ValueKey('detail-resume-reading')), findsOneWidget);
    expect(find.text('阅读 第二章 星海'), findsOneWidget);
  });

  testWidgets('详情页磨砂背景跟随主题背景主色并在切换主题时同步', (tester) async {
    const details = NovelDetailsData(
      novelId: 'book-1',
      readingSeconds: 60,
      wordCount: 1000,
      chapterCount: 2,
      chapters: <NovelChapterSummary>[
        NovelChapterSummary(index: 0, title: '第一章 启程'),
      ],
    );
    getIt.registerSingleton<NovelDetailsService>(
      _FakeDetailsService(details),
    );
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    final novel = _book('book-1', '测试之书', author: '作者甲');
    registerPageServices();
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final themeMode = ValueNotifier<ThemeMode>(ThemeMode.light);
    addTearDown(themeMode.dispose);
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(375, 815),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return ValueListenableBuilder<ThemeMode>(
            valueListenable: themeMode,
            builder: (context, mode, _) => MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: mode,
              home: LibraryBookDetailScreen(novel: novel),
            ),
          );
        },
      ),
    );
    await tester.pumpAndSettle();

    final scaffold = find.byType(Scaffold).first;
    expect(
      tester.widget<Scaffold>(scaffold).backgroundColor,
      Colors.transparent,
    );
    LinearGradient detailScrim() {
      final boxes = tester.widgetList<DecoratedBox>(
        find.descendant(
          of: find.byType(LibraryBookDetailScreen),
          matching: find.byType(DecoratedBox),
        ),
      );
      final box = boxes.firstWhere(
        (item) =>
            item.decoration is BoxDecoration &&
            (item.decoration as BoxDecoration).gradient is LinearGradient,
      );
      return (box.decoration as BoxDecoration).gradient! as LinearGradient;
    }

    // 背景图由全局外壳绘制；页面可读性渐变需跟随主题画布色，而非固定黑色。
    expect(
      detailScrim().colors.first,
      AppSemantic.light.canvas.withValues(alpha: 0.08),
    );
    themeMode.value = ThemeMode.dark;
    await tester.pumpAndSettle();
    expect(
      detailScrim().colors.first,
      AppSemantic.dark.canvas.withValues(alpha: 0.08),
    );
    final panel = tester.widget<Container>(
      find
          .descendant(
            of: find.byType(LibraryDetailFrostedPanel).first,
            matching: find.byType(Container),
          )
          .first,
    );
    final decoration = panel.decoration! as BoxDecoration;
    expect(
      decoration.color,
      AppSemantic.dark.surface.withValues(alpha: 0.42),
    );
  });

  testWidgets('详情页移动端统计卡片两列铺满且与头部/封面区域对齐', (tester) async {
    const details = NovelDetailsData(
      novelId: 'book-1',
      readingSeconds: 60,
      wordCount: 1000,
      chapterCount: 2,
      chapters: <NovelChapterSummary>[
        NovelChapterSummary(index: 0, title: '第一章 启程'),
      ],
    );
    getIt.registerSingleton<NovelDetailsService>(
      _FakeDetailsService(details),
    );
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    final novel = _book('book-1', '响应式之书', author: '作者甲');
    await pumpAppPage(
      tester,
      LibraryBookDetailScreen(novel: novel),
      size: const Size(390, 900),
      designSize: const Size(375, 815),
    );
    await tester.pumpAndSettle();

    final hero = tester.getRect(
      find.byKey(const ValueKey('detail-hero-card')),
    );
    final first = tester.getRect(
      find.byKey(const ValueKey('detail-stat-阅读时长')),
    );
    final second = tester.getRect(
      find.byKey(const ValueKey('detail-stat-阅读状态')),
    );
    expect(first.top, closeTo(second.top, 0.5));
    expect(first.width, closeTo(second.width, 0.5));
    expect(first.left, closeTo(hero.left, 1));
    expect(second.right, closeTo(hero.right, 1));
    expect(hero.left, closeTo(390 - hero.right, 1));
    expect(first.width, greaterThan(hero.width * 0.4));
  });

  testWidgets('详情页宽屏统计卡片四列铺满约束宽度', (tester) async {
    const details = NovelDetailsData(
      novelId: 'book-1',
      readingSeconds: 60,
      wordCount: 1000,
      chapterCount: 2,
      chapters: <NovelChapterSummary>[
        NovelChapterSummary(index: 0, title: '第一章 启程'),
      ],
    );
    getIt.registerSingleton<NovelDetailsService>(
      _FakeDetailsService(details),
    );
    getIt.registerSingleton<NovelReadingStatsService>(
      NovelReadingStatsService(),
    );
    final novel = _book('book-1', '宽屏之书', author: '作者甲');
    await pumpAppPage(
      tester,
      LibraryBookDetailScreen(novel: novel),
      size: const Size(1200, 1000),
      designSize: const Size(1920, 1080),
    );
    await tester.pumpAndSettle();

    final hero = tester.getRect(
      find.byKey(const ValueKey('detail-hero-card')),
    );
    final cards = [
      '阅读时长',
      '阅读状态',
      '字数',
      '章节数',
    ].map(
      (label) => tester.getRect(
        find.byKey(ValueKey('detail-stat-$label')),
      ),
    ).toList();
    for (final card in cards) {
      expect(card.top, closeTo(cards.first.top, 0.5));
      expect(card.width, closeTo(cards.first.width, 0.5));
    }
    expect(cards.first.left, closeTo(hero.left, 1));
    expect(cards.last.right, closeTo(hero.right, 1));
    expect(hero.width, closeTo(1120, 1));
  });

  testWidgets('书库首页展示最近阅读与阅读时间最长的书籍', (tester) async {
    final vm = Get.put(NovelLibraryViewModel());
    final now = DateTime.now().millisecondsSinceEpoch;
    final recentBook = _book(
      'recent-book',
      '最近读的书',
      progress: 0.4,
      lastReadAt: now,
    );
    final longBook = _book(
      'long-book',
      '读得最久的书',
      progress: 0.6,
      lastReadAt: now - 10000,
    );
    vm.novels.assignAll(<NovelMetadata>[recentBook, longBook]);
    final stats = NovelReadingStatsService();
    await stats.recordSession(novel: recentBook, seconds: 600, localOnly: true);
    await stats.recordSession(novel: longBook, seconds: 7200, localOnly: true);
    getIt.registerSingleton<NovelReadingStatsService>(stats);

    await pumpAppPage(
      tester,
      LibraryHomeView(
        viewModel: vm,
        onBrowseAll: () {},
        onRefresh: () async {},
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('最近阅读'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('阅读时间最长'),
      200,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(find.text('阅读时间最长'), findsOneWidget);
    expect(find.text('最近读的书'), findsWidgets);
    expect(find.text('读得最久的书'), findsWidgets);
    expect(find.text('2 小时'), findsWidgets);
    expect(find.byType(LibraryRootTabs), findsNothing);
  });
}
