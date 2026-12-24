// Markdown 文档库：真 macOS App × 真 slime_node × 真实点击/输入。
//
// 这个文件覆盖：
//   启动真实 main() → 注册并选择测试节点 → /markdown → 两级文件夹 →
//   在二级文件夹新建文档 → 中英文/Markdown 多行输入 → 粗体工具栏 →
//   显式保存 → 渲染/源码往返与滚动 → service 注入最小 PNG（仅替代原生
//   文件选择器）→ 保存、返回列表、真实点击重新打开 → 渲染附件 →
//   剪贴板按钮不崩溃 → 节点 HTTP 回查树、标题、正文和图片。
//
// 数据隔离（缺一不可）：
//   HOME、CFFIXED_USER_HOME 必须位于 SLIME_E2E_HOME 内，三者共同指向一次性
//   沙箱；SharedPreferences 另外使用内存 mock，避免测试节点写进真实偏好。
//   CFFIXED_USER_HOME 是 macOS NSHomeDirectory/path_provider 的隔离开关，
//   只设置 HOME 不足以保护真实 Application Support。
//
// 运行前提：
//   1. 先编译节点：cd rust && cargo build --bin slime_node && cd ..
//      （夹具默认读取 rust/target/debug/slime_node，也可用
//      SLIME_E2E_NODE_BIN 指定其他二进制。）
//   2. 使用与 .dart_tool/version 匹配的 Flutter SDK。
//   3. 先创建空沙箱，并显式设置三个隔离变量。
//
// 可直接运行的命令：
//   mkdir -p /tmp/sw_markdown_e2e_home
//   HOME=/tmp/sw_markdown_e2e_home \
//   CFFIXED_USER_HOME=/tmp/sw_markdown_e2e_home \
//   SLIME_E2E_HOME=/tmp/sw_markdown_e2e_home \
//   flutter test integration_test/markdown_library_real_test.dart -d macos --no-pub
//
// 如果 native 构建提示 rustup 未安装，参考 integration_test/real_app_node_test.dart
// 文件头，把 CARGO_HOME/RUSTUP_HOME 指向本机实际的 Rust 安装目录。
//
// 验证边界：
//   · 原生 NSOpenPanel 文件选择器无法在这个测试里稳定自动化。这里直接调用
//     MarkdownLibraryService.uploadImage 上传最小合法 PNG，只替代“选中磁盘
//     文件”这一步；上传、节点存储、正文引用和重新打开后的 UI 渲染都是真实的。
//     这不是原生文件选择器自动化。
//   · 不伪造、不清空系统剪贴板。点击“读取剪贴板图片”后只验证页面仍可操作、
//     可能出现的提示不会破坏编辑器；该步骤放在精确正文与节点断言之后，避免
//     剪贴板若本来有图、异步插入新内容而影响前面的保存等待。
//   · 截图只调用 IntegrationTestWidgetsFlutterBinding.takeScreenshot 并打印
//     名称/结果，不断言截图在宿主机上的保存路径；原生通道不支持时记录失败，
//     不因此让核心数据用例失败。

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/services/markdown_library_service.dart';
import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/main.dart' as app;
import 'package:slime_works/pages/markdown/models/markdown_models.dart';
import 'package:slime_works/pages/markdown/markdown_document_screen.dart';
import 'package:slime_works/pages/markdown/widgets/markdown_image.dart';
import 'package:super_editor/super_editor_test.dart';

