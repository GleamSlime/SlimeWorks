import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:super_editor/super_editor.dart';

import '../../../core/services/markdown_library_service.dart';
import '../../../core/theme/app_semantics.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/size_utils.dart';
import '../../../core/widgets/page_container.dart';
import 'markdown_document_codec.dart';
import 'markdown_image.dart';
import 'markdown_toolbar.dart';

/// 富文本编辑器的命令适配层。
///
/// VM 仍以 Markdown 为唯一正文；本类只持有当前编辑会话的 Document。
/// 外部正文替换必须显式调用 [replaceDocument]，普通编辑不会反向重建。
class MarkdownRichEditorController {
  MarkdownRichEditorController({MarkdownDocumentCodec? codec})
    : _codec = codec ?? const MarkdownDocumentCodec() {
    editor = _createEditor(MutableDocument.empty());
    editorSession = ValueNotifier<Editor>(editor);
  }

  final MarkdownDocumentCodec _codec;
  late Editor editor;
  late final ValueNotifier<Editor> editorSession;

  Editor _createEditor(MutableDocument document) {
    final created = createDefaultDocumentEditor(
      document: document,
      composer: MutableDocumentComposer(),
      isHistoryEnabled: true,
      historyGroupingPolicy: defaultMergePolicy,
    );
    created.addListener(_editListener);
    return created;
  }

  final StreamController<String> _changes = StreamController.broadcast(
    sync: true,
  );
  final ValueNotifier<int> _historyRevision = ValueNotifier(0);
  late final FunctionalEditListener _editListener = FunctionalEditListener(
    _onEdit,
  );
  bool _applyingDocument = false;
  bool _disposed = false;
  String _markdown = '';

  Document get document => editor.document;
  DocumentComposer get composer => editor.composer;
  Stream<String> get markdownChanges => _changes.stream;
  Listenable get historyChanges => _historyRevision;
  bool get canUndo => editor.history.isNotEmpty;
  bool get canRedo => editor.future.isNotEmpty;

  void replaceDocument(String markdown, {bool preserveSelection = false}) {
    _applyingDocument = true;
    final oldEditor = editor;
    final selection = oldEditor.composer.selection;
    final next = _codec.decode(markdown);
    // 整篇替换必须同时替换历史快照。复用 MutableDocument 会让首次 undo
    // 回到控制器构造时的空节点，可能把整篇正文清空并自动保存。
    editor = _createEditor(next);
    editorSession.value = editor;
    _markdown = markdown;
    if (preserveSelection && selection != null) {
      final node = editor.document.firstOrNull;
      if (node is TextNode) {
        final offset = selection.extent.nodePosition is TextNodePosition
            ? (selection.extent.nodePosition as TextNodePosition).offset.clamp(
                0,
                node.text.length,
              )
            : node.text.length;
        _setCaret(node.id, offset);
      }
    } else if (next.isNotEmpty) {
      final first = next.first;
      if (first is TextNode) {
        _setCaret(first.id, first.text.length);
      }
    }
    oldEditor.removeListener(_editListener);
    oldEditor.dispose();
    oldEditor.document.dispose();
    oldEditor.composer.dispose();
    _applyingDocument = false;
    _notifyHistory();
  }

  void setMarkdownFromSource(String markdown) {
    if (markdown == _markdown) return;
    replaceDocument(markdown);
  }

  String serialize() => _codec.encode(document);

  /// 选区内包含图片或原始块时按 Markdown 复制，避免图片节点只复制出资源路径。
  bool get selectionHasStructuredContent {
    final selection = composer.selection;
    if (selection == null || selection.isCollapsed) return false;
    return document
        .getNodesInside(selection.base, selection.extent)
        .any((node) => node is ImageNode || node is MarkdownRawBlockNode);
  }

  String serializeSelection() {
    final selection = composer.selection;
    if (selection == null || selection.isCollapsed) return '';
    return _codec.encodeSelection(document, selection);
  }

