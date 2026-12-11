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
import '../../core/widgets/app_text_field.dart';
import '../../components/icons/draw_icon.dart';
import '../../components/icons/stroke_icons.g.dart';
import '../../view_models/markdown/markdown_document_viewmodel.dart';
import 'models/markdown_models.dart';
import 'widgets/markdown_dialogs.dart';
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

  final ScrollController _editScroll = ScrollController();
  bool _leaving = false;

  @override
  void dispose() {
    _editScroll.dispose();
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
                            onPressed: vm.loadDocument,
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
                      _ViewSwitcher(mode: mode, onChanged: vm.setMode),
                      if (mode == MarkdownEditorMode.edit)
                        ListenableBuilder(
                          listenable: vm.undoController,
                          builder: (context, _) => MarkdownToolbar(
                            canUndo: vm.undoController.value.canUndo,
                            canRedo: vm.undoController.value.canRedo,
                            uploading: vm.uploadingImage.value,
                            onUndo: vm.undoController.undo,
                            onRedo: vm.undoController.redo,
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
                      _DocumentFooter(document: document, mode: mode),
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
      return SingleChildScrollView(
        key: const ValueKey('markdown-source-view'),
        padding: EdgeInsets.all(AppTheme.metrics.kSpace20),
        child: SelectableText(
          vm.controller.text,
          style: AppTextStyles.mono(
            context,
            size: AppTheme.metrics.fontSize13,
            color: AppSemantic.of(context).textPrimary,
          ).copyWith(height: 1.7),
        ),
      );
    }
    return AppTextField(
      key: const ValueKey('markdown-editor'),
      controller: vm.controller,
      focusNode: vm.editorFocus,
      undoController: vm.undoController,
      contentInsertionConfiguration: ContentInsertionConfiguration(
        allowedMimeTypes: const [
          'image/png',
          'image/jpeg',
          'image/gif',
          'image/webp',
        ],
        onContentInserted: (content) {
          final bytes = content.data;
          if (bytes == null || bytes.isEmpty) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('无法读取键盘图片，请改用工具栏选择图片')),
              );
            }
            return;
          }
          final extension = switch (content.mimeType) {
            'image/jpeg' => 'jpg',
            'image/gif' => 'gif',
            'image/webp' => 'webp',
            _ => 'png',
          };
          unawaited(
            viewModel.uploadImageBytes(bytes, 'keyboard.$extension').then((ok) {
              if (!ok && mounted) _showImageError();
            }),
          );
        },
      ),
      scrollController: _editScroll,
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
        contentPadding: EdgeInsets.symmetric(
          horizontal: compact ? AppTheme.metrics.kSpace16 : scaleW(44),
          vertical: AppTheme.metrics.kSpace24,
        ),
        hintText: '从第一行开始记录…\n\n支持 Markdown 语法，粘贴图片即可上传。',
      ),
      style: AppTextStyles.role(
        context,
        fontSize: AppTheme.metrics.fontSize14,
        color: AppSemantic.of(context).textPrimary,
        height: 1.75,
      ),
    );
  }

  void _format(MarkdownFormat format) {
    final vm = viewModel;
    switch (format) {
      case MarkdownFormat.heading:
        vm.insertText('## ', placeholder: '标题', linePrefix: true);
      case MarkdownFormat.bold:
        vm.insertText('**', suffix: '**', placeholder: '粗体文字');
      case MarkdownFormat.italic:
        vm.insertText('*', suffix: '*', placeholder: '斜体文字');
      case MarkdownFormat.strikethrough:
        vm.insertText('~~', suffix: '~~', placeholder: '删除线文字');
      case MarkdownFormat.bullet:
        vm.insertText('- ', placeholder: '列表项', linePrefix: true);
      case MarkdownFormat.numbered:
        vm.insertText('1. ', placeholder: '列表项', linePrefix: true);
      case MarkdownFormat.task:
        vm.insertText('- [ ] ', placeholder: '待办事项', linePrefix: true);
      case MarkdownFormat.quote:
        vm.insertText('> ', placeholder: '引用内容', linePrefix: true);
      case MarkdownFormat.code:
        vm.insertText('`', suffix: '`', placeholder: 'code');
      case MarkdownFormat.codeBlock:
        vm.insertText('\n```dart\n', suffix: '\n```\n', placeholder: '// 代码');
      case MarkdownFormat.link:
        vm.insertText('[', suffix: '](https://)', placeholder: '链接文字');
      case MarkdownFormat.table:
        vm.insertText('\n| 列 1 | 列 2 |\n| --- | --- |\n| 内容 | 内容 |\n');
      case MarkdownFormat.image:
        _pickImages();
    }
  }

  Future<void> _pickImages() async {
    try {
      final files = await pickMarkdownImages();
      for (final file in files) {
        final bytes = file.bytes;
        if (bytes == null) continue;
        final ok = await viewModel.uploadImageBytes(
          Uint8List.fromList(bytes),
          file.name,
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

  void _showImageError() {
    final message = viewModel.saveError.value.isEmpty
        ? '图片读取或上传失败'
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

class _ViewSwitcher extends StatelessWidget {
  const _ViewSwitcher({required this.mode, required this.onChanged});

  final MarkdownEditorMode mode;
  final ValueChanged<MarkdownEditorMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace16,
        vertical: m.kSpace8,
      ),
      child: Row(
        children: [
          const Spacer(),
          SegmentedButton<MarkdownEditorMode>(
            segments: const [
              ButtonSegment(
                value: MarkdownEditorMode.edit,
                icon: Icon(Icons.edit_outlined),
                label: Text('编辑'),
              ),
              ButtonSegment(
                value: MarkdownEditorMode.render,
                icon: Icon(Icons.visibility_outlined),
                label: Text('渲染'),
              ),
              ButtonSegment(
                value: MarkdownEditorMode.source,
                icon: Icon(Icons.code),
                label: Text('源码'),
              ),
            ],
            selected: {mode},
            showSelectedIcon: false,
            onSelectionChanged: (selection) => onChanged(selection.first),
          ),
        ],
      ),
    );
  }
}

class _DocumentFooter extends StatelessWidget {
  const _DocumentFooter({required this.document, required this.mode});

  final MarkdownDocument document;
  final MarkdownEditorMode mode;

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
          Text(
            mode == MarkdownEditorMode.render ? '阅读模式' : 'Markdown · UTF-8',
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
              '正在上传图片${fileName.isEmpty ? '' : '：$fileName'}，成功后才会插入正文',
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