import 'helpers/real_app_node.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const dartDefineSandbox = String.fromEnvironment('SLIME_E2E_HOME');
  const dartDefineNodeUrl = String.fromEnvironment('SLIME_E2E_NODE_URL');
  final home = Platform.environment['HOME'] ?? '';
  final cffixed = Platform.environment['CFFIXED_USER_HOME'] ?? '';
  final sandbox = dartDefineSandbox.isNotEmpty
      ? dartDefineSandbox
      : (Platform.environment['SLIME_E2E_HOME'] ?? '');

  bool liesInsideSandbox(String path) {
    if (path.trim().isEmpty || !p.isAbsolute(path)) return false;
    final normalizedSandbox = p.canonicalize(sandbox);
    final normalizedPath = p.canonicalize(path);
    return p.equals(normalizedPath, normalizedSandbox) ||
        p.isWithin(normalizedSandbox, normalizedPath);
  }

  final normalizedSandbox = sandbox.isEmpty ? '' : p.canonicalize(sandbox);
  final currentUser =
      Platform.environment['USER'] ?? Platform.environment['LOGNAME'] ?? '';
  final probableRealHomes = <String>{
    if (currentUser.isNotEmpty) '/Users/$currentUser',
    if (currentUser.isNotEmpty) '/home/$currentUser',
    if (currentUser.isNotEmpty) '/Users/$currentUser/',
  }.map(p.canonicalize).toSet();

  final iosSimulatorIsolated =
      Platform.isIOS &&
      sandbox.isNotEmpty &&
      p.isAbsolute(sandbox) &&
      normalizedSandbox != p.separator &&
      !probableRealHomes.contains(normalizedSandbox);
  final isolated =
      iosSimulatorIsolated ||
      (sandbox.isNotEmpty &&
          p.isAbsolute(sandbox) &&
          normalizedSandbox != p.separator &&
          !probableRealHomes.contains(normalizedSandbox) &&
          liesInsideSandbox(home) &&
          liesInsideSandbox(cffixed));

  if (!isolated) {
    test('Markdown 真 App × 真节点用例已跳过（未做同根数据隔离）', () {
      // ignore: avoid_print
      print('''
已跳过 Markdown 真实集成测试，避免读写真实文档库、Application Support 或节点配置。

当前环境：
  HOME              = ${home.isEmpty ? '<空>' : home}
  CFFIXED_USER_HOME = ${cffixed.isEmpty ? '<空>' : cffixed}
  SLIME_E2E_HOME    = ${sandbox.isEmpty ? '<空>' : sandbox}

请让 HOME 与 CFFIXED_USER_HOME 都位于 SLIME_E2E_HOME 内，并不要直接把
SLIME_E2E_HOME 设为文件系统根目录或当前用户的真实主目录。示例见文件头命令。
''');
    }, skip: '未设置 HOME/CFFIXED_USER_HOME/SLIME_E2E_HOME 同根隔离');
    return;
  }

  RealHeadlessNode? node;
  late final RealHeadlessNode remoteNode;
  final screenshotNames = <String>[];
  late final Widget Function(FlutterErrorDetails) originalErrorWidgetBuilder;

  void dumpNodeLog() {
    final current = node;
    if (current == null) return;
    final tail = current.callLog.length > 60
        ? current.callLog.sublist(current.callLog.length - 60)
        : current.callLog;
    // ignore: avoid_print
    print(
      '──── Markdown E2E 节点调用流水（最近 ${tail.length} 条）────\n'
      '$tail\n'
      '──── 节点进程日志（尾部）────\n${current.nodeLog}',
    );
  }

  setUpAll(() async {
    originalErrorWidgetBuilder = ErrorWidget.builder;
    // UserDefaults 不受 CFFIXED_USER_HOME 完整约束，必须显式 mock。
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // 仅清理本测试独占沙箱内的节点数据，保证重复运行从空文档库开始。
    // 不删除整个 HOME：模拟器可能在其中放置测试运行所需的缓存。
    if (dartDefineNodeUrl.isNotEmpty) {
      node = await RealHeadlessNode.connectExternal(baseUrl: dartDefineNodeUrl);
    } else {
      final nodeData = Directory(p.join(sandbox, 'node_data'));
      if (await nodeData.exists()) await nodeData.delete(recursive: true);
      node = await RealHeadlessNode.start(sandboxRoot: Directory(sandbox));
    }
    remoteNode = node!;
  });

  tearDownAll(() async {
    await node?.dispose();
  });

  testWidgets('Markdown 两级目录、正文三视图、图片与节点回查（真实 App/节点）', (tester) async {
    // 必须注册在 testWidgets 内部：Flutter 的 postTest 校验早于 tearDownAll。
    addTearDown(() {
      ErrorWidget.builder = originalErrorWidgetBuilder;
    });
    try {
      // main() 只能调用一次：RustLib.init/GetIt 注册均不可重入。
      // 不 await app.main()，它 runApp 后仍有真实 I/O；边泵帧边等界面。
      unawaited(app.main());
      await _waitUntilPumped(
        tester,
        () =>
            getIt.isRegistered<NodeSettingsService>() &&
            getIt<NodeSettingsService>().isInitialized &&
            AppRoutes.router != null,
        what: '真实 App 完成节点服务初始化并创建路由',
        timeoutMs: 90000,
      );
      await _waitUntilPumped(
        tester,
        () => find.byType(CollapsibleSidebar).evaluate().isNotEmpty,
        what: '应用外壳与侧栏渲染完成',
        timeoutMs: 90000,
      );

      final nodeSettings = getIt<NodeSettingsService>();
      await nodeSettings.addRemoteNode(
        name: 'Markdown E2E 节点',
        apiBaseUrl: remoteNode.baseUrl,
      );
      final endpoint = nodeSettings.remoteNodes.singleWhere(
        (item) => item.name == 'Markdown E2E 节点',
      );
      // 按任务约定，前置节点选择可以直接走 service；进入 /markdown 后的
      // 新建、输入、保存、视图切换、返回和重开全部使用真实 widget 手势。
      await nodeSettings.selectActiveNode(endpoint.id);
      expect(nodeSettings.activeNodeId.value, endpoint.id);
      expect(nodeSettings.isRemoteMode, isTrue);

      // 这里使用类型安全路由的深链入口；页面内操作不通过 ViewModel 代替。
      AppRoutes.router!.go('/markdown');
      final newFolderButton = find.byKey(const ValueKey('markdown-new-folder'));
      await _waitUntilPumped(
        tester,
        () => newFolderButton.evaluate().isNotEmpty,
        what: '/markdown 文档库与“新建文件夹”按钮出现',
        timeoutMs: 60000,
      );
      await _pumpReal(tester, 2);
      await _takeScreenshot(
        binding,
        tester,
        screenshotNames,
        'markdown_01_library',
      );

      final stamp = DateTime.now().millisecondsSinceEpoch;
      final rootFolderName = '一级夹$stamp';
      final childFolderName = '二级夹$stamp';
      final documentTitle = '集成文档$stamp';

      final rootFolder = await _createFolderViaUi(
        tester,
        remoteNode,
        name: rootFolderName,
      );
      await _openFolderViaUi(tester, rootFolder);

      final childFolder = await _createFolderViaUi(
        tester,
        remoteNode,
        name: childFolderName,
        expectedParentId: rootFolder.id,
      );
      await _openFolderViaUi(tester, childFolder);

      final documentId = await _createDocumentViaUi(
        tester,
        remoteNode,
        title: documentTitle,
        expectedFolderId: childFolder.id,
      );

      final editor = find.byKey(const ValueKey('markdown-editor'));
      await _waitUntilPumped(
        tester,
        () => editor.evaluate().isNotEmpty,
        what: '新建文档后进入编辑器',
        timeoutMs: 60000,
      );

      const chineseParagraph = '中文段落：SlimeWorks 文档库真实输入验证。';
      const englishParagraph =
          'English line: local-first notes with remote node persistence.';
      final initialContent = <String>[
        '# 集成测试标题',
        '',
        chineseParagraph,
        englishParagraph,
        '',
        '- [x] 真实点击新建两级文件夹',
        '- 中文、English 与 Markdown 多行正文',
        '> 引用：保存后必须能从节点重新读回。',
        '',
        '```dart',
        'void main() => print("markdown e2e");',
        '```',
        '',
      ].join('\n');

      await _switchModeViaUi(tester, '源码', 'markdown-source-view');
      final sourceField = find.descendant(
        of: find.byKey(const ValueKey('markdown-source-view')),
        matching: find.byType(TextField),
      );
      await tester.enterText(sourceField, initialContent);
      await _pumpReal(tester, 2);
      await _switchModeViaUi(tester, '编辑', 'markdown-editor');

      // 富文本已经由源码重建；真实 IME 输入验证排版状态下仍可继续编辑。
      await tester.placeCaretInParagraph(
        SuperEditorInspector.findDocument()!.last.id,
        0,
      );
      await tester.typeImeText('富文本继续输入。');
      await _pumpReal(tester, 2);
      final savedContent = _editorText(tester);

      await _saveViaUiAndWaitNodeContent(
        tester,
        remoteNode,
        documentId,
        savedContent,
      );
      await _takeScreenshot(
        binding,
        tester,
        screenshotNames,
        'markdown_02_edit',
      );

      // 渲染模式：真实点击 SegmentedButton，并检查 RichText 中的实际文字，
      // 而不是只检查某个 View key 存在。
      await _switchModeViaUi(tester, '渲染', 'markdown-render-view');
      await _takeScreenshot(
        binding,
        tester,
        screenshotNames,
        'markdown_03_render',
      );
      final renderText = _allRichText(tester);
      expect(
        _richTextContains(tester, chineseParagraph),
        isTrue,
        reason: '渲染视图应显示中文段落；实际文本：$renderText',
      );
      expect(
        _richTextContains(tester, englishParagraph),
        isTrue,
        reason: '渲染视图应显示英文段落',
      );
      expect(
        _richTextContains(tester, '集成测试标题'),
        isTrue,
        reason: '渲染视图应显示标题文本',
      );
      await _takeScreenshot(
        binding,
        tester,
        screenshotNames,
        'markdown_03_render',
      );

      // 真实拖动渲染滚动区，覆盖长正文滚动手势；随后切到源码视图。
      await tester.drag(
        find.byKey(const ValueKey('markdown-render-view')),
        const Offset(0, -180),
      );
      await _pumpReal(tester, 2);
      await _switchModeViaUi(tester, '源码', 'markdown-source-view');
      final sourceScroll = find.byKey(const ValueKey('markdown-source-view'));
      final sourceSelectable = find.descendant(
        of: sourceScroll,
        matching: find.byType(SelectableText),
      );
      expect(sourceSelectable, findsOneWidget);
      final sourceText =
          tester.widget<SelectableText>(sourceSelectable).data ?? '';
      expect(sourceText, savedContent, reason: '源码视图必须保留编辑后的完整 Markdown 原文');
      await _takeScreenshot(
        binding,
        tester,
        screenshotNames,
        'markdown_04_source',
      );

      await _switchModeViaUi(tester, '编辑', 'markdown-editor');

      // 仅替代原生文件选择器：直接经真实 GetIt service 上传最小 PNG。
      // 不调用 VM 的上传方法，而是把返回的 Markdown 引用通过真实输入放进
      // 编辑器，确保后续保存、重开和渲染仍走用户链路。
      final markdownService = getIt<MarkdownLibraryService>();
      final fixture = Platform.isIOS
          ? File(p.join(sandbox, 'small_e2e.png'))
          : File('/tmp/sw_markdown_v2_fixtures/large_random.png');
      if (Platform.isIOS) {
        await fixture.writeAsBytes(base64Decode(_minimalPngBase64));
      }
      final uploaded = await markdownService.uploadAttachmentFile(
        documentId: documentId,
        filePath: fixture.path,
        fileName: Platform.isIOS ? 'small_e2e.png' : 'large_random.png',
      );
      expect(uploaded.ref, isNotEmpty);
      expect(uploaded.markdown, contains(uploaded.ref));

      final imageContent = '$savedContent\n${uploaded.markdown}\n';
      await _switchModeViaUi(tester, '源码', 'markdown-source-view');
      final imageSourceField = find.descendant(
        of: find.byKey(const ValueKey('markdown-source-view')),
        matching: find.byType(TextField),
      );
      await tester.enterText(imageSourceField, imageContent);
      await _pumpReal(tester, 2);
      await _saveViaUiAndWaitNodeContent(
        tester,
        remoteNode,
        documentId,
        imageContent,
      );

      // 节点侧再分块下载一次，确认大文件不是仅客户端缓存里有图。
      final downloaded = await markdownService.downloadAttachmentFile(
        documentId: documentId,
        ref: uploaded.ref,
        destinationPath: p.join(sandbox, 'downloaded_large.png'),
      );
      expect(await downloaded.length(), await fixture.length());
      expect(
        await markdownService.attachmentSha256(downloaded.path),
        await markdownService.attachmentSha256(fixture.path),
      );

      // 返回文档库，再通过文档 tile 的真实点击重新进入同一篇文档。
      await tester.tap(find.byKey(const ValueKey('markdown-document-back')));
      await _waitUntilPumped(
        tester,
        () => find
            .byKey(const ValueKey('markdown-new-document'))
            .evaluate()
            .isNotEmpty,
        what: '保存并返回文档库',
        timeoutMs: 60000,
      );
      final documentTile = find.byKey(
        ValueKey('markdown-document-$documentId'),
      );
      await _waitUntilPumped(
        tester,
        () => documentTile.evaluate().isNotEmpty,
        what: '文档库出现刚保存的文档 tile',
        timeoutMs: 30000,
      );
      await tester.tap(documentTile);
      await _waitUntilPumped(
        tester,
        () {
          final reopenedEditor = find.byKey(const ValueKey('markdown-editor'));
          return reopenedEditor.evaluate().isNotEmpty &&
              _editorText(tester) == imageContent;
        },
        what: '从列表重新打开文档并载入完整正文',
        timeoutMs: 60000,
      );

      await _switchModeViaUi(tester, '渲染', 'markdown-render-view');
      final documentImage = find.byType(MarkdownDocumentImage);
      await _waitUntilPumped(
        tester,
        () => documentImage.evaluate().isNotEmpty,
        what: '渲染视图构建当前文档的附件图片',
        timeoutMs: 30000,
      );
      await _pumpReal(tester, 5, ms: 200);
      await _waitUntilPumped(
        tester,
        () {
          final rawImages = find
              .descendant(of: documentImage, matching: find.byType(RawImage))
              .evaluate();
          if (rawImages.isEmpty) return false;
          final raw = rawImages.first.widget as RawImage;
          return (raw.image?.width ?? 0) >= 360;
        },
        what: '节点图片完成真实解码（非仅出现加载占位）',
        timeoutMs: 30000,
      );
      expect(
        find.textContaining('图片无法加载'),
        findsNothing,
        reason: '重新打开后应通过节点加载附件，不得显示图片失败占位',
      );
      await tester.ensureVisible(documentImage.first);
      await _pumpReal(tester, 3, ms: 250);
      await _takeScreenshot(
        binding,
        tester,
        screenshotNames,
        'markdown_05_image_render',
      );

      // ── 节点最终回查：目录层级、标题、正文和所属文件夹 ────────────────
      final tree = await _readTreeFromNode(remoteNode);
      final reopenedRoot = tree.folders.firstWhere(
        (folder) => folder.id == rootFolder.id,
      );
      final reopenedChild = tree.folders.firstWhere(
        (folder) => folder.id == childFolder.id,
      );
      expect(reopenedRoot.name, rootFolderName);
      expect(reopenedRoot.parentId, isEmpty);
      expect(reopenedChild.name, childFolderName);
      expect(reopenedChild.parentId, rootFolder.id);

      final finalDocument = await _readDocumentFromNode(remoteNode, documentId);
      expect(finalDocument.document.displayTitle, documentTitle);
      expect(finalDocument.document.folderId, childFolder.id);
      expect(finalDocument.content, contains(chineseParagraph));
      expect(finalDocument.content, contains(englishParagraph));
      expect(finalDocument.content, contains('```dart'));
      expect(finalDocument.content, contains(uploaded.ref));
      expect(
        finalDocument.content,
        contains(savedContent),
        reason: '即使剪贴板按钮额外插入内容，原先保存的正文也不能丢失',
      );

      // ignore: avoid_print
      print(
        '[markdown-e2e] PASS documentId=$documentId '
        'rootFolder=${rootFolder.id} childFolder=${childFolder.id} '
        'imageRef=${uploaded.ref}',
      );
      // 不伪造系统剪贴板：节点断言完成后再真实点击按钮，只验证无崩溃/有提示。
      // 若系统剪贴板本来有图，可能真的上传并插入新正文；本用例随后结束，
      // 临时节点数据无需清理，也不再把这段不确定内容纳入精确正文断言。
      await _switchModeViaUi(tester, '编辑', 'markdown-editor');
      final pasteImage = find.byKey(const ValueKey('markdown-paste-image'));
      final pasteIconButton = find.descendant(
        of: pasteImage,
        matching: find.byType(IconButton),
      );
      await tester.ensureVisible(pasteImage);
      await tester.tap(pasteIconButton);
      await _pumpReal(tester, 2, ms: 250);
      await _waitUntilPumped(
        tester,
        () => tester.widget<IconButton>(pasteIconButton).onPressed != null,
        what: '剪贴板读取/上传结束，图片按钮恢复可点击',
        timeoutMs: 30000,
      );
      expect(
        find.byKey(const ValueKey('markdown-editor')),
        findsOneWidget,
        reason: '剪贴板读取无图、失败或成功上传都不应把编辑器弄崩溃',
      );
      final snackTexts = find
          .descendant(of: find.byType(SnackBar), matching: find.byType(Text))
          .evaluate()
          .map((element) => (element.widget as Text).data ?? '')
          .where((text) => text.isNotEmpty)
          .toList();
      // ignore: avoid_print
      print(
        '[markdown-e2e] 剪贴板按钮后的 SnackBar：$snackTexts；'
        '未伪造或清空系统剪贴板，也不将其结果计入正文断言。',
      );
      await _takeScreenshot(
        binding,
        tester,
        screenshotNames,
        'markdown_06_after_paste_button',
      );

      // ignore: avoid_print
      print('[markdown-e2e] 已请求截图：$screenshotNames');
      // 测试 App 拆除时根 Shell 可能重建 CupertinoTabBar；先主动卸载整棵
      // 业务树，避免与路由 dispose 竞争。仅影响测试收尾。
      runApp(const SizedBox.shrink());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    } catch (_) {
      try {
        final failureRoute =
            AppRoutes.router?.routeInformationProvider.value.uri;
        final failureTexts = _allRichText(tester);
        // ignore: avoid_print
        print('[markdown-e2e] 失败路由=$failureRoute\n$failureTexts');
        await _takeScreenshot(
          binding,
          tester,
          screenshotNames,
          'markdown_99_failure',
        );
      } catch (captureError) {
        // ignore: avoid_print
        print('[markdown-e2e] 失败现场截图不可用：$captureError');
      }
      dumpNodeLog();
      rethrow;
    }
  }, timeout: const Timeout(Duration(minutes: 12)));
}