  /// 将剪贴板里的图片 Markdown 或资源路径还原为图片节点。
  bool insertPastedImage(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    final bareRef = resolveMarkdownImageRef(trimmed);
    if (bareRef != null) {
      return _insertImage('', bareRef);
    }
    final match = RegExp(r'^!\[([^\]\r\n]*)\]\(([^)\r\n]+)\)$').firstMatch(trimmed);
    if (match == null) return false;
    final ref = resolveMarkdownImageRef(match.group(2)!.trim());
    if (ref == null) return false;
    return _insertImage(match.group(1) ?? '', ref);
  }

  bool _insertImage(String alt, String ref) {
    final previous = document.nodeCount;
    insertMarkdownBlock('![$alt](assets/$ref)');
    return document.nodeCount > previous;
  }

  void _onEdit(List<EditEvent> events) {
    if (_applyingDocument || _disposed) return;
    final hasDocumentEdit = events.any((event) => event is DocumentEdit);
    if (!hasDocumentEdit && events.isNotEmpty) return;
    final encoded = serialize();
    if (encoded == _markdown) {
      _notifyHistory();
      return;
    }
    _markdown = encoded;
    _changes.add(encoded);
    _notifyHistory();
  }

  void _notifyHistory() {
    if (!_disposed) _historyRevision.value++;
  }

  void undo() {
    editor.undo();
    _notifyHistory();
  }

  void redo() {
    editor.redo();
    _notifyHistory();
  }

  void focus() {
    // SuperEditor 自己持有焦点；工具栏命令执行时不主动抢焦。
  }

  bool _hasTextSelection() {
    final selection = composer.selection;
    if (selection == null) return false;
    final base = document.getNodeById(selection.base.nodeId);
    final extent = document.getNodeById(selection.extent.nodeId);
    return base is TextNode && extent is TextNode;
  }

  TextNode? get _selectedTextNode {
    final selection = composer.selection;
    if (selection == null || selection.base.nodeId != selection.extent.nodeId) {
      return null;
    }
    final node = document.getNodeById(selection.extent.nodeId);
    return node is TextNode ? node : null;
  }

  void _toggleInline(Attribution attribution) {
    final selection = composer.selection;
    if (selection == null) return;
    if (selection.isCollapsed) {
      composer.preferences.toggleStyles({attribution});
      return;
    }
    if (_hasTextSelection()) {
      editor.execute([
        ToggleTextAttributionsRequest(
          documentRange: selection,
          attributions: {attribution},
        ),
      ]);
    }
  }

  void bold() => _toggleInline(boldAttribution);
  void italic() => _toggleInline(italicsAttribution);
  void strikethrough() => _toggleInline(strikethroughAttribution);
  void code() => _toggleInline(codeAttribution);

  void toggleInlineAttributionForToolbar(Attribution attribution) =>
      _toggleInline(attribution);

  void heading() => _convertBlock(header2Attribution);
  void quote() => _convertBlock(blockquoteAttribution);
  void paragraph() => _convertBlock(paragraphAttribution);

  void _convertBlock(Attribution blockType) {
    final node = _selectedTextNode;
    if (node == null) return;
    final currentType = node.getMetadataValue(NodeMetadata.blockType);
    final nextType = currentType == blockType
        ? paragraphAttribution
        : blockType;
    if (node is ParagraphNode) {
      editor.execute([
        ChangeParagraphBlockTypeRequest(nodeId: node.id, blockType: nextType),
      ]);
      return;
    }
    final newNode = ParagraphNode(
      id: node.id,
      text: node.text,
      metadata: {...node.metadata, NodeMetadata.blockType: nextType},
    );
    editor.execute([
      ReplaceNodeRequest(existingNodeId: node.id, newNode: newNode),
    ]);
  }

  void bulletList() => _convertList(ListItemType.unordered);
  void numberedList() => _convertList(ListItemType.ordered);

  void _convertList(ListItemType type) {
    final node = _selectedTextNode;
    if (node == null) return;
    if (node is ListItemNode && node.type == type) {
      _convertBlock(paragraphAttribution);
      return;
    }
    editor.execute([
      ReplaceNodeRequest(
        existingNodeId: node.id,
        newNode: ListItemNode(itemType: type, text: node.text, id: node.id),
      ),
    ]);
  }

