import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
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

typedef ReaderAnnotationBubbleChildBuilder =
    Widget Function(GlobalKey selectionKey, VoidCallback onSelectionActivity);

const _bubbleColors = <Color>[
  Color(0xFFEC5764),
  Color(0xFF8165F5),
  Color(0xFF478CF0),
  Color(0xFF36CC31),
  Color(0xFFF6BF29),
];

/// 自动监听正文选区活动，并在根 Overlay 中显示 RK 风格的批注气泡。
class ReaderAnnotationSelectionBubble extends StatefulWidget {
  final NovelAnnotationController controller;
  final ReaderAnnotationBubbleChildBuilder childBuilder;

  const ReaderAnnotationSelectionBubble({
    super.key,
    required this.controller,
    required this.childBuilder,
  });

  @override
  State<ReaderAnnotationSelectionBubble> createState() =>
      _ReaderAnnotationSelectionBubbleState();
}

class _ReaderAnnotationSelectionBubbleState
    extends State<ReaderAnnotationSelectionBubble> {
  static const _updateDelay = Duration(milliseconds: 250);

  final GlobalKey _selectionKey = GlobalKey();
  OverlayEntry? _entry;
  Timer? _timer;
  TextSelectionToolbarAnchors? _anchors;
  int _selectedColor = ReaderAnnotationColors.palette.first.toARGB32();

  @override
  void didUpdateWidget(covariant ReaderAnnotationSelectionBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) _hideBubble();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _entry?.remove();
    super.dispose();
  }

  void _onSelectionActivity() {
    _timer?.cancel();
    if (widget.controller.pendingSelection == null) {
      _hideBubble();
      return;
    }
    _timer = Timer(_updateDelay, _showBubble);
  }

  EditableTextState? _editableTextState() {
    final root = _selectionKey.currentContext;
    if (root == null) return null;
    EditableTextState? result;
    void visit(Element element) {
      if (result != null) return;
      if (element is StatefulElement && element.state is EditableTextState) {
        result = element.state as EditableTextState;
        return;
      }
      element.visitChildren(visit);
    }

    root.visitChildElements(visit);
    return result;
  }

  TextSelectionToolbarAnchors? _selectionAnchors() {
    final editableAnchors = _editableTextState()?.contextMenuAnchors;
    if (editableAnchors != null) return editableAnchors;
    final state = _selectionKey.currentState;
    if (state is SelectionAreaState) {
      return state.selectableRegion.contextMenuAnchors;
    }
    return null;
  }

  void _showBubble() {
    final selection = widget.controller.pendingSelection;
    if (!mounted || selection == null) return;
    final anchors = _selectionAnchors();
    if (anchors == null) return;
    final editable = _editableTextState();
    final state = _selectionKey.currentState;
    if (editable != null) {
      editable.hideToolbar();
    } else if (state is SelectionAreaState) {
      state.selectableRegion.hideToolbar();
    }
    _anchors = anchors;
    final existing = widget.controller
        .forChapter(selection.chapterIndex)
        .where(
          (annotation) =>
              annotation.kind == NovelAnnotationKind.highlight &&
              annotation.start == selection.start &&
              annotation.end == selection.end,
        )
        .firstOrNull;
    if (_entry == null) {
      _entry = OverlayEntry(
        builder: (context) => _ReaderBubbleOverlay(
          anchors: _anchors!,
          selectedColor: _selectedColor,
          hasHighlight: existing != null,
          onColorChanged: (color) {
            _selectedColor = color;
            _entry?.markNeedsBuild();
          },
          onBookmark: () => _perform(widget.controller.createBookmark),
          onCopy: _copy,
          onHighlight: _toggleHighlight,
          onThought: () => unawaited(_openThought()),
        ),
      );
      Overlay.of(context, rootOverlay: true).insert(_entry!);
    } else {
      _entry!.markNeedsBuild();
    }
  }

  void _hideBubble() {
    _timer?.cancel();
    _entry?.remove();
    _entry = null;
    _anchors = null;
  }

  void _clearNativeSelection() {
    final editable = _editableTextState();
    final state = _selectionKey.currentState;
    if (state is SelectionAreaState) {
      state.selectableRegion.clearSelection();
      state.selectableRegion.hideToolbar();
    } else if (editable != null) {
      final selection = editable.textEditingValue.selection;
      editable.widget.controller.selection = TextSelection.collapsed(
        offset: selection.baseOffset,
      );
      editable.hideToolbar();
    }
    widget.controller.clearSelection();
    _hideBubble();
  }

  Future<void> _copy() async {
    final quote = widget.controller.pendingSelection?.quote;
    if (quote == null || quote.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: quote));
    _clearNativeSelection();
  }

  Future<void> _toggleHighlight() async {
    final selection = widget.controller.pendingSelection;
    if (selection == null) return;
    final existing = widget.controller
        .forChapter(selection.chapterIndex)
        .where(
          (annotation) =>
              annotation.kind == NovelAnnotationKind.highlight &&
              annotation.start == selection.start &&
              annotation.end == selection.end,
        )
        .firstOrNull;
    await _perform(() async {
      if (existing != null) {
        await widget.controller.delete(existing.id);
      } else {
        await widget.controller.createHighlight(_selectedColor);
      }
      return null;
    });
  }

  Future<void> _openThought() async {
    final selection = widget.controller.pendingSelection;
    if (selection == null) return;
    _hideBubble();
    final result = await showDialog<_ThoughtResult>(
      context: context,
      builder: (_) => const _ThoughtDialog(),
    );
    if (result == null || !mounted) return;
    widget.controller.setSelection(selection);
    await _perform(
      () => widget.controller.createThought(
        color: result.color,
        note: result.note,
      ),
    );
  }

  Future<void> _perform(Future<Object?> Function() action) async {
    try {
      await action();
      if (mounted) _clearNativeSelection();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('操作失败：$error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: (_) {
        if (_entry != null) {
          final anchors = _selectionAnchors();
          if (anchors != null) _anchors = anchors;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _entry?.markNeedsBuild();
          });
        }
        return false;
      },
      child: widget.childBuilder(_selectionKey, _onSelectionActivity),
    );
  }
}