// ─────────────────────────────────────────────────────────────────────────────
// 真实 UI 操作与节点回查辅助
// ─────────────────────────────────────────────────────────────────────────────

Future<MarkdownFolder> _createFolderViaUi(
  WidgetTester tester,
  RealHeadlessNode node, {
  required String name,
  String? expectedParentId,
}) async {
  await tester.tap(find.byKey(const ValueKey('markdown-new-folder')));
  final dialog = find.byType(AlertDialog);
  await _waitUntilPumped(
    tester,
    () => dialog.evaluate().isNotEmpty,
    what: '新建文件夹对话框',
  );
  await tester.enterText(
    find.descendant(of: dialog, matching: find.byType(AppTextField)),
    name,
  );
  await tester.tap(
    find.descendant(
      of: dialog,
      matching: find.widgetWithText(AnimatedButton, '创建'),
    ),
  );
  await _pumpReal(tester, 2);

  MarkdownFolder? created;
  await _waitUntilPumped(
    tester,
    () async {
      final tree = await _readTreeFromNode(node);
      for (final folder in tree.folders) {
        if (folder.name == name &&
            (expectedParentId == null || folder.parentId == expectedParentId)) {
          created = folder;
          return true;
        }
      }
      return false;
    },
    what:
        '节点出现文件夹 $name'
        '${expectedParentId == null ? '' : '（parent=$expectedParentId）'}',
    timeoutMs: 45000,
  );
  final folder = created!;
  await _waitUntilPumped(
    tester,
    () => find
        .byKey(ValueKey('markdown-folder-${folder.id}'))
        .evaluate()
        .isNotEmpty,
    what: '文档库画出文件夹 tile ${folder.id}',
  );
  return folder;
}