  void task() {
    final node = _selectedTextNode;
    if (node == null) return;
    if (node is TaskNode) {
      editor.execute([
        ReplaceNodeRequest(
          existingNodeId: node.id,
          newNode: ParagraphNode(id: node.id, text: node.text),
        ),
      ]);
      return;
    }
    editor.execute([
      ReplaceNodeRequest(
        existingNodeId: node.id,
        newNode: TaskNode(id: node.id, text: node.text, isComplete: false),
      ),
    ]);
  }

  void codeBlock() {
    final node = _selectedTextNode;
    if (node == null) {
      insertPlainText('\n```dart\n// 代码\n```\n');
      return;
    }
    final isCode =
        node.getMetadataValue(NodeMetadata.blockType) == codeAttribution;
    editor.execute([
      ReplaceNodeRequest(
        existingNodeId: node.id,
        newNode: ParagraphNode(
          id: node.id,
          text: node.text,
          metadata: {
            ...node.metadata,
            NodeMetadata.blockType: isCode
                ? paragraphAttribution
                : codeAttribution,
            if (!isCode) MarkdownCodeLanguageMetadata.key: 'dart',
          },
        ),
      ),
    ]);
  }

  void link() {
    final selection = composer.selection;
    if (selection == null) return;
    if (selection.isCollapsed) {
      insertPlainText('[链接文字](https://)');
      return;
    }
    if (!_hasTextSelection()) return;
    editor.execute([
      AddTextAttributionsRequest(
        documentRange: selection,
        attributions: {const LinkAttribution('https://')},
      ),
    ]);
  }

  void table() =>
      insertMarkdownBlock('| 列 1 | 列 2 |\n| --- | --- |\n| 内容 | 内容 |');

  void insertPlainText(String text) {
    final selection = composer.selection;
    if (selection == null) {
      final node = document.lastOrNull;
      if (node is! TextNode) return;
      _setCaret(node.id, node.text.length);
    }
    final current = composer.selection;
    if (current == null) return;
    if (!current.isCollapsed) {
      final nodes = document.getNodesInside(current.start, current.end);
      if (nodes.length == 1 && nodes.single is TextNode) {
        final node = nodes.single as TextNode;
        final base = current.base.nodePosition as TextNodePosition;
        final extent = current.extent.nodePosition as TextNodePosition;
        final start = base.offset < extent.offset ? base.offset : extent.offset;
        final end = base.offset < extent.offset ? extent.offset : base.offset;
        final next = node.text.removeRegion(startOffset: start, endOffset: end);
        editor.execute([
          ReplaceNodeRequest(
            existingNodeId: node.id,
            newNode: node.copyTextNodeWith(text: next),
          ),
        ]);
        _setCaret(node.id, start);
      }
    }
    final caret = composer.selection?.extent;
    if (caret == null || caret.nodePosition is! TextNodePosition) return;
    editor.execute([
      InsertTextRequest(
        documentPosition: caret,
        textToInsert: text,
        attributions: composer.preferences.currentAttributions,
      ),
    ]);
  }

  void insertMarkdownBlock(String markdown) {
    final parsed = _codec.decode(markdown);
    final nodes = parsed.toList(growable: false);
    if (nodes.isEmpty) return;
    final selection = composer.selection;
    final currentNode = selection == null
        ? document.lastOrNull
        : document.getNodeById(selection.extent.nodeId);
    var index = currentNode == null
        ? document.nodeCount
        : document.getNodeIndexById(currentNode.id) + 1;
    if (currentNode is TextNode && currentNode.text.toPlainText().isEmpty) {
      index = document.getNodeIndexById(currentNode.id);
    }
    for (final node in nodes) {
      editor.execute([
        InsertNodeAtIndexRequest(nodeIndex: index, newNode: node),
      ]);
      index++;
    }
    final last = nodes.last;
    if (last is TextNode) _setCaret(last.id, last.text.length);
  }

  void currentClearWithEmptyParagraph() {
    final node = ParagraphNode(
      id: Editor.createNodeId(),
      text: AttributedText(),
    );
    editor.execute([InsertNodeAtIndexRequest(nodeIndex: 0, newNode: node)]);
    _setCaret(node.id, 0);
  }

