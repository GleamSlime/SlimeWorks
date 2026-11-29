import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:slime_works/core/services/novel_annotation.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/view_models/novel_annotation_controller.dart';

Widget readerTextContextMenu(
  BuildContext context,
  EditableTextState state,
  NovelAnnotationController controller,
) {
  return AdaptiveTextSelectionToolbar.buttonItems(
    buttonItems: _menuItems(context, state.contextMenuButtonItems, controller),
    anchors: state.contextMenuAnchors,
  );
}

Widget readerRegionContextMenu(
  BuildContext context,
  SelectableRegionState state,
  NovelAnnotationController controller,
) {
  return AdaptiveTextSelectionToolbar.buttonItems(
    buttonItems: _menuItems(context, state.contextMenuButtonItems, controller),
    anchors: state.contextMenuAnchors,
  );
}

List<ContextMenuButtonItem> _menuItems(
  BuildContext context,
  List<ContextMenuButtonItem> defaults,
  NovelAnnotationController controller,
) {
  final items = <ContextMenuButtonItem>[];
  final selection = controller.pendingSelection;
  if (selection != null) {
    items.addAll(<ContextMenuButtonItem>[
      ContextMenuButtonItem(
        label: '书签',
        onPressed: () => _runAction(context, controller.createBookmark),
      ),
      for (
        var index = 0;
        index < ReaderAnnotationColors.palette.length;
        index++
      )
        ContextMenuButtonItem(
          label: '${ReaderAnnotationColors.names[index]}划线',
          onPressed: () => _runAction(
            context,
            () => controller.createHighlight(
              ReaderAnnotationColors.palette[index].toARGB32(),
            ),
          ),
        ),
      ContextMenuButtonItem(
        label: '写想法',
        onPressed: () => unawaited(_createThought(context, controller)),
      ),
      ContextMenuButtonItem(
        label: '复制',
        onPressed: () =>
            Clipboard.setData(ClipboardData(text: selection.quote)),
      ),
    ]);
  } else {
    items.addAll(
      defaults.where(
        (item) =>
            item.type == ContextMenuButtonType.copy ||
            item.type == ContextMenuButtonType.selectAll,
      ),
    );
  }
  return items;
}

Future<void> _createThought(
  BuildContext context,
  NovelAnnotationController controller,
) async {
  final result = await showDialog<_ThoughtResult>(
    context: context,
    builder: (_) => const _ThoughtDialog(),
  );
  if (result == null || !context.mounted) return;
  await _runAction(
    context,
    () => controller.createThought(color: result.color, note: result.note),
  );
}

Future<void> _runAction(
  BuildContext context,
  Future<Object?> Function() action,
) async {
  try {
    await action();
  } catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('操作失败：$error')));
  }
}

class _ThoughtResult {
  final int color;
  final String note;

  const _ThoughtResult(this.color, this.note);
}

class _ThoughtDialog extends StatefulWidget {
  const _ThoughtDialog();

  @override
  State<_ThoughtDialog> createState() => _ThoughtDialogState();
}

class _ThoughtDialogState extends State<_ThoughtDialog> {
  final TextEditingController _note = TextEditingController();
  int _color = ReaderAnnotationColors.palette.first.toARGB32();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('写想法'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _note,
            autofocus: true,
            minLines: 3,
            maxLines: 6,
            decoration: const InputDecoration(
              hintText: '记录选中文字的想法',
              border: OutlineInputBorder(),
            ),
          ),
          SizedBox(height: AppTheme.metrics.kSpace12),
          Wrap(
            spacing: AppTheme.metrics.kSpace8,
            children: [
              for (final color in ReaderAnnotationColors.palette)
                GestureDetector(
                  onTap: () => setState(() => _color = color.toARGB32()),
                  child: Container(
                    width: AppTheme.metrics.kSpace24,
                    height: AppTheme.metrics.kSpace24,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _color == color.toARGB32()
                            ? Theme.of(context).colorScheme.primary
                            : Colors.transparent,
                        width: 2,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            final note = _note.text.trim();
            if (note.isEmpty) return;
            Navigator.of(context).pop(_ThoughtResult(_color, note));
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}