Future<void> _openFolderViaUi(
  WidgetTester tester,
  MarkdownFolder folder,
) async {
  final tile = find.byKey(ValueKey('markdown-folder-${folder.id}'));
  await tester.tap(tile);
  await _pumpReal(tester, 2);
}

Future<String> _createDocumentViaUi(
  WidgetTester tester,
  RealHeadlessNode node, {
  required String title,
  required String expectedFolderId,
}) async {
  await tester.tap(find.byKey(const ValueKey('markdown-new-document')));
  final dialog = find.byType(AlertDialog);
  await _waitUntilPumped(
    tester,
    () => dialog.evaluate().isNotEmpty,
    what: '新建 Markdown 文档对话框',
  );
  await tester.enterText(
    find.descendant(of: dialog, matching: find.byType(AppTextField)),
    title,
  );
  await tester.tap(
    find.descendant(
      of: dialog,
      matching: find.widgetWithText(AnimatedButton, '创建'),
    ),
  );
  await _pumpReal(tester, 2);

  MarkdownDocument? created;
  await _waitUntilPumped(
    tester,
    () async {
      final tree = await _readTreeFromNode(node);
      for (final document in tree.documents) {
        if (document.displayTitle == title &&
            document.folderId == expectedFolderId) {
          created = document;
          return true;
        }
      }
      return false;
    },
    what: '节点在二级文件夹中创建文档 $title',
    timeoutMs: 45000,
  );
  return created!.id;
}

