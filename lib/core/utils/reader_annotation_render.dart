import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:slime_works/core/services/novel_annotation.dart';

String readerHtmlVisibleText(String html) {
  final fragment = html_parser.parseFragment(html);
  final buffer = StringBuffer();
  void visit(dom.Node node) {
    if (node is dom.Element) {
      final tag = node.localName;
      if (tag == 'script' || tag == 'style' || tag == 'noscript') {
        return;
      }
      if (tag == 'br') {
        buffer.write('\n');
        return;
      }
    }
    if (node is dom.Text) {
      buffer.write(node.data);
      return;
    }
    for (final child in node.nodes) {
      visit(child);
    }
  }

  visit(fragment);
  return buffer.toString();
}

class ReaderHtmlTextMap {
  const ReaderHtmlTextMap(this.text, this._sourceOffsets);

  factory ReaderHtmlTextMap.fromHtml(String html) {
    final fragment = html_parser.parseFragment(html);
    final rendered = <({int start, int end})>[];
    final buffer = StringBuffer();
    var sourceOffset = 0;
    var pendingSpace = false;
    int? pendingSpaceStart;
    var atBlockBoundary = true;

    void append(String value, int start, int end) {
      buffer.write(value);
      for (var index = 0; index < value.length; index++) {
        rendered.add((start: start + index, end: start + index + 1));
      }
      if (value.isNotEmpty) atBlockBoundary = false;
      if (end > start + value.length) {
        rendered.last = (start: start, end: end);
      }
    }

    void visit(dom.Node node, {bool preformatted = false}) {
      if (node is dom.Element) {
        final tag = node.localName;
        if (tag == 'script' || tag == 'style' || tag == 'noscript') return;
        if (tag == 'br') {
          append('\n', sourceOffset, sourceOffset + 1);
          sourceOffset += 1;
          pendingSpace = false;
          pendingSpaceStart = null;
          atBlockBoundary = true;
          return;
        }
        final block = const {
          'p',
          'div',
          'h1',
          'h2',
          'h3',
          'h4',
          'h5',
          'h6',
          'li',
          'blockquote',
          'section',
          'article',
          'table',
          'tr',
        }.contains(tag);
        if (block) {
          pendingSpace = false;
          pendingSpaceStart = null;
          atBlockBoundary = true;
        }
        final preserve = preformatted || tag == 'pre';
        for (final child in node.nodes) {
          visit(child, preformatted: preserve);
        }
        if (block) {
          pendingSpace = false;
          pendingSpaceStart = null;
          atBlockBoundary = true;
        }
        return;
      }
      if (node is! dom.Text) return;
      final data = node.data;
      if (preformatted) {
        append(data, sourceOffset, sourceOffset + data.length);
        sourceOffset += data.length;
        return;
      }
      var cursor = 0;
      while (cursor < data.length) {
        final isWhitespace = RegExp(r'\s').hasMatch(data[cursor]);
        if (isWhitespace) {
          final start = cursor;
          while (cursor < data.length && RegExp(r'\s').hasMatch(data[cursor])) {
            cursor++;
          }
          if (!atBlockBoundary && rendered.isNotEmpty) {
            pendingSpace = true;
            pendingSpaceStart ??= sourceOffset + start;
          }
          continue;
        }
        final start = cursor;
        while (cursor < data.length && !RegExp(r'\s').hasMatch(data[cursor])) {
          cursor++;
        }
        if (pendingSpace) {
          append(' ', pendingSpaceStart!, sourceOffset + start);
          pendingSpace = false;
          pendingSpaceStart = null;
        }
        append(
          data.substring(start, cursor),
          sourceOffset + start,
          sourceOffset + cursor,
        );
      }
      sourceOffset += data.length;
    }

    for (final node in fragment.nodes) {
      visit(node);
    }
    final offsets = <int>[
      if (rendered.isNotEmpty) rendered.first.start else 0,
      for (final item in rendered) item.end,
    ];
    return ReaderHtmlTextMap(buffer.toString(), offsets);
  }

  final String text;
  final List<int> _sourceOffsets;

  int sourceOffset(int renderedOffset) =>
      _sourceOffsets[renderedOffset.clamp(0, _sourceOffsets.length - 1)];
}

