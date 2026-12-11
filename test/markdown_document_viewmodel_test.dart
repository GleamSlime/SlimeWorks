import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/services/markdown_library_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/markdown/models/markdown_models.dart';
import 'package:slime_works/view_models/markdown/markdown_document_viewmodel.dart';

class FakeDocumentService extends MarkdownLibraryService {
  FakeDocumentService() : super(nodeSettings: NodeSettingsService());

  MarkdownDocumentContent current = const MarkdownDocumentContent(
    document: MarkdownDocument(
      id: 'd1',
      folderId: '',
      title: '测试',
      version: 1,
      size: 0,
      createdAt: 0,
      updatedAt: 0,
    ),
    content: '初始正文',
  );
  MarkdownSaveResult? saveResult;
  int saveCalls = 0;
  String? savedContent;
  int? savedBaseVersion;
  int getDocumentCalls = 0;
  Object? getDocumentError;
  Future<MarkdownImageUpload> Function()? uploadHandler;
  final List<Completer<MarkdownDocumentContent>> pendingDocuments = [];

  @override
  Future<MarkdownImageUpload> uploadImage({
    required String documentId,
    required List<int> bytes,
    required String fileName,
  }) {
    final handler = uploadHandler;
    if (handler != null) return handler();
    return super.uploadImage(
      documentId: documentId,
      bytes: bytes,
      fileName: fileName,
    );
  }

  @override
  Future<MarkdownDocumentContent> getDocument(String id) async {
    getDocumentCalls++;
    if (pendingDocuments.isNotEmpty) {
      return pendingDocuments.removeAt(0).future;
    }
    final error = getDocumentError;
    if (error != null) throw error;
    return current;
  }