  void _setCaret(String nodeId, int offset) {
    final node = document.getNodeById(nodeId);
    if (node is! TextNode) return;
    editor.execute([
      ChangeSelectionRequest(
        DocumentSelection.collapsed(
          position: DocumentPosition(
            nodeId: nodeId,
            nodePosition: TextNodePosition(offset: offset),
          ),
        ),
        SelectionChangeType.placeCaret,
        SelectionReason.userInteraction,
      ),
    ]);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    editor.removeListener(_editListener);
    editor.dispose();
    editor.document.dispose();
    editor.composer.dispose();
    editorSession.dispose();
    _changes.close();
    _historyRevision.dispose();
  }
}

class MarkdownRichEditor extends StatefulWidget {
  const MarkdownRichEditor({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.documentId,
    required this.service,
    required this.padding,
    this.onPasteImage,
  });

  final MarkdownRichEditorController controller;
  final FocusNode focusNode;
  final String documentId;
  final MarkdownLibraryService service;
  final EdgeInsets padding;
  final Future<void> Function(List<int> bytes)? onPasteImage;

  @override
  State<MarkdownRichEditor> createState() => _MarkdownRichEditorState();
}

class _MarkdownRichEditorState extends State<MarkdownRichEditor> {
  @override
  Widget build(BuildContext context) {
    // 必须在 State 自己的 context 上读取 Theme，才能订阅明暗变化；
    // ValueListenableBuilder 的 builder context 不会驱动 State 重建。
    final semantic = AppSemanticAccess.of(context);
    final brightness = Theme.of(context).brightness;
    return ValueListenableBuilder<Editor>(
      valueListenable: widget.controller.editorSession,
      builder: (context, activeEditor, _) =>
          _buildEditor(context, activeEditor, semantic, brightness),
    );
  }

  Widget _buildEditor(
    BuildContext context,
    Editor activeEditor,
    ({Color primary, Color secondary}) semantic,
    Brightness brightness,
  ) {
    final m = AppTheme.metrics;
    final base = TextStyle(color: semantic.primary, fontSize: m.fontSize14, height: 1.75);
    return SuperEditor(
      // SuperEditor 的样式 phase 可能保留首次主题动画帧的 ViewModel；
      // 明暗变化时重建其内部组件，但不替换 editor/document/撤销历史。
      key: ValueKey('markdown-editor-$brightness'),
      editor: activeEditor,
      focusNode: widget.focusNode,
      inputSource: TextInputSource.ime,
      keyboardActions: [
        _pasteWhenShortcutPressed,
        _copyOrCutWhenShortcutPressed(isCut: false),
        _copyOrCutWhenShortcutPressed(isCut: true),
        ...defaultImeKeyboardActions,
      ],
      imeConfiguration: const SuperEditorImeConfiguration(
        keyboardActionButton: TextInputAction.newline,
      ),
      stylesheet: defaultStylesheet.copyWith(
        documentPadding: widget.padding,
        inlineTextStyler: (attributions, existing) =>
            defaultInlineTextStyler(attributions, existing),
        rules: [
          StyleRule(BlockSelector.all, (doc, node) {
            return {
              Styles.maxWidth: ContentWidth.regular.rawMaxWidth,
              Styles.padding: const CascadingPadding.all(0),
              Styles.textStyle: base,
            };
          }),
          for (final entry in {
            'header1': base.copyWith(
              fontSize: scaleS(26),
              height: 1.35,
              fontWeight: FontWeight.w700,
            ),
            'header2': base.copyWith(
              fontSize: m.fontSize22,
              height: 1.35,
              fontWeight: FontWeight.w700,
            ),
            'header3': base.copyWith(
              fontSize: scaleS(19),
              height: 1.4,
              fontWeight: FontWeight.w700,
            ),
            'blockquote': base.copyWith(color: semantic.secondary),
            'code': AppMonoStyle.resolve(context, base),
          }.entries)
            StyleRule(BlockSelector(entry.key), (doc, node) {
              return {
                Styles.textStyle: entry.value,
                Styles.padding: CascadingPadding.only(
                  top: m.kSpace12,
                  bottom: m.kSpace4,
                ),
              };
            }),
          StyleRule(const BlockSelector('blockquote'), (doc, node) {
            return {
              Styles.padding: CascadingPadding.only(
                left: m.kSpace14,
                top: m.kSpace10,
                bottom: m.kSpace10,
              ),
            };
          }),
          StyleRule(BlockSelector(tableBlockAttribution.name), (doc, node) {
            if (node is! TableBlockNode) return {};
            return {
              TableStyles.headerTextStyle: base.copyWith(
                fontWeight: FontWeight.w600,
              ),
              TableStyles.cellPadding: CascadingPadding.all(m.kSpace8),
              TableStyles.border: TableBorder.all(
                color: AppSemantic.of(context).border,
                width: m.strokeHairline,
              ),
              TableStyles.cellDecorator:
                  ({
                    required int rowIndex,
                    required int columnIndex,
                    required AttributedText cellText,
                    required Map<String, dynamic> cellMetadata,
                  }) {
                    return BoxDecoration(
                      color: rowIndex == 0
                          ? AppSemantic.of(context).surfaceSunken
                          : Colors.transparent,
                    );
                  },
            };
          }),
          StyleRule(BlockSelector.all.last(), (doc, node) {
            return {Styles.padding: CascadingPadding.only(bottom: m.kSpace48)};
          }),
        ],
      ),
      componentBuilders: [
        // 必须先于默认 ImageComponentBuilder，否则会绕过节点鉴权并请求 assets/ 相对 URL。
        _MarkdownImageComponentBuilder(
          documentId: widget.documentId,
          service: widget.service,
        ),
        _RawBlockComponentBuilder(),
        const MarkdownTableComponentBuilder(),
        ...defaultComponentBuilders,
        TaskComponentBuilder(activeEditor),
      ],
    );
  }