({int start, int end, String quote})? readerHtmlRangeOffsets(
  SelectedContentRange range,
  String html,
) {
  if (range.startOffset < 0 || range.endOffset <= range.startOffset) {
    return null;
  }
  final map = ReaderHtmlTextMap.fromHtml(html);
  final renderedStart = range.startOffset.clamp(0, map.text.length);
  final renderedEnd = range.endOffset.clamp(0, map.text.length);
  if (renderedEnd <= renderedStart) return null;
  final quote = map.text.substring(renderedStart, renderedEnd);
  final leading = quote.length - quote.trimLeft().length;
  final trailing = quote.length - quote.trimRight().length;
  if (quote.trim().isEmpty) return null;
  return (
    start: renderedStart + leading,
    end: renderedEnd - trailing,
    quote: quote.trim(),
  );
}

// 返回当前页 HTML 节点坐标，避免跨页时混用全文可见偏移与节点偏移。
List<NovelAnnotation> readerHtmlSourceAnnotations({
  required String html,
  required List<NovelAnnotation> annotations,
  required int visibleBaseOffset,
}) {
  final map = ReaderHtmlTextMap.fromHtml(html);
  final sourceBase = map.sourceOffset(visibleBaseOffset);
  return annotations
      .map(
        (annotation) => annotation.copyWith(
          start: map.sourceOffset(annotation.start) - sourceBase,
          end: map.sourceOffset(annotation.end) - sourceBase,
        ),
      )
      .toList();
}

String applyReaderAnnotationsToHtml(
  String html,
  List<NovelAnnotation> annotations,
) {
  final visible = annotations
      .where((annotation) => annotation.end > annotation.start)
      .toList();
  if (visible.isEmpty || html.isEmpty) return html;

  final fragment = html_parser.parseFragment(html);
  final textNodes = <dom.Text>[];
  final starts = <int>[];
  final ends = <int>[];
  var offset = 0;

  void visit(dom.Node node) {
    if (node is dom.Element) {
      final tag = node.localName;
      if (tag == 'script' || tag == 'style' || tag == 'noscript') {
        return;
      }
      if (tag == 'br') {
        offset += 1;
        return;
      }
    }
    if (node is dom.Text) {
      textNodes.add(node);
      starts.add(offset);
      offset += node.data.length;
      ends.add(offset);
      return;
    }
    for (final child in node.nodes) {
      visit(child);
    }
  }

  visit(fragment);
  if (textNodes.isEmpty || offset == 0) return html;

  final ranges = visible
      .map(
        (annotation) => (
          annotation: annotation,
          start: annotation.start.clamp(0, offset),
          end: annotation.end.clamp(0, offset),
        ),
      )
      .where((entry) => entry.end > entry.start)
      .toList();
  if (ranges.isEmpty) return html;

  for (var index = 0; index < textNodes.length; index++) {
    final node = textNodes[index];
    final nodeStart = starts[index];
    final nodeEnd = ends[index];
    final boundaries = <int>{nodeStart, nodeEnd};
    for (final range in ranges) {
      if (range.start > nodeStart && range.start < nodeEnd) {
        boundaries.add(range.start);
      }
      if (range.end > nodeStart && range.end < nodeEnd) {
        boundaries.add(range.end);
      }
    }
    final points = boundaries.toList()..sort();
    if (points.length <= 2 &&
        points.first == nodeStart &&
        points.last == nodeEnd) {
      final only = _activeAnnotation(ranges, nodeStart, nodeEnd);
      if (only == null) continue;
    }

    final replacement = dom.DocumentFragment();
    for (var pointIndex = 0; pointIndex < points.length - 1; pointIndex++) {
      final segmentStart = points[pointIndex];
      final segmentEnd = points[pointIndex + 1];
      if (segmentEnd <= segmentStart) continue;
      final text = node.data.substring(
        segmentStart - nodeStart,
        segmentEnd - nodeStart,
      );
      final active = _activeAnnotation(ranges, segmentStart, segmentEnd);
      if (active == null) {
        replacement.append(dom.Text(text));
        continue;
      }
      final span = dom.Element.tag('span');
      span.attributes['data-reader-annotation'] = active.id;
      span.attributes['data-reader-annotation-kind'] = active.kind.wireName;
      span.attributes['style'] = _annotationCss(active);
      span.append(dom.Text(text));
      replacement.append(span);
    }
    node.replaceWith(replacement);
  }

  return fragment.outerHtml;
}

