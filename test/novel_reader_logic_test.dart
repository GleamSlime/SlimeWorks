// 小说阅读器 ViewModel 可测逻辑切片单测。
//
// 设计约束（不触发 FFI / 不发真实网络 / 不需要 RustLib.init）：
// - NovelReaderViewModel 构造函数只接收 NovelMetadata，直接 new 即可，
//   不走 Get.put（避免 onInit 里的自动 loadNovelContent 触发 FRB）。
// - 章节内容加载路径（getChapterContent 等 FRB 调用）在测试环境必抛，
//   VM 自身 try/catch 吞掉，本文件同时锁定"FFI 不可用时错误被兜住"。
// - 翻译管线经注册 OllamaService 桩子类驱动：translateCurrentChapter 内
//   getIt.get<OllamaService>() 命中桩实现，可端到端验证 _cleanTranslationResult
//   与 HTML 文本节点替换；全程不发网络。
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
// assignAll 等 Rx 集合扩展由 get 包提供（hide 避免与 dio 的同名类型冲突）
// ignore: depend_on_referenced_packages
import 'package:get/get.dart' hide Response, FormData, MultipartFile;
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/mock/data/novel_mock_data.dart';
import 'package:slime_works/mock/mock_mode.dart';
import 'package:slime_works/mock/seams/novel_api_seam.dart' as novel_api;
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/services/screen_wake_lock.dart';
import 'package:slime_works/core/services/reader_window_protocol.dart';
import 'package:slime_works/core/services/reader_window_service.dart';
import 'package:slime_works/core/services/ollama/ollama_models.dart';
import 'package:slime_works/core/services/ollama/ollama_service.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/pages/novel_reader/components/reader_annotation_panel.dart';
import 'package:slime_works/pages/novel_reader/components/reader_content.dart';
import 'package:slime_works/pages/novel_reader/components/reader_curl_effect.dart';
import 'package:slime_works/pages/novel_reader/components/reader_curl_page_view.dart';
import 'package:slime_works/pages/novel_reader/components/reader_search_panel.dart';
import 'package:slime_works/pages/novel_reader/novel_reader_page.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_works/view_models/novel_reader_reading_sync.dart';
import 'package:slime_works/view_models/novel_reader_viewmodel.dart';

import 'helpers/page_golden.dart';

/// 桩 Ollama 服务：translate 从预设映射取译文，可指定按文本抛错。
class _StubNovelLibraryViewModel extends NovelLibraryViewModel {
  @override
  Future<void> onInitAsync() async {}
}

/// 在下一次 build 锁定阶段回调 onBuild，用于复现路由销毁时的同步状态写回。
/// 从书库/详情页 push 阅读器路由，用于验证翻页手势不会误触发路由返回。
class _ReaderRouteHost extends StatelessWidget {
  const _ReaderRouteHost({required this.novel});

  final NovelMetadata novel;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          key: const ValueKey('open-reader-route'),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => NovelReaderPage(novel: novel),
            ),
          ),
          child: const Text('打开阅读器'),
        ),
      ),
    );
  }
}

class _LockedSyncHost extends StatefulWidget {
  const _LockedSyncHost({super.key, required this.onBuild, required this.child});

  final VoidCallback onBuild;
  final Widget child;

  @override
  State<_LockedSyncHost> createState() => _LockedSyncHostState();
}

class _LockedSyncHostState extends State<_LockedSyncHost> {
  bool _pending = false;

  void trigger() => setState(() => _pending = true);

  @override
  Widget build(BuildContext context) {
    if (_pending) {
      _pending = false;
      widget.onBuild();
    }
    return widget.child;
  }
}

class _FakeReaderWindowService extends ReaderWindowService {
  int opened = 0;

  @override
  bool get isSupported => true;

  @override
  Future<ReaderWindowHandle?> openReader(ReaderWindowPayload payload) async {
    opened++;
    return null;
  }
}

class _StubOllamaService extends OllamaService {
  final Map<String, String> responses = {};
  final Set<String> failOn = {};
  final List<String> calls = [];
  void Function(int callCount, String text)? onTranslate;

  @override
  Future<String> translate({
    required String model,
    required String text,
    required TranslationLanguagePair languagePair,
    void Function(String chunk)? onChunk,
    CancelToken? cancelToken,
  }) async {
    calls.add(text);
    final result = responses[text] ?? '译文:$text';
    onTranslate?.call(calls.length, text);
    if (failOn.contains(text)) throw Exception('模拟翻译失败');
    return result;
  }
}

NovelMetadata book({String id = 'n1', double progress = 0}) {
  return NovelMetadata(
    id: id,
    title: '测试书',
    filePath: '/lib/$id.txt',
    format: NovelFormat.txt,
    fileSize: BigInt.one,
    modifiedAt: 0,
    addedAt: 0,
    progress: progress,
    isFavorite: false,
    tags: const [],
  );
}

NovelChapter chapter(int i) =>
    NovelChapter(id: 'c$i', title: '第$i章', index: BigInt.from(i));

SearchMatch matchAt(int chapterIndex, {int position = 0}) {
  return SearchMatch(
    chapterIndex: BigInt.from(chapterIndex),
    chapterTitle: '第$chapterIndex章',
    position: BigInt.from(position),
    snippet: '命中片段',
  );
}

/// 让 FRB 调用失败后的异步 catch/finally 完成传播。
Future<void> settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

double _contrastRatio(Color foreground, Color background) {
  final first = foreground.computeLuminance();
  final second = background.computeLuminance();
  final lighter = first > second ? first : second;
  final darker = first > second ? second : first;
  return (lighter + 0.05) / (darker + 0.05);
}