Future<void> _switchModeViaUi(
  WidgetTester tester,
  String label,
  String targetKey,
) async {
  final button = find.byKey(const ValueKey('markdown-mode-button'));
  expect(button, findsOneWidget, reason: '右下角应有循环模式按钮');
  for (var attempt = 0; attempt < 3; attempt++) {
    // 按钮 label 是最后一个 Text；直接读取所有文本更稳妥。
    final currentLabels = tester
        .widgetList<Text>(
          find.descendant(of: button, matching: find.byType(Text)),
        )
        .map((text) => text.data)
        .toList();
    if (currentLabels.contains(label)) break;
    await tester.tap(button, warnIfMissed: true);
    await _pumpReal(tester, 2);
  }
  expect(
    tester
        .widgetList<Text>(
          find.descendant(of: button, matching: find.byType(Text)),
        )
        .map((text) => text.data),
    contains(label),
    reason: '循环按钮应切换到$label',
  );
  await _waitUntilPumped(
    tester,
    () => find.byKey(ValueKey(targetKey)).evaluate().isNotEmpty,
    what: '切换到$label视图（$targetKey）',
    timeoutMs: 30000,
  );
  await _pumpReal(tester, 2);
}

Future<void> _saveViaUiAndWaitNodeContent(
  WidgetTester tester,
  RealHeadlessNode node,
  String documentId,
  String expectedContent,
) async {
  final save = find.byKey(const ValueKey('markdown-save'));
  await _waitUntilPumped(
    tester,
    () {
      final buttons = save.evaluate();
      if (buttons.isEmpty) return false;
      return !tester.widget<AnimatedButton>(save).loading;
    },
    what: '保存按钮可点击（不在 saving 状态）',
    timeoutMs: 30000,
  );
  await tester.tap(save);
  await _pumpReal(tester, 1);
  await _waitUntilPumped(
    tester,
    () async {
      final document = await _readDocumentFromNode(node, documentId);
      return document.content == expectedContent;
    },
    what: '点击保存后节点正文与编辑器一致（${expectedContent.length} 字符）',
    timeoutMs: 60000,
  );
  await _waitUntilPumped(
    tester,
    () => find.text('所有修改已保存').evaluate().isNotEmpty,
    what: '保存状态回到“所有修改已保存”',
    timeoutMs: 30000,
  );
  await _pumpReal(tester, 2);
}

