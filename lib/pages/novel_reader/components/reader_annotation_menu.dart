import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:get/get.dart';
import 'package:slime_works/core/services/novel_annotation.dart';
import 'package:slime_works/pages/novel_reader/components/reader_annotation_panel.dart';
import 'package:slime_works/view_models/novel_annotation_controller.dart';

const readerBookmarkColor = 0xFFBA69C0;

Widget readerTextContextMenu(
  BuildContext context,
  EditableTextState state,
  NovelAnnotationController controller,
) => const SizedBox.shrink();

Widget readerRegionContextMenu(
  BuildContext context,
  SelectableRegionState state,
  NovelAnnotationController controller,
) => const SizedBox.shrink();

typedef ReaderAnnotationBubbleChildBuilder =
    Widget Function(GlobalKey selectionKey, VoidCallback onSelectionActivity);

const _bubbleColors = <Color>[
  Color(0xFFEC5764),
  Color(0xFF8165F5),
  Color(0xFF478CF0),
  Color(0xFF36CC31),
  Color(0xFFF6BF29),
];

class ReaderAnnotationSelectionBubble extends StatefulWidget {
  final NovelAnnotationController controller;
  final ReaderAnnotationBubbleChildBuilder childBuilder;
  final bool Function(NovelAnnotation annotation)? ownsAnnotation;

