import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/services/novel_annotation.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/view_models/novel_annotation_controller.dart';

Future<void> showReaderAnnotationDetail(
  BuildContext context, {
  required NovelAnnotation annotation,
  required NovelAnnotationController controller,
}) => showDialog<void>(
  context: context,
  builder: (context) =>
      _AnnotationDetailDialog(annotation: annotation, controller: controller),
);

Future<void> showReaderAnnotationPanel(
  BuildContext context, {
  required NovelAnnotationController controller,
  required String Function(int chapterIndex) chapterTitle,
  required Future<void> Function(NovelAnnotation annotation) onJump,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => ReaderAnnotationPanel(
      controller: controller,
      chapterTitle: chapterTitle,
      onJump: onJump,
    ),
  );
}

class ReaderAnnotationPanel extends StatefulWidget {
  final NovelAnnotationController controller;
  final String Function(int chapterIndex) chapterTitle;
  final Future<void> Function(NovelAnnotation annotation) onJump;

  const ReaderAnnotationPanel({
    super.key,
    required this.controller,
    required this.chapterTitle,
    required this.onJump,
  });

  @override
  State<ReaderAnnotationPanel> createState() => _ReaderAnnotationPanelState();
}

class _ReaderAnnotationPanelState extends State<ReaderAnnotationPanel> {
  NovelAnnotationKind? _filter;

  @override
  void initState() {
    super.initState();
    unawaited(widget.controller.load().catchError((Object _) {}));
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.72,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                m.kSpace16,
                0,
                m.kSpace16,
                m.kSpace8,
              ),
              child: Row(
                children: [
                  Text('书签与批注', style: AppTextStyles.sectionTitle(context)),
                  const Spacer(),
                  Obx(
                    () => Text(
                      '${widget.controller.count} 条',
                      style: AppTextStyles.caption(context),
                    ),
                  ),
                ],
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: m.kSpace16),
              child: Row(
                children: [
                  FilterChip(
                    label: const Text('全部'),
                    selected: _filter == null,
                    onSelected: (_) => setState(() => _filter = null),
                  ),
                  for (final kind in NovelAnnotationKind.values) ...[
                    SizedBox(width: m.kSpace8),
                    FilterChip(
                      label: Text(kind.label),
                      selected: _filter == kind,
                      onSelected: (_) => setState(() => _filter = kind),
                    ),
                  ],
                ],
              ),
            ),
            SizedBox(height: m.kSpace8),
            Expanded(
              child: Obx(() {
                if (widget.controller.isLoading.value) {
                  return const Center(child: CircularProgressIndicator());
                }
                final error = widget.controller.errorMessage.value;
                if (error.isNotEmpty) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('加载失败：$error'),
                        SizedBox(height: m.kSpace8),
                        FilledButton(
                          onPressed: widget.controller.load,
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  );
                }
                final items = widget.controller.annotations
                    .where(
                      (annotation) =>
                          _filter == null || annotation.kind == _filter,
                    )
                    .toList();
                if (items.isEmpty) {
                  return const Center(child: Text('还没有书签或批注，选择正文即可添加'));
                }
                return ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) => _AnnotationTile(
                    annotation: items[index],
                    chapterTitle: widget.chapterTitle(
                      items[index].chapterIndex,
                    ),
                    enabled: !widget.controller.isWorking.value,
                    onJump: () async {
                      Navigator.of(context).pop();
                      await widget.onJump(items[index]);
                    },
                    onDelete: () => _delete(items[index]),
                    onEditThought: () => _editThought(items[index]),
                    onChangeColor: (color) => _changeColor(items[index], color),
                  ),
                );
              }),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _delete(NovelAnnotation annotation) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除${annotation.kind.label}？'),
        content: Text(annotation.quote),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() => widget.controller.delete(annotation.id));
  }

  Future<void> _editThought(NovelAnnotation annotation) async {
    final note = await showDialog<String>(
      context: context,
      builder: (context) => _EditThoughtDialog(note: annotation.note ?? ''),
    );
    if (note == null || note.isEmpty || !mounted) return;
    await _run(
      () => widget.controller.updateThought(
        annotationId: annotation.id,
        note: note,
      ),
    );
  }

  Future<void> _changeColor(NovelAnnotation annotation, int color) async {
    await _run(
      () => widget.controller.updateColor(
        annotationId: annotation.id,
        color: color,
      ),
    );
  }

  Future<void> _run(Future<Object?> Function() action) async {
    try {
      await action();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('操作失败：$error')));
    }
  }
}

class _EditThoughtDialog extends StatefulWidget {
  final String note;

  const _EditThoughtDialog({required this.note});

  @override
  State<_EditThoughtDialog> createState() => _EditThoughtDialogState();
}