class _ReaderBubbleOverlay extends StatefulWidget {
  final TextSelectionToolbarAnchors anchors;
  final int selectedColor;
  final bool hasHighlight;
  final ValueChanged<int> onColorChanged;
  final VoidCallback onBookmark;
  final VoidCallback onCopy;
  final VoidCallback onHighlight;
  final VoidCallback onThought;

  const _ReaderBubbleOverlay({
    required this.anchors,
    required this.selectedColor,
    required this.hasHighlight,
    required this.onColorChanged,
    required this.onBookmark,
    required this.onCopy,
    required this.onHighlight,
    required this.onThought,
  });

  @override
  State<_ReaderBubbleOverlay> createState() => _ReaderBubbleOverlayState();
}

class _ReaderBubbleOverlayState extends State<_ReaderBubbleOverlay> {
  final GlobalKey _bubbleKey = GlobalKey();
  Offset _position = Offset.zero;
  Size _bubbleSize = Size.zero;
  double _arrowX = 24;
  bool _above = true;

  void _schedulePosition() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = _bubbleKey.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      final size = box.size;
      final media = MediaQuery.of(context);
      final viewport = media.size;
      const edge = 8.0;
      const distance = 10.0;
      final topSafe = media.padding.top + edge;
      final bottomSafe = viewport.height - media.padding.bottom - edge;
      final anchor = widget.anchors.primaryAnchor;
      final above = anchor.dy - size.height - distance >= topSafe;
      final rawTop = above
          ? anchor.dy - size.height - distance
          : anchor.dy + distance;
      final top = rawTop
          .clamp(topSafe, mathMax(bottomSafe - size.height, topSafe))
          .toDouble();
      final left = (anchor.dx - size.width / 2)
          .clamp(edge, mathMax(viewport.width - edge - size.width, edge))
          .toDouble();
      final arrowX = (anchor.dx - left).clamp(18.0, size.width - 18).toDouble();
      if (_position != Offset(left, top) ||
          _above != above ||
          _arrowX != arrowX) {
        setState(() {
          _position = Offset(left, top);
          _bubbleSize = size;
          _above = above;
          _arrowX = arrowX;
        });
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _schedulePosition();
  }

