import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_text_field.dart';

Future<String?> showMarkdownNameDialog(
  BuildContext context, {
  required String title,
  String initialValue = '',
  String confirmLabel = '创建',
  String hint = '输入名称',
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _MarkdownNameDialog(
      title: title,
      initialValue: initialValue,
      confirmLabel: confirmLabel,
      hint: hint,
    ),
  );
}

class _MarkdownNameDialog extends StatefulWidget {
  const _MarkdownNameDialog({
    required this.title,
    required this.initialValue,
    required this.confirmLabel,
    required this.hint,
  });

  final String title;
  final String initialValue;
  final String confirmLabel;
  final String hint;

  @override
  State<_MarkdownNameDialog> createState() => _MarkdownNameDialogState();
}

class _MarkdownNameDialogState extends State<_MarkdownNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: AppTextField(
          controller: _controller,
          autofocus: true,
          decoration: InputDecoration(hintText: widget.hint),
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

Future<bool> showMarkdownConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = '删除',
}) async {
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: SizedBox(width: 420, child: Text(message)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(confirmLabel),
            ),
          ],
        ),
      ) ??
      false;
}

Future<String?> showMarkdownMoveDialog(
  BuildContext context, {
  required String title,
  required List<MarkdownFolderOption> folders,
  required String currentParentId,
}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _MarkdownMoveDialog(
      title: title,
      folders: folders,
      currentParentId: currentParentId,
    ),
  );
}

class MarkdownFolderOption {
  const MarkdownFolderOption({required this.id, required this.label});
  final String id;
  final String label;
}

class _MarkdownMoveDialog extends StatefulWidget {
  const _MarkdownMoveDialog({
    required this.title,
    required this.folders,
    required this.currentParentId,
  });

  final String title;
  final List<MarkdownFolderOption> folders;
  final String currentParentId;

  @override
  State<_MarkdownMoveDialog> createState() => _MarkdownMoveDialogState();
}

class _MarkdownMoveDialogState extends State<_MarkdownMoveDialog> {
  late String _selected = widget.currentParentId;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final options = [
      const MarkdownFolderOption(id: '', label: '根目录'),
      ...widget.folders,
    ];
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 380),
          child: RadioGroup<String>(
            groupValue: _selected,
            onChanged: (value) {
              if (value != null) setState(() => _selected = value);
            },
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final folder in options)
                  RadioListTile<String>(
                    value: folder.id,
                    title: Text(folder.label),
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                  ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_selected),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: m.kSpace8),
            child: const Text('移动到这里'),
          ),
        ),
      ],
    );
  }
}
