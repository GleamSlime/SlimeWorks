import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/services.dart';

import '../../core/services/markdown_library_service.dart';
import '../../core/theme/app_semantics.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/size_utils.dart';
import '../../core/viewmodels/base_page.dart';
import '../../core/widgets/app_card.dart';
import '../../components/icons/draw_icon.dart';
import '../../components/icons/stroke_icons.g.dart';
import '../../view_models/markdown/markdown_document_viewmodel.dart';
import 'models/markdown_models.dart';
import 'widgets/markdown_dialogs.dart';
import 'widgets/markdown_rich_editor.dart';
import 'widgets/markdown_renderer.dart';
import 'widgets/markdown_toolbar.dart';

class MarkdownDocumentScreen extends BasePage<MarkdownDocumentViewModel> {
  const MarkdownDocumentScreen({super.key, required this.documentId});

  final String documentId;

  @override
  State<MarkdownDocumentScreen> createState() => _MarkdownDocumentScreenState();
}

class _MarkdownDocumentScreenState
    extends BasePageState<MarkdownDocumentViewModel, MarkdownDocumentScreen> {
  @override
  MarkdownDocumentViewModel createViewModel() =>
      MarkdownDocumentViewModel(documentId: widget.documentId);

  final ScrollController _sourceScroll = ScrollController();
  final FocusNode _sourceFocus = FocusNode();
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    viewModel.controller.addListener(_onSourceControllerChanged);
  }

  void _onSourceControllerChanged() {
    if (viewModel.mode.value == MarkdownEditorMode.source && mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    viewModel.controller.removeListener(_onSourceControllerChanged);
    _sourceScroll.dispose();
    _sourceFocus.dispose();
    super.dispose();
  }

  Future<void> _handleBack() async {
    if (_leaving) return;
    _leaving = true;
    final saved = await viewModel.flushBeforeLeave();
    _leaving = false;
    if (!mounted) return;
    if (saved) {
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/markdown');
      }
      // 列表页等待文档路由返回后自行刷新；列表 VM 是页面级实例，不在 GetIt。
    } else {
      _showUnsavedDialog();
    }
  }

  Future<void> _showUnsavedDialog() async {
    final discard = await showMarkdownConfirmDialog(
      context,
      title: '仍有未保存内容',
      message: '自动保存尚未完成。放弃修改并离开，或继续留在当前文档？',
      confirmLabel: '放弃修改并离开',
    );
    if (discard && mounted) {
      viewModel.controller.clear();
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/markdown');
      }
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _handleBack();
      },
      child: Obx(() {
        final vm = viewModel;
        final document = vm.document.value;
        final compact = MediaQuery.sizeOf(context).width < 600;
        if (document == null && vm.vaultLocked.value) {
          return _VaultUnlockPanel(
            error: vm.loadError.value,
            unlocking: vm.unlocking.value,
            onBack: _handleBack,
            onSubmit: vm.unlockForEditing,
          );
        }
        if (document == null) {
          final error = vm.loadError.value;
          return Padding(
            padding: EdgeInsets.all(AppTheme.metrics.kSpace24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    error.isEmpty
                        ? Icon(
                            Icons.description_outlined,
                            size: scaleW(40),
                            color: AppSemantic.of(context).textTertiary,
                          )
                        : DrawIcon(
                            StrokeIcons.warning,
                            size: scaleW(40),
                            color: AppSemantic.of(context).textTertiary,
                          ),
                    SizedBox(height: AppTheme.metrics.kSpace16),
                    Text(
                      error.isEmpty ? '正在打开文档…' : '无法打开文档',
                      style: Theme.of(context).textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    if (error.isNotEmpty) ...[
                      SizedBox(height: AppTheme.metrics.kSpace8),
                      Text(
                        error,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: AppSemantic.of(context).textSecondary,
                        ),
                      ),
                      SizedBox(height: AppTheme.metrics.kSpace20),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: AppTheme.metrics.kSpace12,
                        runSpacing: AppTheme.metrics.kSpace8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _handleBack,
                            icon: const Icon(Icons.arrow_back),
                            label: const Text('返回文档库'),
                          ),
                          FilledButton.icon(
                            key: const ValueKey('markdown-retry-load'),
                            onPressed: vm.discardLocalDraftAndReload,
                            icon: const Icon(Icons.refresh),
                            label: const Text('重试'),
                          ),
                        ],
                      ),
                    ] else ...[
                      SizedBox(height: AppTheme.metrics.kSpace16),
                      const CircularProgressIndicator(),
                    ],
                  ],
                ),
              ),
            ),
          );
        }
        final mode = vm.mode.value;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? AppTheme.metrics.kSpace8 : AppTheme.metrics.kSpace20,
            AppTheme.metrics.kSpace8 + MediaQuery.paddingOf(context).top,
            compact ? AppTheme.metrics.kSpace8 : AppTheme.metrics.kSpace20,
            AppTheme.metrics.kSpace12 + MediaQuery.paddingOf(context).bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _DocumentHeader(
                title: vm.title,
                status: vm.saveStatus.value,
                onBack: _handleBack,
                onSave: vm.saveNow,
                onRename: _rename,
              ),
              if (vm.nodeChanged.value)
                _NodeChangedBar(onDiscard: _discardDraftAndReload),
              if (vm.saveError.value.isNotEmpty)
                _SaveErrorBar(
                  message: vm.saveError.value,
                  conflict: vm.saveStatus.value == MarkdownSaveStatus.conflict,
                  onRetry: vm.retrySave,
                  onResolve: _showConflictDialog,
                ),
              if (vm.uploadingImage.value)
                _ImageUploadingBar(fileName: vm.uploadingImageName.value),
              SizedBox(height: AppTheme.metrics.kSpace12),
              Expanded(
                child: AppCard(
                  hoverable: false,
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      if (mode != MarkdownEditorMode.render)
                        ListenableBuilder(
                          listenable: vm.richEditor.historyChanges,
                          builder: (context, _) => MarkdownToolbar(
                            canUndo: mode == MarkdownEditorMode.edit
                                ? vm.richEditor.canUndo
                                : vm.undoController.value.canUndo,
                            canRedo: mode == MarkdownEditorMode.edit
                                ? vm.richEditor.canRedo
                                : vm.undoController.value.canRedo,
                            uploading: vm.uploadingImage.value,
                            onUndo: mode == MarkdownEditorMode.edit
                                ? vm.richEditor.undo
                                : vm.undoController.undo,
                            onRedo: mode == MarkdownEditorMode.edit
                                ? vm.richEditor.redo
                                : vm.undoController.redo,
                            onFormat: _format,
                            onPickImages: _pickImages,
                            onPasteImage: _pasteClipboardImage,
                          ),
                        ),
                      Expanded(
                        child: MarkdownEditorShortcuts(
                          onSave: vm.saveNow,
                          onPaste: _handlePasteShortcut,
                          child: _buildEditorBody(mode),
                        ),
                      ),
                      _DocumentFooter(
                        document: document,
                        mode: mode,
                        onCycleMode: _cycleMode,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      }),
    );
  }

  Widget _buildEditorBody(MarkdownEditorMode mode) {
    final vm = viewModel;
    final service = GetIt.instance<MarkdownLibraryService>();
    final compact = MediaQuery.sizeOf(context).width < 600;
    if (mode == MarkdownEditorMode.render) {
      return SingleChildScrollView(
        key: const ValueKey('markdown-render-view'),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? AppTheme.metrics.kSpace16 : scaleW(48),
          vertical: AppTheme.metrics.kSpace24,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: scaleW(860)),
            child: MarkdownRenderer(
              data: vm.controller.text,
              documentId: widget.documentId,
              service: service,
            ),
          ),
        ),
      );
    }
    if (mode == MarkdownEditorMode.source) {
      return Padding(
        key: const ValueKey('markdown-source-view'),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? AppTheme.metrics.kSpace16 : scaleW(44),
          vertical: AppTheme.metrics.kSpace24,
        ),
        child: TextField(
          controller: vm.controller,
          focusNode: _sourceFocus,
          undoController: vm.undoController,
          scrollController: _sourceScroll,
          expands: true,
          maxLines: null,
          minLines: null,
          textAlignVertical: TextAlignVertical.top,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          decoration: InputDecoration(
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            filled: false,
            isCollapsed: true,
            hintText: '直接编辑 Markdown 原文…',
          ),
          style: AppTextStyles.mono(
            context,
            size: AppTheme.metrics.fontSize13,
            color: AppSemantic.of(context).textPrimary,
          ).copyWith(height: 1.7),
        ),
      );
    }
    return KeyedSubtree(
      key: const ValueKey('markdown-editor'),
      child: MarkdownRichEditor(
        controller: vm.richEditor,
        focusNode: vm.editorFocus,
        documentId: widget.documentId,
        service: service,
        padding: EdgeInsets.symmetric(
          horizontal: compact ? AppTheme.metrics.kSpace16 : scaleW(44),
          vertical: AppTheme.metrics.kSpace24,
        ),
      ),
    );
  }

  void _cycleMode() {
    final current = viewModel.mode.value;
    final next = switch (current) {
      MarkdownEditorMode.edit => MarkdownEditorMode.render,
      MarkdownEditorMode.render => MarkdownEditorMode.source,
      MarkdownEditorMode.source => MarkdownEditorMode.edit,
    };
    if (current == MarkdownEditorMode.source &&
        next == MarkdownEditorMode.edit) {
      viewModel.richEditor.setMarkdownFromSource(viewModel.controller.text);
    }
    viewModel.setMode(next);
  }

  void _format(MarkdownFormat format) {
    final vm = viewModel;
    final mode = vm.mode.value;
    switch (format) {
      case MarkdownFormat.heading:
        if (mode == MarkdownEditorMode.edit) {
          vm.richEditor.heading();
        } else {
          vm.insertText('## ', placeholder: '标题', linePrefix: true);
        }
      case MarkdownFormat.bold:
        if (mode == MarkdownEditorMode.edit) {
          vm.richEditor.bold();
        } else {
          vm.insertText('**', suffix: '**', placeholder: '粗体文字');
        }
      case MarkdownFormat.italic:
        if (mode == MarkdownEditorMode.edit) {
          vm.richEditor.italic();
        } else {
          vm.insertText('*', suffix: '*', placeholder: '斜体文字');
        }
      case MarkdownFormat.strikethrough:
        if (mode == MarkdownEditorMode.edit) {
          vm.richEditor.strikethrough();
        } else {
          vm.insertText('~~', suffix: '~~', placeholder: '删除线文字');
        }
      case MarkdownFormat.bullet:
        if (mode == MarkdownEditorMode.edit) {
          vm.richEditor.bulletList();
        } else {
          vm.insertText('- ', placeholder: '列表项', linePrefix: true);
        }
      case MarkdownFormat.numbered:
        if (mode == MarkdownEditorMode.edit) {
          vm.richEditor.numberedList();
        } else {
          vm.insertText('1. ', placeholder: '列表项', linePrefix: true);
        }
      case MarkdownFormat.task:
        if (mode == MarkdownEditorMode.edit) {
          vm.richEditor.task();
        } else {
          vm.insertText('- [ ] ', placeholder: '待办事项', linePrefix: true);
        }
      case MarkdownFormat.quote:
        if (mode == MarkdownEditorMode.edit) {
          vm.richEditor.quote();
        } else {
          vm.insertText('> ', placeholder: '引用内容', linePrefix: true);
        }
      case MarkdownFormat.code:
        if (mode == MarkdownEditorMode.edit) {
          vm.richEditor.code();
        } else {
          vm.insertText('`', suffix: '`', placeholder: 'code');
        }
      case MarkdownFormat.codeBlock:
        if (mode == MarkdownEditorMode.edit) {
          vm.richEditor.codeBlock();
        } else {
          vm.insertText('\n```dart\n', suffix: '\n```\n', placeholder: '// 代码');
        }
      case MarkdownFormat.link:
        if (mode == MarkdownEditorMode.edit) {
          vm.richEditor.link();
        } else {
          vm.insertText('[', suffix: '](https://)', placeholder: '链接文字');
        }
      case MarkdownFormat.table:
        if (mode == MarkdownEditorMode.edit) {
          vm.richEditor.table();
        } else {
          vm.insertText('\n| 列 1 | 列 2 |\n| --- | --- |\n| 内容 | 内容 |\n');
        }
      case MarkdownFormat.image:
        _pickImages();
    }
  }

  Future<void> _pickImages() async {
    try {
      final files = await pickMarkdownAttachments();
      for (final file in files) {
        final path = file.path;
        if (path == null || path.isEmpty) {
          if (mounted) _showImageError('无法读取所选文件，请重新选择');
          continue;
        }
        final ok = await viewModel.uploadAttachmentFile(
          filePath: path,
          fileName: file.name,
        );
        if (!ok && mounted) _showImageError();
      }
    } catch (_) {
      if (mounted) _showImageError();
    }
  }

  Future<void> _handlePasteShortcut() async {
    final bytes = await readClipboardImage();
    if (!mounted) return;
    if (bytes != null && bytes.isNotEmpty) {
      final ok = await viewModel.uploadImageBytes(bytes, 'clipboard.png');
      if (!ok && mounted) _showImageError();
      return;
    }
    // 剪贴板没有图片时不能吞掉文本粘贴，继续交给当前输入框处理。
    final editorState = viewModel.editorFocus.context
        ?.findAncestorStateOfType<EditableTextState>();
    if (editorState != null) {
      await editorState.pasteText(SelectionChangedCause.keyboard);
      return;
    }
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) return;
    viewModel.insertPlainTextAtCursor(text);
  }

  Future<void> _discardDraftAndReload() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('放弃当前草稿？'),
        content: const Text('节点已切换。当前正文尚未保存到新节点，放弃后将载入新节点版本；原节点中的已保存内容不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('保留草稿'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('放弃并载入'),
          ),
        ],
      ),
    );
    if (confirmed == true) await viewModel.discardLocalDraftAndReload();
  }

  Future<void> _pasteClipboardImage() async {
    try {
      final bytes = await readClipboardImage();
      if (bytes == null || bytes.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('剪贴板中没有可读取的图片')));
        }
        return;
      }
      final ok = await viewModel.uploadImageBytes(bytes, 'clipboard.png');
      if (!ok && mounted) _showImageError();
    } catch (_) {
      if (mounted) _showImageError();
    }
  }

  void _showImageError([String? fallback]) {
    final message = viewModel.saveError.value.isEmpty
        ? (fallback ?? '附件读取或上传失败')
        : viewModel.saveError.value;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _rename() async {
    final current = viewModel.document.value;
    if (current == null) return;
    final name = await showMarkdownNameDialog(
      context,
      title: '重命名文档',
      initialValue: current.displayTitle,
      confirmLabel: '保存',
    );
    if (name == null) return;
    await viewModel.renameTitle(name);
  }

  Future<void> _showConflictDialog() async {
    final external = viewModel.externalVersion.value?.content ?? '';
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('文档已有新版本'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('其他客户端保存了内容。为避免覆盖，请先查看外部原文，再选择处理方式。'),
              SizedBox(height: AppTheme.metrics.kSpace12),
              Text('外部版本原文', style: Theme.of(context).textTheme.labelMedium),
              SizedBox(height: AppTheme.metrics.kSpace6),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.34,
                ),
                child: Container(
                  width: double.infinity,
                  padding: EdgeInsets.all(AppTheme.metrics.kSpace12),
                  decoration: BoxDecoration(
                    color: AppSemantic.of(context).surfaceSunken,
                    borderRadius: AppTheme.metrics.radiusControl,
                  ),
                  child: SingleChildScrollView(
                    key: const ValueKey('markdown-conflict-external'),
                    child: SelectableText(
                      external.isEmpty ? '（外部版本为空文档）' : external,
                      style: AppTextStyles.mono(
                        context,
                        size: AppTheme.metrics.fontSize12,
                        color: AppSemantic.of(context).textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, 'copy'),
            child: const Text('我的内容另存副本'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'external'),
            child: const Text('放弃我的修改并使用外部版本'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'cancel'),
            child: const Text('继续编辑'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null || choice == 'cancel') return;
    if (choice == 'external') {
      viewModel.useExternalVersion();
      return;
    }
    if (choice == 'copy') {
      final copy = await viewModel.saveCopyOfLocal();
      if (copy != null && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已另存为新文档')));
        context.pushReplacement(
          '/markdown/document/${Uri.encodeComponent(copy.document.id)}',
        );
      }
    }
  }
}

class _DocumentHeader extends StatelessWidget {
  const _DocumentHeader({
    required this.title,
    required this.status,
    required this.onBack,
    required this.onSave,
    required this.onRename,
  });

  final String title;
  final MarkdownSaveStatus status;
  final VoidCallback onBack;
  final Future<void> Function() onSave;
  final VoidCallback onRename;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Row(
      children: [
        IconButton(
          key: const ValueKey('markdown-document-back'),
          tooltip: '返回文档库',
          onPressed: onBack,
          icon: const Icon(Icons.arrow_back),
        ),
        SizedBox(width: m.kSpace8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: onRename,
                borderRadius: m.radiusControl,
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: scaleW(2)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      SizedBox(width: m.kSpace4),
                      Icon(Icons.edit_outlined, size: scaleW(14)),
                    ],
                  ),
                ),
              ),
              SizedBox(height: scaleW(2)),
              _SaveStatusLabel(status: status),
            ],
          ),
        ),
        FilledButton.icon(
          key: const ValueKey('markdown-save'),
          onPressed: status == MarkdownSaveStatus.saving ? null : onSave,
          icon: status == MarkdownSaveStatus.saving
              ? SizedBox(
                  width: scaleW(15),
                  height: scaleW(15),
                  child: const CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.check, size: 18),
          label: const Text('保存'),
        ),
      ],
    );
  }
}