  const ReaderAnnotationSelectionBubble({
    super.key,
    required this.controller,
    required this.childBuilder,
    this.ownsAnnotation,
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
  Worker? _activationWorker;
  TextSelectionToolbarAnchors? _anchors;
  Offset? _pointerAnchor;
  int _selectedColor = _bubbleColors.first.toARGB32();

  @override
  void initState() {
    super.initState();
    _activationWorker = ever(widget.controller.annotationActivation, _activate);
  }

  void _activate(NovelAnnotation? annotation) {
    if (annotation == null || !mounted) return;
    if (widget.ownsAnnotation?.call(annotation) == false) return;
    widget.controller.annotationActivation.value = null;
    if (annotation.kind == NovelAnnotationKind.thought) {
      unawaited(
        showReaderAnnotationDetail(
          context,
          annotation: annotation,
          controller: widget.controller,
        ),
      );
      return;
    }
    if (annotation.kind == NovelAnnotationKind.bookmark) {
      unawaited(_perform(() => widget.controller.delete(annotation.id)));
      return;
    }
    widget.controller.setSelection(
      ReaderAnnotationSelection(
        chapterIndex: annotation.chapterIndex,
        chapterId: annotation.chapterId,
        start: annotation.start,
        end: annotation.end,
        quote: annotation.quote,
      ),
    );
    final editable = _activeEditable();
    if (editable != null) {
      final start = editable.textEditingValue.text.indexOf(annotation.quote);
      if (start >= 0) {
        editable.widget.controller.selection = TextSelection(
          baseOffset: start,
          extentOffset: start + annotation.quote.length,
        );
      }
    }
    _onSelectionActivity();
  }

  @override
  void didUpdateWidget(covariant ReaderAnnotationSelectionBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _activationWorker?.dispose();
      _activationWorker = ever(
        widget.controller.annotationActivation,
        _activate,
      );
      _hideBubble();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _activationWorker?.dispose();
    _entry?.remove();
    super.dispose();
  }

  void _onSelectionActivity() {
    _timer?.cancel();
    _hideSystemToolbar();
    if (widget.controller.pendingSelection == null) {
      _hideBubble();
      return;
    }
    _timer = Timer(_updateDelay, _showBubble);
  }

  List<EditableTextState> _editableStates() {
    final root = _selectionKey.currentContext;
    if (root == null) return const [];
    final result = <EditableTextState>[];
    void visit(Element element) {
      if (element is StatefulElement && element.state is EditableTextState) {
        result.add(element.state as EditableTextState);
      }
      element.visitChildren(visit);
    }

    root.visitChildElements(visit);
    return result;
  }

  EditableTextState? _activeEditable() {
    for (final editable in _editableStates()) {
      final selection = editable.textEditingValue.selection;
      if (selection.isValid && !selection.isCollapsed) return editable;
    }
    return null;
  }

  TextSelectionToolbarAnchors? _selectionAnchors() {
    final editable = _activeEditable();
    final editableAnchors = editable?.contextMenuAnchors;
    if (editableAnchors != null) return editableAnchors;
    final pointer = _pointerAnchor;
    if (pointer != null) {
      return TextSelectionToolbarAnchors(primaryAnchor: pointer);
    }
    final state = _selectionKey.currentState;
    if (state is SelectionAreaState) {
      return state.selectableRegion.contextMenuAnchors;
    }
    return null;
  }

  void _hideSystemToolbar() {
    for (final editable in _editableStates()) {
      final selection = editable.textEditingValue.selection;
      if (selection.isValid && !selection.isCollapsed) {
        editable.hideToolbar();
      }
    }
    final state = _selectionKey.currentState;
    if (state is SelectionAreaState) {
      state.selectableRegion.hideToolbar();
    }
  }

  NovelAnnotation? _existingHighlight() {
    final selection = widget.controller.pendingSelection;
    if (selection == null) return null;
    return widget.controller
        .forChapter(selection.chapterIndex)
        .where(
          (annotation) =>
              annotation.kind == NovelAnnotationKind.highlight &&
              annotation.start == selection.start &&
              annotation.end == selection.end,
        )
        .firstOrNull;
  }

  NovelAnnotation? _existingBookmark() {
    final selection = widget.controller.pendingSelection;
    if (selection == null) return null;
    return widget.controller
        .forChapter(selection.chapterIndex)
        .where(
          (annotation) =>
              annotation.kind == NovelAnnotationKind.bookmark &&
              annotation.start == selection.start &&
              annotation.end == selection.end,
        )
        .firstOrNull;
  }

  void _showBubble() {
    final selection = widget.controller.pendingSelection;
    if (!mounted || selection == null) return;
    _hideSystemToolbar();
    final anchors = _selectionAnchors();
    if (anchors == null) return;
    _anchors = anchors;
    final existing = _existingHighlight();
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
          onBookmark: _toggleBookmark,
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
    _entry?.remove();
    _entry = null;
    _anchors = null;
  }

  void _clearNativeSelection() {
    final state = _selectionKey.currentState;
    if (state is SelectionAreaState) {
      state.selectableRegion.clearSelection();
      state.selectableRegion.hideToolbar();
    } else {
      final editable = _activeEditable();
      if (editable != null) {
        editable.widget.controller.selection = TextSelection.collapsed(
          offset: editable.textEditingValue.selection.end,
        );
        editable.hideToolbar();
      }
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

  Future<void> _toggleBookmark() => _perform(() async {
    final existing = _existingBookmark();
    if (existing != null) {
      await widget.controller.delete(existing.id);
    } else {
      await widget.controller.createBookmark();
    }
    return null;
  });

  Future<void> _toggleHighlight() => _perform(() async {
    final selection = widget.controller.pendingSelection;
    if (selection == null) return null;
    final existing = _existingHighlight();
    if (existing != null) {
      await widget.controller.delete(existing.id);
    } else {
      await widget.controller.createHighlight(_selectedColor);
    }
    return null;
  });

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
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) => _pointerAnchor = event.position,
      onPointerMove: (event) => _pointerAnchor = event.position,
      onPointerUp: (event) {
        _pointerAnchor = event.position;
        _onSelectionActivity();
      },
      child: NotificationListener<ScrollNotification>(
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
      ),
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
      const distance = 11.0;
      final topSafe = media.padding.top + edge;
      final bottomSafe = viewport.height - media.padding.bottom - edge;
      final anchor = widget.anchors.primaryAnchor;
      final above = anchor.dy - size.height - distance >= topSafe;
      final rawTop = above
          ? anchor.dy - size.height - distance
          : anchor.dy + distance;
      final top = rawTop
          .clamp(topSafe, math.max(bottomSafe - size.height, topSafe))
          .toDouble();
      final left = (anchor.dx - size.width / 2)
          .clamp(edge, math.max(viewport.width - edge - size.width, edge))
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
    final bubble = Material(
      type: MaterialType.transparency,
      child: Container(
        key: _bubbleKey,
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width - 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _bubbleLayer(
              radius: 18,
              padding: const EdgeInsets.all(8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < _bubbleColors.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    _BubbleColor(
                      color: _bubbleColors[i],
                      selected:
                          _bubbleColors[i].toARGB32() == widget.selectedColor,
                      onTap: () =>
                          widget.onColorChanged(_bubbleColors[i].toARGB32()),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 8),
            _bubbleLayer(
              radius: 10,
              padding: EdgeInsets.symmetric(
                horizontal: widget.hasHighlight ? 0 : 16,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _BubbleAction(
                    asset: 'assets/image/svg/bookmark-selected.svg',
                    label: '收藏',
                    onTap: widget.onBookmark,
                  ),
                  _BubbleAction(
                    asset: 'assets/image/svg/copy.svg',
                    label: '复制',
                    onTap: widget.onCopy,
                  ),
                  _BubbleAction(
                    asset: widget.hasHighlight
                        ? 'assets/image/svg/delete_underline.svg'
                        : 'assets/image/svg/underline.svg',
                    label: widget.hasHighlight ? '删除划线' : '划线',
                    onTap: widget.onHighlight,
                  ),
                  _BubbleAction(
                    asset: 'assets/image/svg/idea.svg',
                    label: '写想法',
                    onTap: widget.onThought,
                  ),
                ],
              ),
            ),
          ],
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

  Widget _bubbleLayer({
    required double radius,
    required EdgeInsetsGeometry padding,
    required Widget child,
  }) => ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: BackdropFilter(
      filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xCC000000),
          borderRadius: BorderRadius.circular(radius),
        ),
        padding: padding,
        child: child,
      ),
    ),
  );
}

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
  Widget build(BuildContext context) => Tooltip(
    message: '划线颜色',
    child: Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 16,
          height: 16,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          child: selected
              ? const Icon(Icons.check, size: 12, color: Colors.white)
              : null,
        ),
      ),
    ),
  );
}

class _BubbleAction extends StatelessWidget {
  final String asset;
  final String label;
  final VoidCallback onTap;

  const _BubbleAction({
    required this.asset,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SvgPicture.asset(asset, width: 14, height: 14),
            const SizedBox(width: 4),
            Text(
              label,
              style: const TextStyle(fontSize: 12, color: Colors.white),
            ),
          ],
        ),
      ),
    ),
  );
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
  int _color = _bubbleColors.first.toARGB32();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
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
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            for (final color in _bubbleColors)
              GestureDetector(
                onTap: () => setState(() => _color = color.toARGB32()),
                child: Container(
                  width: 24,
                  height: 24,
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
