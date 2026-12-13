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

class MarkdownPasswordResult {
  const MarkdownPasswordResult(this.password);
  final String password;
}

Future<MarkdownPasswordResult?> showMarkdownPasswordDialog(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  bool requireConfirmation = false,
  String description = '',
  Future<String?> Function(String password)? onValidate,
}) {
  return showDialog<MarkdownPasswordResult>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _MarkdownPasswordDialog(
      title: title,
      confirmLabel: confirmLabel,
      requireConfirmation: requireConfirmation,
      description: description,
      onValidate: onValidate,
    ),
  );
}

class _MarkdownPasswordDialog extends StatefulWidget {
  const _MarkdownPasswordDialog({
    required this.title,
    required this.confirmLabel,
    required this.requireConfirmation,
    required this.description,
    this.onValidate,
  });

  final String title;
  final String confirmLabel;
  final bool requireConfirmation;
  final String description;
  final Future<String?> Function(String password)? onValidate;

  @override
  State<_MarkdownPasswordDialog> createState() =>
      _MarkdownPasswordDialogState();
}

class _MarkdownPasswordDialogState extends State<_MarkdownPasswordDialog> {
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  String? _error;
  bool _obscure = true;
  bool _submitting = false;

  @override
  void dispose() {
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final password = _passwordController.text;
    if (password.isEmpty) {
      setState(() => _error = '请输入密码');
      return;
    }
    if (password.length > 1024) {
      setState(() => _error = '密码过长（最多 1024 个字符）');
      return;
    }
    if (widget.requireConfirmation && password != _confirmController.text) {
      setState(() => _error = '两次输入的密码不一致');
      return;
    }
    final validator = widget.onValidate;
    if (validator != null) {
      setState(() {
        _submitting = true;
        _error = null;
      });
      final error = await validator(password);
      if (!mounted) return;
      setState(() => _submitting = false);
      if (error != null) {
        setState(() => _error = error);
        return;
      }
    }
    if (mounted) {
      Navigator.of(context).pop(MarkdownPasswordResult(password));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 430,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.description,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            AppTextField(
              key: const ValueKey('markdown-vault-password'),
              controller: _passwordController,
              autofocus: true,
              obscureText: _obscure,
              decoration: InputDecoration(
                labelText: '密码',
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
              textInputAction: widget.requireConfirmation
                  ? TextInputAction.next
                  : TextInputAction.done,
              onSubmitted: (_) {
                if (!widget.requireConfirmation) _submit();
              },
            ),
            if (widget.requireConfirmation) ...[
              const SizedBox(height: 12),
              AppTextField(
                key: const ValueKey('markdown-vault-password-confirm'),
                controller: _confirmController,
                obscureText: _obscure,
                decoration: const InputDecoration(labelText: '确认密码'),
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                key: const ValueKey('markdown-vault-password-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('markdown-vault-password-submit'),
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(widget.confirmLabel),
        ),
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