String _editorText(WidgetTester tester) {
  final state = tester.state<State>(find.byType(MarkdownDocumentScreen));
  return (state as dynamic).viewModel.controller.text as String;
}

String _allRichText(WidgetTester tester) {
  final parts = <String>[
    ...find.byType(RichText).evaluate().map((element) {
      return (element.widget as RichText).text.toPlainText();
    }),
    ...find.byType(EditableText).evaluate().map((element) {
      return (element.widget as EditableText).controller.text;
    }),
    ...find.byType(Text).evaluate().map((element) {
      final text = element.widget as Text;
      return text.textSpan?.toPlainText() ?? text.data ?? '';
    }),
  ];
  return parts.join('\n--- RICH TEXT ---\n');
}

bool _richTextContains(WidgetTester tester, String expected) {
  return _allRichText(tester).contains(expected);
}

Future<MarkdownTree> _readTreeFromNode(RealHeadlessNode node) async {
  final data = await node.callOk(NodeActions.markdownGetTree);
  return MarkdownTree.fromJson(markdownMap(data));
}

Future<MarkdownDocumentContent> _readDocumentFromNode(
  RealHeadlessNode node,
  String id,
) async {
  final data = await node.callOk(
    NodeActions.markdownGetDocument,
    <String, dynamic>{'id': id},
  );
  return MarkdownDocumentContent.fromJson(markdownMap(data));
}