void _expectReadableContrast(Color foreground, Color background) {
  expect(_contrastRatio(foreground, background), greaterThanOrEqualTo(4.5));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late NovelReaderViewModel vm;

  setUp(() {
    vm = NovelReaderViewModel(book());
  });

  // ── 章节边界状态机 ─────────────────────────────────────────────────────────

  group('章节导航边界', () {
    setUp(() {
      vm.chapters.assignAll([chapter(0), chapter(1), chapter(2)]);
    });

    test('首页 hasPreviousChapter=false / 末页 hasNextChapter=false', () {
      expect(vm.hasPreviousChapter(), isFalse);
      expect(vm.hasNextChapter(), isTrue);
      vm.currentChapterIndex.value = 2;
      expect(vm.hasPreviousChapter(), isTrue);
      expect(vm.hasNextChapter(), isFalse);
    });

    test('previousChapter / nextChapter 边界处不移动索引', () {
      vm.previousChapter(); // 已在 0，守卫不通过，不触发加载
      expect(vm.currentChapterIndex.value, 0);
      expect(vm.errorMessage.value, isEmpty); // 未走 FFI

      vm.currentChapterIndex.value = 2;
      vm.nextChapter(); // 已在末页
      expect(vm.currentChapterIndex.value, 2);
    });

    test('nextChapter 前进一章：索引立即更新，FFI 失败被兜住', () async {
      vm.nextChapter();
      expect(vm.currentChapterIndex.value, 1); // 索引先于加载同步更新
      await settle();
      // 未初始化 RustLib：getChapterContent 抛错 → errorMessage 记录、loading 归位
      expect(vm.errorMessage.value, isNotEmpty);
      expect(vm.isLoading.value, isFalse);
    });

    test('goToChapter 越界索引不改动当前章，也不触发加载', () {
      vm.currentChapterIndex.value = 1;
      vm.goToChapter(-1);
      vm.goToChapter(3);
      expect(vm.currentChapterIndex.value, 1);
      expect(vm.errorMessage.value, isEmpty);
      expect(vm.isLoading.value, isFalse);
    });

    test('goToChapter 合法索引：立即更新并走（失败的）内容加载', () async {
      vm.goToChapter(2);
      expect(vm.currentChapterIndex.value, 2);
      await settle();
      expect(vm.errorMessage.value, isNotEmpty);
      expect(vm.isLoading.value, isFalse);
    });

    test('空章节列表时任何跳转都不动状态', () async {
      final empty = NovelReaderViewModel(book());
      empty.goToChapter(0);
      empty.nextChapter();
      empty.previousChapter();
      expect(empty.currentChapterIndex.value, 0);
      expect(empty.errorMessage.value, isEmpty);
      await settle();
      expect(empty.isLoading.value, isFalse);
    });
  });

  // ── HTML 缓存与逐出 ───────────────────────────────────────────────────────

  test('章内滚动比例被记录并夹紧，切章后回到新章起点', () async {
    vm.chapters.assignAll([chapter(0), chapter(1)]);
    vm.updateChapterFraction(0.42);
    expect(vm.currentChapterFraction, closeTo(0.42, 0.0001));
    vm.updateChapterFraction(2);
    expect(vm.currentChapterFraction, 1.0);
    vm.nextChapter();
    expect(vm.currentChapterFraction, 0.0);
    await settle();
  });

  test('本机恢复章内比例，并按章节加比例公式持久化', () async {
    SharedPreferences.setMockInitialValues({});
    await MockMode.setRuntimeEnabled(true);
    addTearDown(() => MockMode.setRuntimeEnabled(false));
    final data = MockNovelData.instance;
    final added = novel_api
        .addNovel(filePaths: ['/mock/progress-check.txt'])
        .single;
    vm = NovelReaderViewModel(
      NovelMetadata(
        id: added.id,
        title: added.title,
        filePath: added.filePath,
        format: added.format,
        fileSize: added.fileSize,
        modifiedAt: added.modifiedAt,
        addedAt: added.addedAt,
        progress: 0.26,
        isFavorite: false,
        tags: const [],
      ),
    );

    await vm.loadNovelContent();
    expect(vm.errorMessage.value, isEmpty);
    expect(vm.currentChapterIndex.value, 1);
    expect(vm.currentChapterFraction, closeTo(0.3, 0.0001));

    vm.updateChapterFraction(0.4);
    final saved = data.novels.firstWhere((n) => n.id == added.id);
    expect(saved.progress, closeTo(1.4 / vm.chapters.length, 0.0001));

    vm.nextChapter();
    await settle();
    final turned = data.novels.firstWhere((n) => n.id == added.id);
    expect(turned.progress, closeTo(2 / vm.chapters.length, 0.0001));
  });

  testWidgets('本机切章等新正文布局完成后再恢复章内位置', (tester) async {
    vm.chapters.assignAll([chapter(0), chapter(1)]);
    vm.currentContent.value = List.generate(
      120,
      (i) => '旧正文第$i行，确保章节可以滚动。',
    ).join('\n');
    vm.currentChapterFraction = 0.5;
    await pumpAppPage(
      tester,
      Scaffold(body: ReaderContent(controller: vm)),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();

    vm.currentChapterIndex.value = 1;
    await tester.pump();
    vm.currentContent.value = List.generate(
      160,
      (i) => '新正文第$i行，确保章节可以滚动。',
    ).join('\n');
    await tester.pumpAndSettle();

    final scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    expect(
      scrollable.position.pixels,
      closeTo(scrollable.position.maxScrollExtent * 0.5, 1),
    );
    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('桌面正文行宽随窗口铺开、滚轮自然滚动且使用外部控制器', (tester) async {
    vm.chapters.assignAll([chapter(0)]);
    vm.currentContent.value = List.generate(
      400,
      (i) => '桌面正文第$i行，确保虚拟滚动章节可以滚动。',
    ).join('\n');
    final scrollController = ScrollController();
    final progress = <double>[];
    await pumpAppPage(
      tester,
      Scaffold(
        body: ReaderContent(
          controller: vm,
          backgroundColor: AppReaderPaper.graphite,
          scrollController: scrollController,
          onProgressChanged: progress.add,
        ),
      ),
      size: const Size(1440, 900),
      designSize: const Size(1440, 900),
    );
    await tester.pumpAndSettle();

    final text = find.byType(SelectableText).first;
    // 左右留白由 820 固定行宽改为按窗口铺开：1440 下约 201.6，不再空出 310
    expect(tester.getTopLeft(text).dx, closeTo(201.6, 2));
    final foreground = tester.widget<SelectableText>(text).style!.color!;
    _expectReadableContrast(foreground, AppReaderPaper.graphite);
    expect(scrollController.hasClients, isTrue);

    await tester.sendEventToBinding(
      PointerScrollEvent(
        kind: PointerDeviceKind.mouse,
        device: 1,
        position: tester.getCenter(find.byType(ReaderContent)),
        scrollDelta: const Offset(0, 160),
      ),
    );
    await tester.pumpAndSettle();
    expect(scrollController.offset, greaterThan(0));
    expect(progress, isNotEmpty);
    expect(progress.last, greaterThan(0));

    await unmountPage(tester);
    expect(scrollController.hasClients, isFalse);
    scrollController.dispose();
    vm.onClose();
  });

  testWidgets('虚拟滚动正文同样响应桌面滚轮与外部控制器', (tester) async {
    vm.chapters.assignAll([chapter(0)]);
    vm.currentContent.value = '山' * 210000;
    final scrollController = ScrollController();
    await pumpAppPage(
      tester,
      Scaffold(
        body: ReaderContent(controller: vm, scrollController: scrollController),
      ),
      size: const Size(1440, 900),
      designSize: const Size(1440, 900),
    );
    await tester.pumpAndSettle();

    expect(find.byType(CustomScrollView), findsOneWidget);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        kind: PointerDeviceKind.mouse,
        device: 1,
        position: tester.getCenter(find.byType(ReaderContent)),
        scrollDelta: const Offset(0, 160),
      ),
    );
    await tester.pumpAndSettle();
    expect(scrollController.offset, greaterThan(0));

    await unmountPage(tester);
    expect(scrollController.hasClients, isFalse);
    scrollController.dispose();
    vm.onClose();
  });

  testWidgets('支持平台显示独立悬浮窗入口并回调打开', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await MockMode.setRuntimeEnabled(true);
    Get.reset();
    registerPageServices();
    final data = MockNovelData.instance;
    final metadata = data.addFromPath('/mock/float-entry.txt');
    data.contents[metadata.filePath] = NovelContent(
      novelId: metadata.id,
      chapters: [
        NovelChapter(
          id: '${metadata.id}-1',
          title: '第 1 章',
          index: BigInt.zero,
          content: '用于验证悬浮窗入口的正文。\n第二行。',
        ),
      ],
    );
    Get.put<NovelLibraryViewModel>(
      _StubNovelLibraryViewModel()..novels.assignAll([metadata]),
    );
    final windowService = _FakeReaderWindowService();
    if (getIt.isRegistered<ReaderWindowService>()) {
      await getIt.unregister<ReaderWindowService>();
    }
    getIt.registerSingleton<ReaderWindowService>(windowService);
    addTearDown(() async {
      if (getIt.isRegistered<ReaderWindowService>()) {
        await getIt.unregister<ReaderWindowService>();
      }
      Get.reset();
      await MockMode.setRuntimeEnabled(false);
    });

    await pumpAppPage(
      tester,
      NovelReaderPage(novel: metadata),
      size: const Size(1000, 800),
      designSize: const Size(1000, 800),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('悬浮窗阅读'), findsOneWidget);
    await tester.tap(find.byTooltip('悬浮窗阅读'));
    await tester.pump();
    expect(windowService.opened, 1);
    await unmountPage(tester);
  });

  testWidgets('窄悬浮阅读窗按 Esc 隐藏整个应用而不关闭阅读页', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await MockMode.setRuntimeEnabled(true);
    Get.reset();
    registerPageServices();
    final data = MockNovelData.instance;
    final metadata = data.addFromPath('/mock/float-escape.txt');
    data.contents[metadata.filePath] = NovelContent(
      novelId: metadata.id,
      chapters: [
        NovelChapter(
          id: '${metadata.id}-1',
          title: '第 1 章',
          index: BigInt.zero,
          content: '验证悬浮窗 Esc 事件链的正文。',
        ),
      ],
    );
    var hideAll = false;
    var hiddenCurrent = false;
    addTearDown(() async {
      Get.reset();
      await MockMode.setRuntimeEnabled(false);
    });

    await pumpAppPage(
      tester,
      NovelReaderPage(
        novel: metadata,
        floatingWindow: true,
        onCloseFloatingWindow: () => hiddenCurrent = true,
        onEscapeFloatingWindow: () => hideAll = true,
      ),
      size: const Size(480, 720),
      designSize: const Size(480, 720),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    expect(hideAll, isTrue);
    expect(hiddenCurrent, isFalse);
    expect(find.byType(NovelReaderPage), findsOneWidget);
    await unmountPage(tester);
  });

  testWidgets('本机桌面统一翻页：按钮/键盘/进度条与章节边界', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await MockMode.setRuntimeEnabled(true);
    Get.reset();
    registerPageServices();
    final data = MockNovelData.instance;
    final metadata = data.addFromPath('/mock/desktop-reader.txt');
    data.contents[metadata.filePath] = NovelContent(
      novelId: metadata.id,
      chapters: List.generate(2, (index) {
        final number = index + 1;
        return NovelChapter(
          id: '${metadata.id}-$number',
          title: '第 $number 章',
          index: BigInt.from(index),
          content: List.generate(
            160,
            (line) => '第 $number 章第 $line 行，桌面阅读回归正文。',
          ).join('\n'),
        );
      }),
    );
    final library = _StubNovelLibraryViewModel()..novels.assignAll([metadata]);
    Get.put<NovelLibraryViewModel>(library);
    addTearDown(() async {
      Get.reset();
      await MockMode.setRuntimeEnabled(false);
    });

    await pumpAppPage(
      tester,
      NovelReaderPage(novel: metadata),
      size: const Size(1440, 900),
      designSize: const Size(1440, 900),
    );
    await tester.pumpAndSettle();
    final readerVm = Get.find<NovelReaderViewModel>(tag: metadata.id);
    expect(readerVm.errorMessage.value, isEmpty);
    // 桌面端不再使用自然滚动，和移动端共享同一套分页
    expect(
      find.byKey(const ValueKey<String>('local-reader-pages')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('reader-progress')),
      findsOneWidget,
    );
    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    expect(content.pageCount, greaterThan(1));
    expect(find.text('1/${content.pageCount}'), findsOneWidget);

    // 按钮翻页与页码指示
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(content.currentPage, 1);
    expect(find.text('2/${content.pageCount}'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(const ValueKey<String>('reader-progress')),
          )
          .value,
      greaterThan(0),
    );
    await tester.tap(find.byTooltip('上一页'));
    await tester.pumpAndSettle();
    expect(content.currentPage, 0);

    // 键盘：Home/End 跳章首/章末，PageUp/PageDown 翻页
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(content.currentPage, content.pageCount - 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(content.currentPage, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(content.currentPage, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await tester.pumpAndSettle();
    expect(content.currentPage, 0);

    // 章末继续翻页跨章，章首回翻回到上一章末页
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(readerVm.currentChapterIndex.value, 1);
    await tester.tap(find.byTooltip('上一页'));
    await tester.pumpAndSettle();
    expect(readerVm.currentChapterIndex.value, 0);
    expect(content.currentPage, content.pageCount - 1);

    // 快捷键调字号
    final fontSize = readerVm.fontSize.value;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(readerVm.fontSize.value, fontSize + 2);
    await unmountPage(tester);
  });

  testWidgets('移动端本机阅读器顶栏可打开书签与批注面板', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await MockMode.setRuntimeEnabled(true);
    Get.reset();
    registerPageServices();
    final data = MockNovelData.instance;
    final metadata = data.addFromPath('/mock/mobile-annotation-entry.txt');
    data.contents[metadata.filePath] = NovelContent(
      novelId: metadata.id,
      chapters: [
        NovelChapter(
          id: '${metadata.id}-1',
          title: '第一章',
          index: BigInt.zero,
          content: '移动端书签与批注入口测试正文。',
        ),
      ],
    );
    final library = _StubNovelLibraryViewModel()..novels.assignAll([metadata]);
    Get.put<NovelLibraryViewModel>(library);
    addTearDown(() async {
      Get.reset();
      await MockMode.setRuntimeEnabled(false);
    });

    await pumpAppPage(
      tester,
      NovelReaderPage(novel: metadata),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('更多'), findsOneWidget);
    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('书签与批注'));
    await tester.pumpAndSettle();
    expect(find.byType(ReaderAnnotationPanel), findsOneWidget);
    await unmountPage(tester);
  });

  testWidgets('本机移动端左右点击翻页且末页可跨章往返', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await MockMode.setRuntimeEnabled(true);
    Get.reset();
    registerPageServices();
    final data = MockNovelData.instance;
    final metadata = data.addFromPath('/mock/mobile-page-arrows.txt');
    data.contents[metadata.filePath] = NovelContent(
      novelId: metadata.id,
      chapters: List.generate(2, (index) {
        return NovelChapter(
          id: '${metadata.id}-$index',
          title: '第 ${index + 1} 章',
          index: BigInt.from(index),
          content: List.generate(
            100,
            (line) => '第 ${index + 1} 章第 $line 行，移动端翻页回归正文。',
          ).join('\n'),
        );
      }),
    );
    Get.put<NovelLibraryViewModel>(
      _StubNovelLibraryViewModel()..novels.assignAll([metadata]),
    );
    addTearDown(() async {
      Get.reset();
      await MockMode.setRuntimeEnabled(false);
    });
    await pumpAppPage(
      tester,
      NovelReaderPage(novel: metadata),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    final readerVm = Get.find<NovelReaderViewModel>(tag: metadata.id);
    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    expect(content.pageCount, greaterThan(1));
    expect(find.byTooltip('上一页'), findsNothing);
    expect(find.byTooltip('下一页'), findsNothing);
    final rect = tester.getRect(find.byType(ReaderContent));
    Future<void> tapPage({required bool next}) async {
      final x = next
          ? rect.left + rect.width * 0.9
          : rect.left + rect.width * 0.1;
      await tester.tapAt(Offset(x, rect.center.dy));
      await tester.pumpAndSettle();
    }

    await tapPage(next: true);
    expect(content.currentPage, 1);
    await tapPage(next: false);
    expect(content.currentPage, 0);

    for (var i = 0; i < content.pageCount; i++) {
      await tapPage(next: true);
    }
    expect(readerVm.currentChapterIndex.value, 1);
    await tapPage(next: false);
    expect(readerVm.currentChapterIndex.value, 0);
    expect(content.currentPage, content.pageCount - 1);
    await unmountPage(tester);
  });

  testWidgets('移动端标题切换侧栏展开状态且真正推到屏内', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await MockMode.setRuntimeEnabled(true);
    Get.reset();
    registerPageServices();
    // 侧栏的渲染分支看 provider.isMobile：真实窄窗由 setWidth 同步，这里手动对齐一次
    getIt<DesktopScreenProvider>().setWidth(390);
    final data = MockNovelData.instance;
    final metadata = data.addFromPath('/mock/mobile-sidebar-toggle.txt');
    data.contents[metadata.filePath] = NovelContent(
      novelId: metadata.id,
      chapters: [
        NovelChapter(
          id: '${metadata.id}-1',
          title: '第一章',
          index: BigInt.zero,
          content: '移动端标题切换侧栏回归正文。',
        ),
      ],
    );
    Get.put<NovelLibraryViewModel>(
      _StubNovelLibraryViewModel()..novels.assignAll([metadata]),
    );
    final sidebar = Get.put(SidebarController());
    sidebar.initMobileMode();
    addTearDown(() async {
      Get.reset();
      await MockMode.setRuntimeEnabled(false);
    });

    await pumpAppPage(
      tester,
      NovelReaderPage(novel: metadata),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    expect(sidebar.isExpanded.value, isFalse);
    AnimatedPositioned drawer() =>
        tester.widget<AnimatedPositioned>(find.byType(AnimatedPositioned));
    expect(drawer().left, lessThan(0), reason: '收起时侧栏应停在屏幕左侧外');

    // 点标题（不是返回/更多按钮）就该展开侧栏
    await tester.tap(find.text(metadata.title));
    await tester.pumpAndSettle();
    expect(sidebar.isExpanded.value, isTrue);
    expect(drawer().left, 0, reason: '展开状态必须真的把侧栏推到屏内');

    // 点遮罩收起，展开态同步回落
    await tester.tapAt(const Offset(350, 420));
    await tester.pumpAndSettle();
    expect(sidebar.isExpanded.value, isFalse);
    expect(drawer().left, lessThan(0));

    await unmountPage(tester);
  });

  testWidgets('本机阅读期间保持唤醒，退出后释放', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await MockMode.setRuntimeEnabled(true);
    Get.reset();
    registerPageServices();
    final states = <bool>[];
    debugSharedScreenWakeLock = ScreenWakeLock(
      setEnabled: (enabled) async => states.add(enabled),
    );
    addTearDown(() async {
      debugSharedScreenWakeLock = ScreenWakeLock();
      Get.reset();
      await MockMode.setRuntimeEnabled(false);
    });
    final data = MockNovelData.instance;
    final metadata = data.addFromPath('/mock/wake-lock-reader.txt');
    data.contents[metadata.filePath] = NovelContent(
      novelId: metadata.id,
      chapters: [
        NovelChapter(
          id: '${metadata.id}-1',
          title: '第一章',
          index: BigInt.zero,
          content: '屏幕常亮测试正文。',
        ),
      ],
    );
    Get.put<NovelLibraryViewModel>(
      _StubNovelLibraryViewModel()..novels.assignAll([metadata]),
    );

    await pumpAppPage(
      tester,
      NovelReaderPage(novel: metadata),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    expect(states, [true]);

    await unmountPage(tester);
    expect(states, [true, false]);
  });

  testWidgets('本机阅读路由打开与返回都有淡入缩放过渡', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await MockMode.setRuntimeEnabled(true);
    Get.reset();
    registerPageServices();
    final data = MockNovelData.instance;
    final metadata = data.addFromPath('/mock/route-transition.txt');
    data.contents[metadata.filePath] = NovelContent(
      novelId: metadata.id,
      chapters: [
        NovelChapter(
          id: '${metadata.id}-1',
          title: '第一章',
          index: BigInt.zero,
          content: '本机路由过渡测试正文。',
        ),
      ],
    );
    final library = _StubNovelLibraryViewModel()..novels.assignAll([metadata]);
    Get.put<NovelLibraryViewModel>(library);
    addTearDown(() async {
      Get.reset();
      await MockMode.setRuntimeEnabled(false);
    });

    final route = NovelReaderRoute($extra: metadata);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('书库首页')),
        ),
        GoRoute(
          path: route.location,
          pageBuilder: (context, state) => route.buildPage(context, state),
        ),
      ],
    );
    addTearDown(router.dispose);
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(1440, 900),
        builder: (context, _) => MaterialApp.router(
          theme: AppTheme.lightTheme,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('书库首页'), findsOneWidget);

    unawaited(router.push<void>(route.location));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final reader = find.byType(NovelReaderPage);
    expect(reader, findsOneWidget);
    final enterFade = tester.widget<FadeTransition>(
      find.ancestor(of: reader, matching: find.byType(FadeTransition)).first,
    );
    expect(enterFade.opacity.value, greaterThan(0));
    expect(enterFade.opacity.value, lessThan(1));
    await tester.pumpAndSettle();

    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final exitFade = tester.widget<FadeTransition>(
      find.ancestor(of: reader, matching: find.byType(FadeTransition)).first,
    );
    expect(exitFade.opacity.value, greaterThan(0));
    expect(exitFade.opacity.value, lessThan(1));
    await tester.pumpAndSettle();
    expect(find.text('书库首页'), findsOneWidget);
    await unmountPage(tester);
  });

  testWidgets('移动端显式纸张背景使用对应的可读前景色', (tester) async {
    vm.chapters.assignAll([chapter(0)]);
    vm.currentContent.value = '石墨纸上的移动端正文。';
    await pumpAppPage(
      tester,
      Scaffold(
        body: ReaderContent(
          controller: vm,
          backgroundColor: AppReaderPaper.graphite,
        ),
      ),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
      dark: true,
    );
    await tester.pumpAndSettle();

    final text = find.byType(SelectableText).first;
    final foreground = tester.widget<SelectableText>(text).style!.color!;
    _expectReadableContrast(foreground, AppReaderPaper.graphite);
    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('未指定纸张背景时移动端正文继续使用主题文字色', (tester) async {
    vm.chapters.assignAll([chapter(0)]);
    vm.currentContent.value = '移动端主题色回归。';
    await pumpAppPage(
      tester,
      Scaffold(body: ReaderContent(controller: vm)),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
      dark: true,
    );
    await tester.pumpAndSettle();

    final text = find.byType(SelectableText).first;
    expect(
      tester.widget<SelectableText>(text).style!.color,
      AppSemantic.of(tester.element(text)).textPrimary,
    );
    await unmountPage(tester);
    vm.onClose();
  });

  group('cacheHtml / getCachedHtml', () {
    test('写入即读回，重复写入同 key 覆盖', () {
      vm.cacheHtml(0, '<p>A</p>');
      expect(vm.getCachedHtml(0), '<p>A</p>');
      vm.cacheHtml(0, '<p>B</p>');
      expect(vm.getCachedHtml(0), '<p>B</p>');
      expect(vm.getCachedHtml(9), isNull);
    });

    test('超过 3 个条目时按 key 数值保留最大 3 个（逐出最小 key）', () {
      // 注意：实现的"保留最近 3 章"以 key 排序为准而非插入序，
      // 该用例锁定这一确定性行为。
      vm.cacheHtml(1, 'a');
      vm.cacheHtml(2, 'b');
      vm.cacheHtml(3, 'c');
      vm.cacheHtml(4, 'd'); // 触发逐出：keys [1,2,3,4] → 删 1
      expect(vm.getCachedHtml(1), isNull);
      expect(vm.getCachedHtml(4), 'd');
      vm.cacheHtml(10, 'e'); // keys [2,3,4,10] → 删 2
      expect(vm.getCachedHtml(2), isNull);
      expect(vm.getCachedHtml(10), 'e');
      expect(vm.getCachedHtml(3), 'c');
      expect(vm.getCachedHtml(4), 'd');
    });
  });

  // ── 搜索导航状态演化 ───────────────────────────────────────────────────────

  group('搜索结果导航', () {
    setUp(() {
      vm.chapters.assignAll([chapter(0), chapter(1), chapter(2)]);
    });

    test('空结果集时 next/previous 为无操作', () {
      final before = vm.searchScrollTrigger.value;
      vm.nextSearchResult();
      vm.previousSearchResult();
      expect(vm.searchScrollTrigger.value, before);
      expect(vm.selectedSearchIndex.value, -1);
    });

    test('同章节内 next/previous 环形推进并触发滚动信号', () {
      vm.searchMatches.assignAll([
        matchAt(0),
        matchAt(0, position: 5),
        matchAt(0, position: 9),
      ]);
      vm.selectedSearchIndex.value = 0;
      final trigger0 = vm.searchScrollTrigger.value;

      vm.nextSearchResult();
      expect(vm.selectedSearchIndex.value, 1);
      expect(vm.searchScrollTrigger.value, trigger0 + 1);
      vm.nextSearchResult();
      vm.nextSearchResult(); // 环形回到 0
      expect(vm.selectedSearchIndex.value, 0);
      expect(vm.currentChapterIndex.value, 0); // 未跨章

      vm.previousSearchResult(); // 0 → 环形到 2
      expect(vm.selectedSearchIndex.value, 2);
      expect(vm.searchScrollTrigger.value, trigger0 + 4);
    });

    test('跨章结果：当前章索引同步切换，FFI 失败被兜住', () async {
      vm.searchMatches.assignAll([matchAt(0), matchAt(2)]);
      vm.selectedSearchIndex.value = 0;
      vm.nextSearchResult(); // 跳到第 2 章
      expect(vm.selectedSearchIndex.value, 1);
      expect(vm.currentChapterIndex.value, 2); // goToChapter 同步部分生效
      await settle();
      expect(vm.isLoading.value, isFalse);
    });

    test('相同片段的第二个结果按 position 定位而不是按文本匹配', () async {
      vm.searchMatches.assignAll([
        matchAt(0, position: 2),
        matchAt(0, position: 8),
      ]);
      await vm.selectReaderSearchResult(
        const ReaderSearchResult(
          chapterIndex: 0,
          chapterTitle: '第0章',
          snippet: '命中片段',
          position: 8,
          resultIndex: 1,
        ),
      );
      expect(vm.selectedSearchIndex.value, 1);
      expect(vm.searchScrollTrigger.value, 1);
    });

    test('lastSearchQuery 记录：直接赋值语义（搜索执行本身依赖 FFI，不在此覆盖）', () {
      vm.lastSearchQuery.value = '关键词';
      expect(vm.lastSearchQuery.value, '关键词');
    });

    test('clearSearch 清空结果与选中态', () {
      vm.searchMatches.assignAll([matchAt(0), matchAt(1)]);
      vm.selectedSearchIndex.value = 1;
      vm.clearSearch();
      expect(vm.searchMatches, isEmpty);
      expect(vm.selectedSearchIndex.value, -1);
    });

    test('openSearchResultsList 无匹配时空转，有匹配但无页面上下文时安全返回', () {
      vm.openSearchResultsList(); // matches 为空 → 早退
      vm.searchMatches.assignAll([matchAt(0)]);
      vm.openSearchResultsList(); // _pageContext 为 null → 弹对话框逻辑早退，不崩
    });
  });

  // ── 字号 / 行距 / 侧栏开关 ─────────────────────────────────────────────────

  group('阅读偏好', () {
    test('字号上下界：40 封顶、10 封底，步进 2', () {
      for (var i = 0; i < 12; i++) {
        vm.increaseFontSize();
      }
      expect(vm.fontSize.value, 40);
      vm.decreaseFontSize();
      expect(vm.fontSize.value, 38);
      for (var i = 0; i < 20; i++) {
        vm.decreaseFontSize();
      }
      expect(vm.fontSize.value, 10);
    });

    test('setLineHeight 夹在 0.7~3.75', () {
      vm.setLineHeight(0.5);
      expect(vm.lineHeight.value, 0.7);
      vm.setLineHeight(9);
      expect(vm.lineHeight.value, 3.75);
      vm.setLineHeight(1.9);
      expect(vm.lineHeight.value, 1.9);
    });

    test('toggleChapterList 翻转显隐', () {
      final before = vm.showChapterList.value;
      vm.toggleChapterList();
      expect(vm.showChapterList.value, isNot(before));
    });

    test('toggleAutoTranslate 仅翻转开关：模型未配置时不启动翻译', () {
      vm.toggleAutoTranslate();
      expect(vm.isAutoTranslateEnabled.value, isTrue);
      expect(vm.isTranslating.value, isFalse); // translationModel 为 null → 不触发
      vm.toggleAutoTranslate();
      expect(vm.isAutoTranslateEnabled.value, isFalse);
    });
  });

  // ── 章节标题分批翻译与取消 ────────────────────────────────────────────────

  group('章节标题翻译（分批 + 取消）', () {
    late _StubOllamaService ollama;

    setUp(() async {
      await getIt.reset();
      ollama = _StubOllamaService();
      getIt.registerSingleton<OllamaService>(ollama);
    });

    tearDown(() async {
      await getIt.reset();
    });

    test('分批翻译全部标题并缓存复用，关闭自动翻译恢复原标题', () async {
      vm.chapters.assignAll([
        for (var i = 0; i < NovelReaderViewModel.chapterTitleBatchSize * 2 + 1; i++)
          chapter(i),
      ]);
      vm.isAutoTranslateEnabled.value = true;
      vm.translationModel.value = 'test-model';

      await vm.translateChapterTitles();

      expect(ollama.calls.length, 17);
      expect(
        vm.chapters.every((item) => item.title.startsWith('译文:')),
        isTrue,
      );
      // 二次调用命中缓存，不再请求模型
      await vm.translateChapterTitles();
      expect(ollama.calls.length, 17);

      vm.toggleAutoTranslate();
      expect(vm.isAutoTranslateEnabled.value, isFalse);
      expect(vm.chapters.map((item) => item.title).toList(), [
        for (var i = 0; i < 17; i++) '第$i章',
      ]);
    });

    test('关闭自动翻译时取消后续批次，不应用已取消批次的译文', () async {
      vm.chapters.assignAll([
        for (var i = 0; i < NovelReaderViewModel.chapterTitleBatchSize + 4; i++)
          chapter(i),
      ]);
      vm.isAutoTranslateEnabled.value = true;
      vm.translationModel.value = 'test-model';
      ollama.onTranslate = (count, _) {
        if (count == NovelReaderViewModel.chapterTitleBatchSize) {
          vm.toggleAutoTranslate();
        }
      };

      await vm.translateChapterTitles();

      expect(ollama.calls.length, NovelReaderViewModel.chapterTitleBatchSize);
      expect(vm.chapters.every((item) => item.title.startsWith('第')), isTrue);
      expect(vm.chapters.every((item) => !item.title.startsWith('译文:')), isTrue);
    });
  });

  // ── 翻译管线（含 _cleanTranslationResult 清洗） ───────────────────────────

  group('章节翻译（OllamaService 桩驱动）', () {
    late _StubOllamaService ollama;

    setUp(() async {
      await getIt.reset();
      ollama = _StubOllamaService();
      getIt.registerSingleton<OllamaService>(ollama);
    });

    tearDown(() async {
      await getIt.reset();
    });

    test('未配置模型或章节为空时早退，不发起翻译', () async {
      vm.currentContent.value = '<p>有内容</p>';
      await vm.translateCurrentChapter(); // model null → 早退
      expect(ollama.calls, isEmpty);

      vm.translationModel.value = 'test-model';
      vm.currentContent.value = ''; // 内容为空 → 早退
      await vm.translateCurrentChapter();
      expect(ollama.calls, isEmpty);
      expect(vm.isTranslating.value, isFalse);
    });

    test('整章翻译：标签包装被清洗，原文标记写入翻译单元的父元素', () async {
      vm.translationModel.value = 'test-model';
      vm.currentContent.value =
          '<p>Hello there</p><p>Second part</p><p>Third</p>';
      ollama.responses
        ..['Hello there'] = '<target>你好，世界</target>\n'
        ..['Second part'] =
            '<result>  第二话  </result>' // 包装+内部空白都被剥掉
        ..['Third'] = 'keep <target>x</target> tail'; // 非整体包装（未锚定）→ 原样保留

      await vm.translateCurrentChapter();

      expect(vm.isTranslating.value, isFalse);
      expect(vm.translationTotal.value, 3);
      expect(vm.translationProgress.value, 3);
      expect(vm.failedTranslations, isEmpty);
      expect(vm.currentContent.value, contains('你好，世界'));
      expect(vm.currentContent.value, contains('第二话'));
      // 未清洗掉的包装作为纯文本写回，序列化时被 HTML 转义
      expect(
        vm.currentContent.value,
        contains('keep &lt;target&gt;x&lt;/target&gt; tail'),
      );
      // 清洗结果不应残留有效包装标签
      expect(vm.currentContent.value, isNot(contains('<target>你好')));
      expect(vm.currentContent.value, isNot(contains('<translation>')));
      expect(vm.currentContent.value, isNot(contains('<result>')));
      // 重试标记打在翻译单元的父元素上（<p> 本身就是单元时，宿主是 body），
      // 多次翻译会互相覆盖属性值 —— 这里只锁定"属性存在且带转义原文"
      expect(vm.currentContent.value, contains('data-original-text='));
      expect(vm.currentContent.value, contains('data-translated="true"'));
    });

    test('单段翻译失败：保留原文并记入 failedTranslations', () async {
      vm.translationModel.value = 'test-model';
      vm.currentContent.value = '<p>坏段落</p>';
      ollama.failOn.add('坏段落');

      await vm.translateCurrentChapter();

      expect(vm.failedTranslations, ['坏段落']);
      expect(vm.currentContent.value, contains('坏段落'));
      expect(vm.isTranslating.value, isFalse);
      // 进度自增在成功分支内：失败段落不计进度
      expect(vm.translationProgress.value, 0);
      expect(vm.translationTotal.value, 1);
    });

    test('重试段落：反转义入参并命中原标记，译文原位替换', () async {
      vm.translationModel.value = 'test-model';
      vm.currentContent.value = '<p>Retry me</p>';
      ollama.responses['Retry me'] = '<target>首次译文</target>';
      await vm.translateCurrentChapter();
      expect(vm.currentContent.value, contains('首次译文'));

      // 换响应后走 handleRetryFromHtml（入参是 HTML 属性里的转义形态）
      ollama.responses['Retry me'] = '<result>重译成功</result>';
      await vm.handleRetryFromHtml('Retry me');
      expect(vm.currentContent.value, contains('重译成功'));
      expect(vm.currentContent.value, isNot(contains('首次译文')));
      expect(vm.currentContent.value, isNot(contains('<result>')));
      expect(ollama.calls.where((t) => t == 'Retry me').length, 2); // 首轮 + 重试
    });

    test('重试守卫：未翻译过（无原文快照）时不发请求', () async {
      vm.translationModel.value = 'test-model';
      await vm.retryTranslateParagraph('无快照');
      expect(ollama.calls, isEmpty);
    });

    test('retryAllFailedTranslations：失败段落从未被打标，批量重试清列表但换不回译文', () async {
      vm.translationModel.value = 'test-model';
      vm.currentContent.value = '<p>x</p>';
      ollama.failOn.add('x');
      await vm.translateCurrentChapter();
      expect(vm.failedTranslations, ['x']);

      // 失败发生在打标之前，文档里没有 data-original-text 可寻，
      // 重试调用翻译成功后仍会"找不到指定段落"，但列表被无条件清空 —— 锁定现有语义
      ollama.failOn.clear();
      ollama.responses['x'] = '<target>修好了</target>';
      await vm.retryAllFailedTranslations();
      expect(vm.failedTranslations, isEmpty);
      expect(vm.currentContent.value, isNot(contains('修好了')));
      expect(ollama.calls.where((t) => t == 'x').length, 2); // 首轮 + 批量重试各一次
    });
  });

  testWidgets('本地移动端分页正文触控横拖跟手并吸附到下一页', (tester) async {
    final vm = NovelReaderViewModel(book(id: 'local-paged'))
      ..chapters.addAll([
        NovelChapter(id: 'chapter-0', title: '第一章', index: BigInt.zero),
      ])
      ..currentContent.value =
          'Hello world!\n${List.filled(80, '分页正文内容足够长。').join()}';
    await pumpAppPage(
      tester,
      Scaffold(body: ReaderContent(controller: vm, paginated: true)),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpAndSettle();
    // 单元测试遗留的 post-frame 提示会落入全局居中浮层，先关闭以免挡住正文手势。
    while (find.byTooltip('关闭提示').evaluate().isNotEmpty) {
      await tester.tap(find.byTooltip('关闭提示').first);
      await tester.pumpAndSettle();
    }
    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    final pageView = tester.widget<PageView>(
      find.byKey(const ValueKey<String>('local-reader-pages')),
    );
    expect(content.pageCount, greaterThan(1));

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(ReaderContent)),
    );
    await gesture.moveBy(const Offset(-130, 0));
    await tester.pumpAndSettle();
    final curlEffect = tester.state<ReaderCurlEffectState>(
      find.byType(ReaderCurlEffect),
    );
    expect(curlEffect.isActive, isTrue);
    expect(curlEffect.progress, greaterThan(0.0));
    expect(pageView.controller!.page, 0.0);
    await gesture.moveBy(const Offset(-130, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(content.currentPage, 1);
    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('桌面分页不启用仿真，行宽随窗口铺开且滚轮一次只翻一页', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final vm = NovelReaderViewModel(book(id: 'local-desktop-wheel'))
      ..chapters.addAll([
        NovelChapter(id: 'chapter-0', title: '第一章', index: BigInt.zero),
        NovelChapter(id: 'chapter-1', title: '第二章', index: BigInt.one),
      ])
      ..currentContent.value =
          'Hello world!\n'
          '${List.filled(600, '桌面滚轮要能像电子书一样一页一页翻过去。').join()}';
    await pumpAppPage(
      tester,
      Scaffold(body: ReaderContent(controller: vm, paginated: true)),
      size: const Size(1440, 900),
      designSize: const Size(1440, 900),
    );
    await tester.pumpAndSettle();
    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    expect(content.pageCount, greaterThan(2));
    expect(content.currentPage, 0);
    expect(
      tester
          .widget<ReaderCurlPageView>(find.byType(ReaderCurlPageView))
          .enabled,
      isFalse,
    );

    // 宽窗口走双栏：单栏宽度应明显小于整块正文区，而不是被 820 卡死
    final areaWidth = tester.getSize(find.byType(ReaderContent)).width;
    final textWidth = tester.getSize(find.byType(EditableText).first).width;
    expect(textWidth, greaterThan(areaWidth * 0.35));
    expect(textWidth, lessThan(areaWidth * 0.6));
    expect(
      tester.getTopLeft(find.byType(EditableText).first).dx,
      greaterThan(0),
    );

    Future<void> wheel(double dy, int atMs) async {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          device: 1,
          timeStamp: Duration(milliseconds: atMs),
          position: tester.getCenter(find.byType(ReaderContent)),
          scrollDelta: Offset(0, dy),
        ),
      );
      await tester.pumpAndSettle();
    }

    // 一次滚轮动作 = 一页，紧随其后的惯性滚动不得连翻
    await wheel(240, 100);
    expect(content.currentPage, 1);
    await wheel(400, 150);
    expect(content.currentPage, 1);
    // 冷却结束后继续滚动再翻一页
    await wheel(240, 700);
    expect(content.currentPage, 2);
    // 反向滚动回到上一页
    await wheel(-240, 1400);
    expect(content.currentPage, 1);

    // Ctrl+滚轮调字号而不是翻页
    final fontSize = vm.fontSize.value;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await wheel(-240, 2000);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(vm.fontSize.value, fontSize + 2);
    expect(content.currentPage, 1);
    await unmountPage(tester);
    vm.onClose();
  });

  testWidgets('锁定帧阶段同步阅读进度延后到帧结束，不触发 Obx 重建异常', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await MockMode.setRuntimeEnabled(true);
    Get.reset();
    registerPageServices();
    addTearDown(() async {
      Get.reset();
      await MockMode.setRuntimeEnabled(false);
    });
    final library = _StubNovelLibraryViewModel()
      ..novels.assignAll([book(id: 'sync-locked')]);
    Get.put<NovelLibraryViewModel>(library);
    final hostKey = GlobalKey<_LockedSyncHostState>();

    await tester.pumpWidget(
      MaterialApp(
        home: _LockedSyncHost(
          key: hostKey,
          onBuild: () => syncNovelReadingProgress('sync-locked', 0.75),
          child: Obx(
            () => Text(
              'progress:${library.novels.first.progress}',
              key: const ValueKey('locked-sync-probe'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('progress:0.0'), findsOneWidget);

    hostKey.currentState!.trigger();
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(find.text('progress:0.75'), findsOneWidget);
  });

  testWidgets('仿真翻页左右边缘横滑翻页且不会退出阅读器', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await MockMode.setRuntimeEnabled(true);
    Get.reset();
    registerPageServices();
    final data = MockNovelData.instance;
    final metadata = data.addFromPath('/mock/curl-edge.txt');
    data.contents[metadata.filePath] = NovelContent(
      novelId: metadata.id,
      chapters: [
        NovelChapter(
          id: '${metadata.id}-1',
          title: '第 1 章',
          index: BigInt.zero,
          content: List.generate(
            120,
            (i) => '第 $i 行，仿真翻页的边缘滑动应当翻页而不是退出阅读器。',
          ).join('\n'),
        ),
        NovelChapter(
          id: '${metadata.id}-2',
          title: '第 2 章',
          index: BigInt.one,
          content: '第二章正文。',
        ),
      ],
    );
    final library = _StubNovelLibraryViewModel()
      ..novels.assignAll([metadata]);
    Get.put<NovelLibraryViewModel>(library);
    addTearDown(() async {
      debugDefaultTargetPlatformOverride = null;
      Get.reset();
      await MockMode.setRuntimeEnabled(false);
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    await pumpAppPage(
      tester,
      _ReaderRouteHost(novel: metadata),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.tap(find.byKey(const ValueKey('open-reader-route')));
    await tester.pumpAndSettle();
    expect(find.byType(NovelReaderPage), findsOneWidget);

    final content = tester.state<ReaderContentState>(
      find.byType(ReaderContent),
    );
    expect(content.pageCount, greaterThan(2));
    expect(content.currentPage, 0);

    // 右边缘 28px 内向左滑：下一页，不返回详情页
    final forward = await tester.startGesture(const Offset(382, 420));
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 10; i++) {
      await forward.moveBy(const Offset(-18, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await forward.up();
    await tester.pumpAndSettle();
    expect(find.byType(NovelReaderPage), findsOneWidget);
    expect(content.currentPage, 1);

    // 左边缘向右滑：上一页，同样不退出
    final backward = await tester.startGesture(const Offset(8, 420));
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 10; i++) {
      await backward.moveBy(const Offset(18, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await backward.up();
    await tester.pumpAndSettle();
    expect(find.byType(NovelReaderPage), findsOneWidget);
    expect(content.currentPage, 0);
    await unmountPage(tester);
  });
}