class _EditThoughtDialogState extends State<_EditThoughtDialog> {
  late final TextEditingController _noteController = TextEditingController(
    text: widget.note,
  );

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('编辑想法'),
      content: TextField(
        controller: _noteController,
        autofocus: true,
        minLines: 3,
        maxLines: 8,
        decoration: const InputDecoration(border: OutlineInputBorder()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(context).pop(_noteController.text.trim()),
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _AnnotationDetailDialog extends StatefulWidget {
  final NovelAnnotation annotation;
  final NovelAnnotationController controller;

  const _AnnotationDetailDialog({
    required this.annotation,
    required this.controller,
  });

  @override
  State<_AnnotationDetailDialog> createState() =>
      _AnnotationDetailDialogState();
}

class _AnnotationDetailDialogState extends State<_AnnotationDetailDialog> {
  late NovelAnnotation _annotation = widget.annotation;

  Future<void> _edit() async {
    final note = await showDialog<String>(
      context: context,
      builder: (context) => _EditThoughtDialog(note: _annotation.note ?? ''),
    );
    if (note == null || note.isEmpty || !mounted) return;
    try {
      _annotation = await widget.controller.updateThought(
        annotationId: _annotation.id,
        note: note,
      );
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('操作失败：$error')));
      }
    }
  }

  Future<void> _delete() async {
    try {
      await widget.controller.delete(_annotation.id);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('操作失败：$error')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(_annotation.kind.label),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_annotation.quote),
          if (_annotation.note?.trim().isNotEmpty ?? false) ...[
            const SizedBox(height: 12),
            Text(_annotation.note!.trim()),
          ],
          if (_annotation.kind != NovelAnnotationKind.bookmark) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                for (var i = 0; i < ReaderAnnotationColors.palette.length; i++)
                  GestureDetector(
                    onTap: () async {
                      try {
                        _annotation = await widget.controller.updateColor(
                          annotationId: _annotation.id,
                          color: ReaderAnnotationColors.palette[i].toARGB32(),
                        );
                        if (mounted) setState(() {});
                      } catch (error) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(
                          context,
                        ).showSnackBar(SnackBar(content: Text('操作失败：$error')));
                      }
                    },
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: ReaderAnnotationColors.palette[i],
                        shape: BoxShape.circle,
                        border: Border.all(
                          color:
                              _annotation.color ==
                                  ReaderAnnotationColors.palette[i].toARGB32()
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
        ],
      ),
    ),
    actions: [
      if (_annotation.kind == NovelAnnotationKind.thought)
        TextButton(onPressed: _edit, child: const Text('编辑想法')),
      TextButton(onPressed: _delete, child: const Text('删除')),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('关闭'),
      ),
    ],
  );
}

class _AnnotationTile extends StatelessWidget {
  final NovelAnnotation annotation;
  final String chapterTitle;
  final bool enabled;
  final VoidCallback onJump;
  final VoidCallback onDelete;
  final VoidCallback onEditThought;
  final ValueChanged<int> onChangeColor;

  const _AnnotationTile({
    required this.annotation,
    required this.chapterTitle,
    required this.enabled,
    required this.onJump,
    required this.onDelete,
    required this.onEditThought,
    required this.onChangeColor,
  });

  @override
  Widget build(BuildContext context) {
    final note = annotation.note?.trim() ?? '';
    return ListTile(
      enabled: enabled,
      leading: CircleAvatar(
        backgroundColor: Color(annotation.color),
        child: DrawIcon(switch (annotation.kind) {
          NovelAnnotationKind.bookmark => StrokeIcons.bookmark,
          NovelAnnotationKind.highlight => StrokeIcons.edit,
          NovelAnnotationKind.thought => StrokeIcons.note,
        }, size: AppTheme.metrics.iconSize20),
      ),
      title: Text(
        annotation.quote,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${annotation.kind.label} · $chapterTitle'),
          if (note.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: AppTheme.metrics.kSpace4),
              child: Text(note, maxLines: 4, overflow: TextOverflow.ellipsis),
            ),
        ],
      ),
      onTap: onJump,
      trailing: PopupMenuButton<String>(
        enabled: enabled,
        onSelected: (value) {
          if (value == 'delete') {
            onDelete();
          } else if (value == 'edit') {
            onEditThought();
          } else if (value.startsWith('color:')) {
            final index = int.parse(value.substring(6));
            onChangeColor(ReaderAnnotationColors.palette[index].toARGB32());
          }
        },
        itemBuilder: (_) => [
          if (annotation.kind == NovelAnnotationKind.thought)
            const PopupMenuItem(value: 'edit', child: Text('编辑想法')),
          if (annotation.kind != NovelAnnotationKind.bookmark)
            for (
              var index = 0;
              index < ReaderAnnotationColors.palette.length;
              index++
            )
              PopupMenuItem(
                value: 'color:$index',
                child: Row(
                  children: [
                    Container(
                      width: AppTheme.metrics.kSpace16,
                      height: AppTheme.metrics.kSpace16,
                      decoration: BoxDecoration(
                        color: ReaderAnnotationColors.palette[index],
                        shape: BoxShape.circle,
                      ),
                    ),
                    SizedBox(width: AppTheme.metrics.kSpace8),
                    Text(ReaderAnnotationColors.names[index]),
                  ],
                ),
              ),
          const PopupMenuItem(value: 'delete', child: Text('删除')),
        ],
      ),
    );
  }
}