  @override
  Future<MarkdownSaveResult> saveDocument({
    required String id,
    required String content,
    required int baseVersion,
  }) async {
    saveCalls++;
    savedContent = content;
    savedBaseVersion = baseVersion;
    return saveResult ??
        MarkdownSaveResult(
          saved: true,
          document: current.document.copyWith(
            version: baseVersion + 1,
            size: content.length,
          ),
        );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('加载后编辑并保存，携带当前版本且更新状态', () async {
    final service = FakeDocumentService();
    final vm = MarkdownDocumentViewModel(documentId: 'd1', service: service);
    await vm.loadDocument();

    vm.controller.text = '# 新标题\n\n中文内容';
    final saved = await vm.saveNow();

    expect(saved, isTrue);
    expect(service.savedContent, contains('中文内容'));
    expect(service.savedBaseVersion, 1);
    expect(vm.baseVersion, 2);
    expect(vm.saveStatus.value, MarkdownSaveStatus.saved);
    await vm.flushBeforeLeave();
    vm.onClose();
  });

  test('冲突不覆盖本地内容，可选择外部版本', () async {
    final service = FakeDocumentService();
    final vm = MarkdownDocumentViewModel(documentId: 'd1', service: service);
    await vm.loadDocument();
    vm.controller.text = '我的修改';
    service.saveResult = MarkdownSaveResult.fromJson(<String, dynamic>{
      'saved': false,
      'conflict': <String, dynamic>{
        'document': <String, dynamic>{'id': 'd1', 'version': 3},
        'content': '外部新版本',
      },
    });

    expect(await vm.saveNow(), isFalse);
    expect(vm.saveStatus.value, MarkdownSaveStatus.conflict);
    expect(vm.controller.text, '我的修改');

    vm.useExternalVersion();
    expect(vm.controller.text, '外部新版本');
    expect(vm.baseVersion, 3);
    expect(vm.saveStatus.value, MarkdownSaveStatus.saved);
    vm.onClose();
  });

  test('有未保存内容时，轮询到外部更新不覆盖编辑器', () async {
    final service = FakeDocumentService();
    final vm = MarkdownDocumentViewModel(documentId: 'd1', service: service);
    await vm.loadDocument();
    vm.controller.text = '尚未保存';
    service.current = MarkdownDocumentContent(
      document: service.current.document.copyWith(version: 2),
      content: '节点上的新内容',
    );

    await vm.checkExternalUpdate();
    expect(vm.controller.text, '尚未保存');
    expect(vm.externalVersion.value?.content, '节点上的新内容');
    vm.onClose();
  });

  test('无本地修改时采用外部更新', () async {
    final service = FakeDocumentService();
    final vm = MarkdownDocumentViewModel(documentId: 'd1', service: service);
    await vm.loadDocument();
    service.current = MarkdownDocumentContent(
      document: service.current.document.copyWith(version: 2),
      content: '外部更新',
    );

    await vm.checkExternalUpdate();
    expect(vm.controller.text, '外部更新');
    expect(vm.baseVersion, 2);
    vm.onClose();
  });

  test('加载失败显示可重试错误，成功重试后恢复正文', () async {
    final service = FakeDocumentService()
      ..getDocumentError = MarkdownException(
        '文档不存在',
        code: 'markdown_not_found',
      );
    final vm = MarkdownDocumentViewModel(documentId: 'd1', service: service);

    await vm.loadDocument();
    expect(vm.document.value, isNull);
    expect(vm.loadError.value, contains('不存在'));

    service.getDocumentError = null;
    await vm.loadDocument();
    expect(vm.document.value, isNotNull);
    expect(vm.loadError.value, isEmpty);
    expect(vm.controller.text, '初始正文');
    vm.onClose();
  });

  test('节点切换后未保存草稿不能通过手动保存或离开覆盖新节点', () async {
    final nodes = NodeSettingsService();
    GetIt.instance.registerSingleton<NodeSettingsService>(nodes);
    addTearDown(GetIt.instance.unregister<NodeSettingsService>);
    final service = FakeDocumentService();
    final vm = MarkdownDocumentViewModel(documentId: 'd1', service: service);
    await vm.onInitAsync();
    vm.controller.text = '旧节点未保存草稿';

    nodes.activeNodeId.value = 'node-b';
    await Future<void>.delayed(Duration.zero);

    expect(vm.nodeChanged.value, isTrue);
    expect(await vm.saveNow(), isFalse);
    expect(await vm.flushBeforeLeave(), isFalse);
    expect(service.saveCalls, 0);
    expect(service.getDocumentCalls, 1, reason: '保留草稿时不得加载并覆盖编辑区');

    await vm.discardLocalDraftAndReload();
    expect(vm.nodeChanged.value, isFalse);
    expect(vm.baseVersion, 1);
    expect(await vm.saveNow(), isTrue);
    expect(service.saveCalls, 0, reason: '放弃草稿后正文与服务端一致，不应无意义保存');
    vm.onClose();
  });

  test('工具栏对选中文字添加粗体并保留可继续输入的选区', () async {
    final service = FakeDocumentService();
    final vm = MarkdownDocumentViewModel(documentId: 'd1', service: service);
    await vm.loadDocument();
    vm.controller.text = '重点内容';
    vm.controller.selection = const TextSelection(
      baseOffset: 0,
      extentOffset: 4,
    );

    vm.insertText('**', suffix: '**', placeholder: '粗体文字');
    expect(vm.controller.text, '**重点内容**');
    expect(vm.controller.selection.isValid, isTrue);
    vm.onClose();
  });

  test('加载中再次切换节点会排队加载，不被旧请求吞掉', () async {
    final service = FakeDocumentService();
    final first = Completer<MarkdownDocumentContent>();
    final second = Completer<MarkdownDocumentContent>();
    service.pendingDocuments.addAll([first, second]);
    final vm = MarkdownDocumentViewModel(documentId: 'd1', service: service);

    unawaited(vm.loadDocument());
    await Future<void>.delayed(Duration.zero);
    final queued = vm.loadDocument();
    first.complete(service.current);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    second.complete(
      const MarkdownDocumentContent(
        document: MarkdownDocument(
          id: 'd1',
          folderId: '',
          title: '新节点版本',
          version: 8,
          size: 6,
          createdAt: 0,
          updatedAt: 0,
        ),
        content: '新节点正文',
      ),
    );
    await queued;
    await Future<void>.delayed(Duration.zero);

    expect(service.getDocumentCalls, 2);
    expect(vm.controller.text, '新节点正文');
    expect(vm.baseVersion, 8);
    vm.onClose();
  });

  test('图片上传时保留光标占位，成功后原位替换并可保存', () async {
    final service = FakeDocumentService();
    final completer = Completer<MarkdownImageUpload>();
    service.uploadHandler = () => completer.future;
    final vm = MarkdownDocumentViewModel(documentId: 'd1', service: service);
    await vm.loadDocument();
    vm.controller.selection = const TextSelection.collapsed(offset: 0);

    final future = vm.uploadImageBytes(<int>[1, 2, 3], 'a.png');
    expect(vm.controller.text, contains('sw-upload:'));
    expect(await vm.saveNow(), isFalse);
    expect(service.savedContent, isNull);

    completer.complete(
      const MarkdownImageUpload(
        ref: 'markdown-asset://d1/a.png',
        markdown: '![图片](markdown-asset://d1/a.png)',
      ),
    );
    expect(await future, isTrue);
    expect(vm.controller.text, contains('markdown-asset://d1/a.png'));
    expect(vm.controller.text, isNot(contains('sw-upload:')));
    expect(await vm.saveNow(), isTrue);
    expect(service.savedContent, contains('markdown-asset://d1/a.png'));
    vm.onClose();
  });

  test('图片上传失败移除占位，不留下失效引用', () async {
    final service = FakeDocumentService()
      ..uploadHandler = () async => throw MarkdownException('上传失败');
    final vm = MarkdownDocumentViewModel(documentId: 'd1', service: service);
    await vm.loadDocument();

    expect(await vm.uploadImageBytes(<int>[1], 'a.png'), isFalse);
    expect(vm.controller.text, isNot(contains('sw-upload:')));
    expect(vm.controller.text, '初始正文');
    expect(vm.uploadingImage.value, isFalse);
    vm.onClose();
  });
}