Future<void> _takeScreenshot(
  IntegrationTestWidgetsFlutterBinding binding,
  WidgetTester tester,
  List<String> names,
  String name,
) async {
  names.add(name);
  await _pumpReal(tester, 3);
  const dartDefineOutput = String.fromEnvironment('MARKDOWN_SCREENSHOT_DIR');
  var outputDirectory = dartDefineOutput.isNotEmpty
      ? dartDefineOutput
      : Platform.environment['MARKDOWN_SCREENSHOT_DIR'];
  if (Platform.isIOS && (outputDirectory == null || outputDirectory.isEmpty)) {
    outputDirectory = p.join(
      (await getApplicationDocumentsDirectory()).path,
      'markdown_screenshots',
    );
  }
  if (outputDirectory != null && outputDirectory.isNotEmpty) {
    try {
      final element = tester.element(find.byType(MaterialApp).first);
      RenderObject renderObject = element.renderObject!;
      while (!renderObject.isRepaintBoundary) {
        renderObject = renderObject.parent!;
      }
      final image = await (renderObject.debugLayer! as OffsetLayer).toImage(
        renderObject.paintBounds,
      );
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) throw StateError('PNG 编码返回空数据');
      final png = data.buffer.asUint8List();
      const uploadBase = String.fromEnvironment(
        'MARKDOWN_SCREENSHOT_UPLOAD_URL',
      );
      if (uploadBase.isNotEmpty) {
        HttpClient? client;
        try {
          client = HttpClient();
          final request = await client.postUrl(Uri.parse('$uploadBase/$name'));
          request.headers.contentType = ContentType('image', 'png');
          request.add(png);
          final response = await request.close();
          await response.drain<void>();
          // ignore: avoid_print
          print('[markdown-e2e] 截图已上传到宿主机：$name');
        } catch (error) {
          // 证据收集失败不能掩盖功能断言，但必须在日志中可见。
          // ignore: avoid_print
          print('[markdown-e2e] 截图上传宿主机失败 $name：$error');
        } finally {
          client?.close(force: true);
        }
      }
      final file = File(p.join(outputDirectory, '$name.png'));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(png, flush: true);
      // ignore: avoid_print
      print('[markdown-e2e] Flutter 截图已保存：${file.path}');
      image.dispose();
    } catch (error) {
      // 截图失败不能被静默：验收时必须能从日志确认证据缺失原因。
      // ignore: avoid_print
      print('[markdown-e2e] Flutter 截图 $name 失败：$error');
      rethrow;
    }
  }
  try {
    final bytes = await binding.takeScreenshot(name);
    // ignore: avoid_print
    print('[markdown-e2e] 原生截图 $name 已返回 ${bytes.length} bytes');
  } catch (error) {
    // Flutter layer 截图已经落盘时，原生通道不可用不影响界面证据。
    // ignore: avoid_print
    print('[markdown-e2e] 原生截图 $name 不可用：$error');
  }
}