class _SaveStatusLabel extends StatelessWidget {
  const _SaveStatusLabel({required this.status});
  final MarkdownSaveStatus status;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final (text, color) = switch (status) {
      MarkdownSaveStatus.idle => ('正在读取', s.textTertiary),
      MarkdownSaveStatus.dirty => ('有未保存修改', s.warning.color),
      MarkdownSaveStatus.saving => ('正在保存…', s.textSecondary),
      MarkdownSaveStatus.saved => ('所有修改已保存', s.success.color),
      MarkdownSaveStatus.failed => ('保存失败', s.danger.color),
      MarkdownSaveStatus.conflict => ('存在版本冲突', s.danger.color),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: scaleW(6),
          height: scaleW(6),
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        SizedBox(width: AppTheme.metrics.kSpace6),
        Text(
          text,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color),
        ),
      ],
    );
  }
}

class _VaultUnlockPanel extends StatefulWidget {
  const _VaultUnlockPanel({
    required this.error,
    required this.unlocking,
    required this.onBack,
    required this.onSubmit,
  });

  final String error;
  final bool unlocking;
  final VoidCallback onBack;
  final Future<bool> Function(String password) onSubmit;

  @override
  State<_VaultUnlockPanel> createState() => _VaultUnlockPanelState();
}

class _VaultUnlockPanelState extends State<_VaultUnlockPanel> {
  final _controller = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_controller.text.isEmpty || widget.unlocking) return;
    await widget.onSubmit(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.all(m.kSpace24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lock_outline, size: scaleW(42), color: s.accentText),
              SizedBox(height: m.kSpace16),
              Text('文档已加密', style: Theme.of(context).textTheme.titleMedium),
              SizedBox(height: m.kSpace8),
              Text(
                '输入所属文件夹的密码以解密正文和附件。密码无法找回；节点重启后需要重新解锁。',
                textAlign: TextAlign.center,
                style: TextStyle(color: s.textSecondary, height: 1.6),
              ),
              SizedBox(height: m.kSpace20),
              TextField(
                key: const ValueKey('markdown-document-unlock-password'),
                controller: _controller,
                autofocus: true,
                obscureText: _obscure,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: '文件夹密码',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    tooltip: _obscure ? '显示密码' : '隐藏密码',
                    onPressed: () => setState(() => _obscure = !_obscure),
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
              ),
              if (widget.error.isNotEmpty) ...[
                SizedBox(height: m.kSpace10),
                Text(
                  widget.error,
                  key: const ValueKey('markdown-document-unlock-error'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              SizedBox(height: m.kSpace20),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: m.kSpace12,
                children: [
                  OutlinedButton(
                    onPressed: widget.unlocking ? null : widget.onBack,
                    child: const Text('返回文档库'),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('markdown-document-unlock-submit'),
                    onPressed: widget.unlocking ? null : _submit,
                    icon: widget.unlocking
                        ? SizedBox(
                            width: scaleW(16),
                            height: scaleW(16),
                            child: const CircularProgressIndicator(
                              strokeWidth: 2,
                            ),
                          )
                        : const Icon(Icons.lock_open),
                    label: Text(widget.unlocking ? '解锁中…' : '解锁'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DocumentFooter extends StatelessWidget {
  const _DocumentFooter({
    required this.document,
    required this.mode,
    required this.onCycleMode,
  });

  final MarkdownDocument document;
  final MarkdownEditorMode mode;
  final VoidCallback onCycleMode;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return Container(
      height: scaleW(30),
      padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace16),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: s.hairline)),
      ),
      child: Row(
        children: [
          Text(
            'v${document.version}',
            style: AppTextStyles.mono(
              context,
              size: AppTheme.metrics.fontSize11,
              color: s.textTertiary,
            ),
          ),
          const Spacer(),
          Tooltip(
            message: switch (mode) {
              MarkdownEditorMode.edit => '编辑模式，点击切换到渲染',
              MarkdownEditorMode.render => '渲染模式，点击切换到源码',
              MarkdownEditorMode.source => '源码模式，点击切换到编辑',
            },
            child: TextButton.icon(
              key: const ValueKey('markdown-mode-button'),
              onPressed: onCycleMode,
              style: TextButton.styleFrom(
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                visualDensity: VisualDensity.compact,
              ),
              icon: Icon(switch (mode) {
                MarkdownEditorMode.edit => Icons.edit_outlined,
                MarkdownEditorMode.render => Icons.visibility_outlined,
                MarkdownEditorMode.source => Icons.code,
              }, size: 13),
              label: Text(switch (mode) {
                MarkdownEditorMode.edit => '编辑',
                MarkdownEditorMode.render => '渲染',
                MarkdownEditorMode.source => '源码',
              }, style: Theme.of(context).textTheme.labelSmall),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            mode == MarkdownEditorMode.render
                ? '渲染模式 · 点击切换到源码'
                : 'Markdown · UTF-8',
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: s.textTertiary),
          ),
        ],
      ),
    );
  }
}

class _ImageUploadingBar extends StatelessWidget {
  const _ImageUploadingBar({required this.fileName});

  final String fileName;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return Container(
      key: const ValueKey('markdown-image-uploading'),
      margin: EdgeInsets.only(top: AppTheme.metrics.kSpace8),
      padding: EdgeInsets.symmetric(
        horizontal: AppTheme.metrics.kSpace12,
        vertical: AppTheme.metrics.kSpace8,
      ),
      decoration: BoxDecoration(
        color: s.accentContainer,
        borderRadius: AppTheme.metrics.radiusControl,
      ),
      child: Row(
        children: [
          SizedBox(
            width: scaleW(14),
            height: scaleW(14),
            child: const CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: AppTheme.metrics.kSpace8),
          Expanded(
            child: Text(
              '正在上传附件${fileName.isEmpty ? '' : '：$fileName'}，成功后才会插入正文',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _NodeChangedBar extends StatelessWidget {
  const _NodeChangedBar({required this.onDiscard});

  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: EdgeInsets.only(top: AppTheme.metrics.kSpace8),
      padding: EdgeInsets.symmetric(
        horizontal: AppTheme.metrics.kSpace12,
        vertical: AppTheme.metrics.kSpace4,
      ),
      decoration: BoxDecoration(
        color: AppSemantic.of(context).warning.container,
        borderRadius: AppTheme.metrics.radiusControl,
      ),
      child: Row(
        children: [
          const Expanded(child: Text('节点已切换，当前草稿未保存到新节点。')),
          TextButton(onPressed: onDiscard, child: const Text('放弃草稿并重载')),
        ],
      ),
    );
  }
}

class _SaveErrorBar extends StatelessWidget {
  const _SaveErrorBar({
    required this.message,
    required this.conflict,
    required this.onRetry,
    required this.onResolve,
  });

  final String message;
  final bool conflict;
  final VoidCallback onRetry;
  final VoidCallback onResolve;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: EdgeInsets.only(top: AppTheme.metrics.kSpace8),
      padding: EdgeInsets.symmetric(
        horizontal: AppTheme.metrics.kSpace12,
        vertical: AppTheme.metrics.kSpace4,
      ),
      decoration: BoxDecoration(
        color: AppSemantic.of(context).danger.onContainer,
        borderRadius: AppTheme.metrics.radiusControl,
      ),
      child: Row(
        children: [
          Expanded(child: Text(message)),
          TextButton(
            onPressed: conflict ? onResolve : onRetry,
            child: Text(conflict ? '处理冲突' : '重试'),
          ),
        ],
      ),
    );
  }
}
