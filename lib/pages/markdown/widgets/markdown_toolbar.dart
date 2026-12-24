import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:pasteboard/pasteboard.dart';

import '../../../core/theme/app_semantics.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/size_utils.dart';

class MarkdownToolbar extends StatelessWidget {
  const MarkdownToolbar({
    super.key,
    required this.onFormat,
    required this.onPickImages,
    required this.onPasteImage,
    required this.onUndo,
    required this.onRedo,
    required this.canUndo,
    required this.canRedo,
    required this.uploading,
    this.uploadProgress = 0,
  });

  final void Function(MarkdownFormat format) onFormat;
  final VoidCallback onPickImages;
  final VoidCallback onPasteImage;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final bool canUndo;
  final bool canRedo;
  final bool uploading;
  final double uploadProgress;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final items = <Widget>[
      _ToolButton(
        key: const ValueKey('markdown-undo'),
        tooltip: '撤销',
        icon: Icons.undo,
        onPressed: canUndo ? onUndo : null,
      ),
      _ToolButton(
        key: const ValueKey('markdown-redo'),
        tooltip: '重做',
        icon: Icons.redo,
        onPressed: canRedo ? onRedo : null,
      ),
      const _ToolbarDivider(),
      for (final format in MarkdownFormat.values)
        if (format != MarkdownFormat.image)
          _ToolButton(
            key: ValueKey('markdown-format-${format.name}'),
            tooltip: format.label,
            icon: format.icon,
            onPressed: () => onFormat(format),
          ),
      const _ToolbarDivider(),
      _ToolButton(
        key: const ValueKey('markdown-pick-image'),
        tooltip: '上传图片或任意附件',
        icon: Icons.attach_file,
        onPressed: uploading ? null : onPickImages,
      ),
      _ToolButton(
        key: const ValueKey('markdown-paste-image'),
        tooltip: '读取剪贴板图片',
        icon: Icons.content_paste,
        onPressed: uploading ? null : onPasteImage,
      ),
      if (uploading)
        Padding(
          padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: scaleW(16),
                height: scaleW(16),
                child: CircularProgressIndicator(
                  strokeWidth: AppTheme.metrics.strokeRegular,
                ),
              ),
              SizedBox(width: AppTheme.metrics.kSpace4),
              Text(
                '${(uploadProgress.clamp(0.0, 1.0) * 100).round()}%',
                key: const ValueKey('markdown-toolbar-upload-percent'),
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
        ),
    ];

    return Container(
      key: const ValueKey('markdown-toolbar'),
      width: double.infinity,
      decoration: BoxDecoration(
        color: s.surfaceSunken.withValues(alpha: 0.55),
        border: Border(bottom: BorderSide(color: s.hairline)),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: AppTheme.metrics.kSpace12,
          vertical: AppTheme.metrics.kSpace4,
        ),
        child: Wrap(
          alignment: WrapAlignment.start,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppTheme.metrics.kSpace2,
          runSpacing: AppTheme.metrics.kSpace2,
          children: items,
        ),
      ),
    );
  }
}

enum MarkdownFormat {
  heading('标题', Icons.title),
  bold('粗体', Icons.format_bold),
  italic('斜体', Icons.format_italic),
  strikethrough('删除线', Icons.format_strikethrough),
  bullet('无序列表', Icons.format_list_bulleted),
  numbered('有序列表', Icons.format_list_numbered),
  task('任务列表', Icons.check_box_outlined),
  quote('引用', Icons.format_quote),
  code('行内代码', Icons.code),
  codeBlock('代码块', Icons.data_object),
  link('链接', Icons.link),
  table('表格', Icons.table_chart_outlined),
  image('图片', Icons.image_outlined);

  const MarkdownFormat(this.label, this.icon);
  final String label;
  final IconData icon;
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: onPressed,
        icon: Icon(icon, size: scaleW(18)),
        visualDensity: VisualDensity.compact,
        constraints: BoxConstraints.tightFor(
          width: scaleW(34),
          height: scaleW(34),
        ),
        padding: EdgeInsets.zero,
      ),
    );
  }
}

class _ToolbarDivider extends StatelessWidget {
  const _ToolbarDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: scaleW(1),
      height: scaleW(20),
      margin: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace4),
      color: AppSemantic.of(context).hairline,
    );
  }
}

Future<Uint8List?> readClipboardImage() => Pasteboard.image;

Future<List<PlatformFile>> pickMarkdownAttachments() async {
  final result = await FilePicker.platform.pickFiles(
    type: FileType.any,
    allowMultiple: true,
    // 大图片/视频/压缩包不能整文件读入内存，上传按 path 分块读取。
    withData: false,
  );
  return result?.files ?? const [];
}

class MarkdownEditorShortcuts extends StatelessWidget {
  const MarkdownEditorShortcuts({
    super.key,
    required this.child,
    required this.onSave,
    required this.onPaste,
  });

  final Widget child;
  final VoidCallback onSave;
  final VoidCallback onPaste;

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): onSave,
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): onSave,
        const SingleActivator(LogicalKeyboardKey.keyV, meta: true): onPaste,
        const SingleActivator(LogicalKeyboardKey.keyV, control: true): onPaste,
      },
      child: child,
    );
  }
}