List<InlineSpan> decorateReaderTextSpans(
  List<TextSpan> spans, {
  required int baseOffset,
  required List<NovelAnnotation> annotations,
  void Function(NovelAnnotation annotation)? onAnnotationTap,
  TapGestureRecognizer Function()? recognizerFactory,
}) {
  final visible = annotations
      .where((annotation) => annotation.end > annotation.start)
      .toList();
  if (visible.isEmpty) return spans;

  List<InlineSpan> visit(InlineSpan span, int start) {
    if (span is! TextSpan) return <InlineSpan>[span];
    final children = span.children;
    if (children != null) {
      final result = <InlineSpan>[];
      var childOffset = start;
      for (final child in children) {
        result.addAll(visit(child, childOffset));
        childOffset += _textLength(child);
      }
      return <InlineSpan>[
        TextSpan(
          text: span.text,
          style: span.style,
          children: result,
          semanticsLabel: span.semanticsLabel,
          spellOut: span.spellOut,
          locale: span.locale,
        ),
      ];
    }

    final text = span.text ?? '';
    if (text.isEmpty) return <InlineSpan>[span];
    final end = start + text.length;
    final boundaries = <int>{start, end};
    for (final annotation in visible) {
      if (annotation.start > start && annotation.start < end) {
        boundaries.add(annotation.start);
      }
      if (annotation.end > start && annotation.end < end) {
        boundaries.add(annotation.end);
      }
    }
    final points = boundaries.toList()..sort();
    final result = <InlineSpan>[];
    for (var index = 0; index < points.length - 1; index++) {
      final segmentStart = points[index];
      final segmentEnd = points[index + 1];
      if (segmentEnd <= segmentStart) continue;
      final active = _activeTextAnnotation(visible, segmentStart, segmentEnd);
      result.add(
        TextSpan(
          text: text.substring(segmentStart - start, segmentEnd - start),
          style: active == null
              ? span.style
              : _annotatedTextStyle(span.style, active),
          recognizer: active == null || onAnnotationTap == null
              ? null
              : () {
                  final recognizer =
                      (recognizerFactory ?? TapGestureRecognizer.new)();
                  recognizer.onTap = () => onAnnotationTap(active);
                  return recognizer;
                }(),
        ),
      );
    }
    return result;
  }

  final result = <InlineSpan>[];
  var offset = baseOffset;
  for (final span in spans) {
    result.addAll(visit(span, offset));
    offset += _textLength(span);
  }
  return result;
}

class ReaderAnnotatedSelectableText extends StatefulWidget {
  const ReaderAnnotatedSelectableText({
    super.key,
    required this.spans,
    required this.annotations,
    required this.onAnnotationTap,
    required this.style,
    this.textAlign,
    this.textScaler,
    this.onSelectionChanged,
    this.contextMenuBuilder,
  });

  final List<TextSpan> spans;
  final List<NovelAnnotation> annotations;
  final ValueChanged<NovelAnnotation> onAnnotationTap;
  final TextStyle? style;
  final TextAlign? textAlign;
  final TextScaler? textScaler;
  final void Function(TextSelection, SelectionChangedCause?)?
  onSelectionChanged;
  final Widget Function(BuildContext, EditableTextState)? contextMenuBuilder;

  @override
  State<ReaderAnnotatedSelectableText> createState() =>
      _ReaderAnnotatedSelectableTextState();
}

class _ReaderAnnotatedSelectableTextState
    extends State<ReaderAnnotatedSelectableText> {
  final GlobalKey _textKey = GlobalKey();
  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];
  late List<InlineSpan> _spans;

  @override
  void initState() {
    super.initState();
    _rebuildSpans();
  }

  @override
  void didUpdateWidget(covariant ReaderAnnotatedSelectableText oldWidget) {
    super.didUpdateWidget(oldWidget);
    _rebuildSpans();
  }

  void _rebuildSpans() {
    // TextSpan 不负责释放 recognizer，必须由所属 State 显式销毁。
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
    _spans = decorateReaderTextSpans(
      widget.spans,
      baseOffset: 0,
      annotations: widget.annotations,
      onAnnotationTap: widget.onAnnotationTap,
      recognizerFactory: () {
        final recognizer = TapGestureRecognizer();
        _recognizers.add(recognizer);
        return recognizer;
      },
    );
  }

  void _handlePointerDown(PointerDownEvent event) {
    RenderEditable? editable;
    void findEditable(RenderObject render) {
      if (render is RenderEditable) {
        editable = render;
        return;
      }
      render.visitChildren(findEditable);
    }

    final render = _textKey.currentContext?.findRenderObject();
    if (render != null) findEditable(render);
    final target = editable;
    if (target == null) return;
    final point = target.globalToLocal(event.position);
    final onAnnotation = widget.annotations.any((annotation) {
      if (annotation.end <= annotation.start) return false;
      return target
          .getBoxesForSelection(
            TextSelection(
              baseOffset: annotation.start,
              extentOffset: annotation.end,
            ),
          )
          .any((box) => box.toRect().inflate(2).contains(point));
    });
    if (onAnnotation) {
      ReaderAnnotationPointerNotification(event.pointer).dispatch(context);
    }
  }

  @override
  void dispose() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handlePointerDown,
      child: SelectableText.rich(
        key: _textKey,
        TextSpan(children: _spans),
        style: widget.style,
        textAlign: widget.textAlign ?? TextAlign.start,
        textScaler: widget.textScaler,
        onSelectionChanged: widget.onSelectionChanged,
        contextMenuBuilder: widget.contextMenuBuilder,
      ),
    );
  }
}