  @override
  void didUpdateWidget(covariant _ReaderBubbleOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.anchors != widget.anchors ||
        oldWidget.selectedColor != widget.selectedColor ||
        oldWidget.hasHighlight != widget.hasHighlight) {
      _schedulePosition();
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final bubble = Material(
      type: MaterialType.transparency,
      child: Container(
        key: _bubbleKey,
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width - 16,
        ),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xCC000000),
          borderRadius: m.radius18,
          boxShadow: const [
            BoxShadow(
              color: Color(0x55000000),
              blurRadius: 18,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
          child: Padding(
            padding: EdgeInsets.all(m.kSpace8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final color in _bubbleColors)
                      _BubbleColor(
                        color: color,
                        selected: color.toARGB32() == widget.selectedColor,
                        onTap: () => widget.onColorChanged(color.toARGB32()),
                      ),
                  ],
                ),
                SizedBox(height: m.kSpace8),
                Divider(color: Colors.white.withAlpha(40), height: 1),
                SizedBox(height: m.kSpace4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _BubbleAction(
                      icon: StrokeIcons.bookmark,
                      label: '书签',
                      onTap: widget.onBookmark,
                    ),
                    _BubbleAction(
                      icon: StrokeIcons.contentCopy,
                      label: '复制',
                      onTap: widget.onCopy,
                    ),
                    _BubbleAction(
                      icon: StrokeIcons.edit,
                      label: widget.hasHighlight ? '删除划线' : '划线',
                      onTap: widget.onHighlight,
                    ),
                    _BubbleAction(
                      icon: StrokeIcons.note,
                      label: '写想法',
                      onTap: widget.onThought,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    return Stack(
      children: [
        Positioned(left: _position.dx, top: _position.dy, child: bubble),
        Positioned(
          left: _position.dx + _arrowX - 6,
          top: _above ? _position.dy + _bubbleSize.height : _position.dy - 8,
          child: CustomPaint(
            size: const Size(12, 8),
            painter: _BubbleArrowPainter(up: !_above),
          ),
        ),
      ],
    );
  }
}

double mathMax(double a, double b) => a > b ? a : b;

class _BubbleColor extends StatelessWidget {
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  const _BubbleColor({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Tooltip(
      message: '划线颜色',
      child: Semantics(
        button: true,
        selected: selected,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: m.kSpace24,
            height: m.kSpace24,
            margin: EdgeInsets.symmetric(horizontal: m.kSpace2),
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? Colors.white : Colors.transparent,
                width: 2,
              ),
            ),
            child: selected
                ? const Icon(Icons.check, size: 14, color: Colors.white)
                : null,
          ),
        ),
      ),
    );
  }
}

class _BubbleAction extends StatelessWidget {
  final StrokeIcon icon;
  final String label;
  final VoidCallback onTap;

  const _BubbleAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Tooltip(
      message: label,
      child: InkWell(
        borderRadius: m.radius12,
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: m.kSpace12,
            vertical: m.kSpace8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DrawIcon(icon, size: 18, color: Colors.white),
              SizedBox(height: m.kSpace2),
              Text(
                label,
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize11,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BubbleArrowPainter extends CustomPainter {
  final bool up;

  _BubbleArrowPainter({required this.up});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xCC000000);
    final path = Path();
    if (up) {
      path
        ..moveTo(0, size.height)
        ..lineTo(size.width / 2, 0)
        ..lineTo(size.width, size.height);
    } else {
      path
        ..moveTo(0, 0)
        ..lineTo(size.width / 2, size.height)
        ..lineTo(size.width, 0);
    }
    path.close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _BubbleArrowPainter oldDelegate) =>
      oldDelegate.up != up;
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