Future<void> _pumpReal(WidgetTester tester, int frames, {int ms = 120}) async {
  final duration = Duration(milliseconds: ms);
  for (var i = 0; i < frames; i++) {
    await tester.pump(duration);
    await Future<void>.delayed(duration);
  }
}

Future<void> _waitUntilPumped(
  WidgetTester tester,
  FutureOr<bool> Function() condition, {
  required String what,
  int timeoutMs = 30000,
}) async {
  final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
  while (DateTime.now().isBefore(deadline)) {
    if (await condition()) return;
    // 给真实 HTTP/Rust I/O 留出时间；不要用连续 pump 与页面动画争抢调度。
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 100));
  }
  final texts = find
      .byType(EditableText)
      .evaluate()
      .map((e) => (e.widget as EditableText).controller.text)
      .toList();
  throw StateError('等待「$what」超时（${timeoutMs}ms）；输入框=$texts');
}

// iOS 沙箱内的小 PNG；macOS 使用宿主机 15 MiB 夹具验证旧限制已移除。
const String _minimalPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAWgAAAC0CAIAAAA2DCFiAAADV0lEQVR42u3UsQ3CUBBEQVdCQgOUQkxMTcQuxw2REJGRY+SPvTvSq2DvNNNruUnSV00mkAQOSeCQBA5J4JAEDkkCh6ShcJzOF0nlgUMSOCSBQxI4JIFDEjjAIQkcksAhCRySwCEJHOCQBA5J4JAEDkngkAQOcEgChyRwSAKHJHBIAockcIBDEjgkgUMSOCSBQxI4wCEJHJLAIQkcksAhCRzgkAQOSeCQBA5J4JAEjq3guC6zPvlIgQMc4Bja/fFcl+nAAQ5Y/JRJwQEOXhAEHODQEDLwAQ5wIAMf4AAHMvABDnCA4xBk4AMc4KAGO8ABDmqwAxzg0M7JwAc4wEENdoADHNRgBzjAQQ12gAMc4MhUo9AOcICDGuwABziowQ5wgIMa7AAHOMABDnCAAxzUqLQDHOCgBjvAAQ5qsAMc4AAHOMABDnC0qJFtBzjAAQ5wgAMc1GAHOMABDnCAAxzVcBSqkWoHOMABDnCAAxzUYAc4wAEOcIADHOAABzjAAQ5qVNoBDnCAAxzgAAc4wAEOcIADHOAARyMcyMizAxzgAAc4wAEOcIADHOAABzjAAQ5wgAMc4AAHOMABDnCAAxzgAAc4wAEOcIADHOAABzjAAQ5wgAMc4AAHOMABDnCAAxzgAAc4wAEOcAgc4AAHOMABDnCAAxzgAAc4wAEOcIADHOAABzjAwQ5qgAMc4AAHOMABDnCAAxzgAAc4wAEOdlADHOAABzjAAQ5wgAMc4AAHO8rUAAc4wAEOcICDHdQABzjAAQ5wgAMcdXakHhEc4AAHOMABDnZQAxzgAAc4wAEOcLTYkX0+cICDHdQABzjYQQ1wgAMc4AAHOMARbkfJ1cABDnZQAxzgYAc1wAEOdlADHOAAR6AdhZcCBzjYQQ1wgIMd1AAHOPCBDHCAAxwJdjgNOMDBDmqAAxz4QAY4wKE98GF8cIADH8gABzjwgQxwgEP/FcSk4AAHRGARCockcEgCBzgkgUMSOCSBQxI4JIEDHJLAIQkcksAhCRySwCEJHOCQBA5J4JAEDkngkAQOcEgChyRwSAKHJHBIAgc4JIFDEjgkgUMSOCSBAxySwCEJHJLAIQkcksAhCRzgkAQOSeCQdFQ4JAkcksAhCRySwCEJHJIEDkngkDS0N47E1gBoCOdwAAAAAElFTkSuQmCC';