int _textLength(InlineSpan span) {
  if (span is! TextSpan) return 0;
  if (span.text != null) return span.text!.length;
  return span.children?.fold<int>(
        0,
        (sum, child) => sum + _textLength(child),
      ) ??
      0;
}

NovelAnnotation? _activeAnnotation(
  List<({NovelAnnotation annotation, int start, int end})> ranges,
  int start,
  int end,
) {
  NovelAnnotation? active;
  for (final range in ranges) {
    if (start < range.start || end > range.end) continue;
    if (active == null ||
        range.annotation.updatedAt.isAfter(active.updatedAt)) {
      active = range.annotation;
    }
  }
  return active;
}

NovelAnnotation? _activeTextAnnotation(
  List<NovelAnnotation> annotations,
  int start,
  int end,
) {
  NovelAnnotation? active;
  for (final annotation in annotations) {
    if (start < annotation.start || end > annotation.end) continue;
    if (active == null || annotation.updatedAt.isAfter(active.updatedAt)) {
      active = annotation;
    }
  }
  return active;
}

String _annotationCss(NovelAnnotation annotation) {
  if (annotation.kind == NovelAnnotationKind.thought) {
    return 'background-color: rgba(9, 124, 246, 0.15); border-radius: 2px;';
  }
  final color = Color(annotation.color);
  final red = color.r.round();
  final green = color.g.round();
  final blue = color.b.round();
  if (annotation.kind == NovelAnnotationKind.bookmark) {
    return 'border-bottom: 2px solid rgba($red, $green, $blue, 0.95);';
  }
  return 'border-bottom: 2px solid rgba($red, $green, $blue, 0.95);';
}

TextStyle _annotatedTextStyle(TextStyle? style, NovelAnnotation annotation) {
  final base = style ?? const TextStyle();
  if (annotation.kind == NovelAnnotationKind.thought) {
    return base.copyWith(backgroundColor: const Color(0x26097CF6));
  }
  return base.copyWith(
    decoration: TextDecoration.underline,
    decorationColor: Color(annotation.color),
    decorationThickness: 2,
  );
}

class ReaderAnnotationPointerNotification extends Notification {
  const ReaderAnnotationPointerNotification(this.pointer);

  final int pointer;
}

class ReaderAnnotationMark extends StatefulWidget {
  final NovelAnnotation annotation;
  final String? text;
  final VoidCallback onTap;

  const ReaderAnnotationMark({
    super.key,
    required this.annotation,
    this.text,
    required this.onTap,
  });

  @override
  State<ReaderAnnotationMark> createState() => _ReaderAnnotationMarkState();
}

class _ReaderAnnotationMarkState extends State<ReaderAnnotationMark> {
  Offset? _pointerDown;

  void _activateAfterPointer() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onTap();
    });
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    onTap: widget.onTap,
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        _pointerDown = event.position;
        ReaderAnnotationPointerNotification(event.pointer).dispatch(context);
      },
      onPointerUp: (event) {
        final down = _pointerDown;
        _pointerDown = null;
        if (down != null && (event.position - down).distance <= kTouchSlop) {
          _activateAfterPointer();
        }
      },
      onPointerCancel: (_) => _pointerDown = null,
      child: Text(
        widget.text ?? widget.annotation.quote,
        style: _annotatedTextStyle(
          DefaultTextStyle.of(context).style,
          widget.annotation,
        ),
      ),
    ),
  );
}