  bool _isPrimaryShortcutPressed() =>
      HardwareKeyboard.instance.isMetaPressed ||
      HardwareKeyboard.instance.isControlPressed;

  SuperEditorKeyboardAction _copyOrCutWhenShortcutPressed({required bool isCut}) {
    final key = isCut ? LogicalKeyboardKey.keyX : LogicalKeyboardKey.keyC;
    return ({
      required SuperEditorContext editContext,
      required KeyEvent keyEvent,
    }) {
      if (keyEvent is! KeyDownEvent && keyEvent is! KeyRepeatEvent) {
        return ExecutionInstruction.continueExecution;
      }
      if (!_isPrimaryShortcutPressed() || keyEvent.logicalKey != key) {
        return ExecutionInstruction.continueExecution;
      }
      final selection = editContext.composer.selection;
      if (selection == null) return ExecutionInstruction.continueExecution;
      if (selection.isCollapsed) return ExecutionInstruction.haltExecution;
      if (!widget.controller.selectionHasStructuredContent) {
        return ExecutionInstruction.continueExecution;
      }
      final text = widget.controller.serializeSelection();
      if (text.isEmpty) return ExecutionInstruction.haltExecution;
      unawaited(Clipboard.setData(ClipboardData(text: text)));
      if (isCut) {
        editContext.commonOps.deleteSelection(TextAffinity.downstream);
      }
      return ExecutionInstruction.haltExecution;
    };
  }

  ExecutionInstruction _pasteWhenShortcutPressed({
    required SuperEditorContext editContext,
    required KeyEvent keyEvent,
  }) {
    if (keyEvent is! KeyDownEvent && keyEvent is! KeyRepeatEvent) {
      return ExecutionInstruction.continueExecution;
    }
    if (!_isPrimaryShortcutPressed() ||
        keyEvent.logicalKey != LogicalKeyboardKey.keyV) {
      return ExecutionInstruction.continueExecution;
    }
    if (editContext.composer.selection == null) {
      return ExecutionInstruction.continueExecution;
    }
    unawaited(_pasteClipboard(editContext));
    return ExecutionInstruction.haltExecution;
  }

  Future<void> _pasteClipboard(SuperEditorContext editContext) async {
    try {
      final bytes = await readClipboardImage();
      if (!mounted) return;
      if (bytes != null && bytes.isNotEmpty) {
        final onPasteImage = widget.onPasteImage;
        if (onPasteImage != null) {
          await onPasteImage(bytes);
          return;
        }
      }
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted) return;
      final text = data?.text;
      if (text != null && widget.controller.insertPastedImage(text)) return;
      editContext.commonOps.paste();
    } catch (_) {
      // 剪贴板不可用时保留编辑器原有粘贴行为。
      if (mounted) editContext.commonOps.paste();
    }
  }
}

/// 仅暴露富文本组件需要的颜色，避免让编辑器依赖页面私有状态。
class AppSemanticAccess {
  const AppSemanticAccess._();

  static ({Color primary, Color secondary}) of(BuildContext context) {
    final semantic = AppSemantic.of(context);
    return (primary: semantic.textPrimary, secondary: semantic.textSecondary);
  }
}

class AppMonoStyle {
  const AppMonoStyle._();

  static TextStyle resolve(BuildContext context, TextStyle base) {
    return base.copyWith(
      fontFamily: 'monospace',
      fontSize: AppTheme.metrics.fontSize13,
      color: Theme.of(context).colorScheme.primary,
    );
  }
}

class _MarkdownImageComponentBuilder implements ComponentBuilder {
  const _MarkdownImageComponentBuilder({
    required this.documentId,
    required this.service,
  });

  final String documentId;
  final MarkdownLibraryService service;

  @override
  SingleColumnLayoutComponentViewModel? createViewModel(
    Document document,
    DocumentNode node,
  ) {
    if (node is! ImageNode) return null;
    return ImageComponentViewModel(
      nodeId: node.id,
      createdAt: node.metadata[NodeMetadata.createdAt],
      imageUrl: node.imageUrl,
      expectedSize: node.expectedBitmapSize,
      selectionColor: Colors.transparent,
    );
  }

  @override
  Widget? createComponent(
    SingleColumnDocumentComponentContext componentContext,
    SingleColumnLayoutComponentViewModel componentViewModel,
  ) {
    if (componentViewModel is! ImageComponentViewModel) return null;
    final ref = resolveMarkdownImageRef(componentViewModel.imageUrl);
    return ImageComponent(
      componentKey: componentContext.componentKey,
      imageUrl: componentViewModel.imageUrl,
      expectedSize: componentViewModel.expectedSize,
      selection:
          componentViewModel.selection?.nodeSelection
              as UpstreamDownstreamNodeSelection?,
      selectionColor: componentViewModel.selectionColor,
      imageBuilder: (context, url) {
        if (ref == null) {
          return Text(
            url,
            style: TextStyle(fontSize: AppTheme.metrics.fontSize12),
          );
        }
        return MarkdownDocumentImage(
          documentId: documentId,
          ref: ref,
          service: service,
        );
      },
    );
  }
}

class _RawBlockComponentBuilder implements ComponentBuilder {
  @override
  SingleColumnLayoutComponentViewModel? createViewModel(
    Document document,
    DocumentNode node,
  ) {
    if (node is! MarkdownRawBlockNode) return null;
    return _RawBlockViewModel(
      nodeId: node.id,
      createdAt: node.metadata[NodeMetadata.createdAt],
      markdown: node.markdown,
      padding: EdgeInsets.zero,
    );
  }

  @override
  Widget? createComponent(
    SingleColumnDocumentComponentContext componentContext,
    SingleColumnLayoutComponentViewModel componentViewModel,
  ) {
    if (componentViewModel is! _RawBlockViewModel) return null;
    final m = AppTheme.metrics;
    return BoxComponent(
      key: componentContext.componentKey,
      child: Container(
        width: double.infinity,
        margin: EdgeInsets.symmetric(vertical: m.kSpace8),
        padding: EdgeInsets.all(m.kSpace12),
        decoration: BoxDecoration(
          color: Theme.of(
            componentContext.context,
          ).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(scaleR(8)),
        ),
        child: Text(
          componentViewModel.markdown,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: m.fontSize12,
            height: 1.5,
          ),
        ),
      ),
    );
  }
}

class _RawBlockViewModel extends SingleColumnLayoutComponentViewModel {
  _RawBlockViewModel({
    required super.nodeId,
    super.createdAt,
    required this.markdown,
    required super.padding,
  });

  final String markdown;

  @override
  SingleColumnLayoutComponentViewModel copy() => _RawBlockViewModel(
    nodeId: nodeId,
    createdAt: createdAt,
    markdown: markdown,
    padding: padding,
  );
}
