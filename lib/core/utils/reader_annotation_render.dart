import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:slime_works/core/services/novel_annotation.dart';

const readerAnnotationHrefPrefix = 'slime-annotation:';

String readerAnnotationHref(String id) =>
    '$readerAnnotationHrefPrefix${Uri.encodeComponent(id)}';

NovelAnnotation? readerAnnotationFromHref(
  String href,
  List<NovelAnnotation> annotations,
) {
  if (!href.startsWith(readerAnnotationHrefPrefix)) return null;
  final raw = href.substring(readerAnnotationHrefPrefix.length);
  String id;
  try {
    id = Uri.decodeComponent(raw);
  } catch (_) {
    id = raw;
  }
  for (final annotation in annotations) {
    if (annotation.id == id) return annotation;
  }
  return null;
}

String readerHtmlVisibleText(String html) {
  return _readerVisibleTextOf(html_parser.parseFragment(html));
}

/// 折叠阅读器子树里所有仍然展开的文本选区。
///
/// 只清 `NovelAnnotationController.pendingSelection` 是不够的：划线气泡是按
/// EditableText 的真实选区判断的，选区不收，气泡就一直留在屏幕上，用户看到的
/// 就是「点了空白没反应、翻页也翻不动」，只能退出阅读器才能恢复。
void clearReaderTextSelections(BuildContext root) {
  void visit(Element element) {
    if (element is StatefulElement && element.state is EditableTextState) {
      final state = element.state as EditableTextState;
      // 先解除滚动监听里的工具栏引用，再折叠 selection；否则紧接着
      // jumpToPage 的 ScrollStartNotification 可能读取已失效的选区。
      state.hideToolbar();
      final selection = state.textEditingValue.selection;
      if (selection.isValid && !selection.isCollapsed) {
        state.userUpdateTextEditingValue(
          state.textEditingValue.copyWith(
            selection: TextSelection.collapsed(offset: selection.baseOffset),
          ),
          SelectionChangedCause.tap,
        );
      }
    }
    element.visitChildren(visit);
  }

  root.visitChildElements(visit);
}

/// 一次解析同时给出「保留原始空白的可见文本」与「折叠空白的可见文本映射」。
/// 分页/块测量原来各解析一次，长章节里就是双倍开销。
({String visibleText, ReaderHtmlTextMap map}) analyzeReaderHtml(String html) {
  final fragment = html_parser.parseFragment(html);
  return (
    visibleText: _readerVisibleTextOf(fragment),
    map: ReaderHtmlTextMap.fromFragment(fragment),
  );
}

String _readerVisibleTextOf(dom.DocumentFragment fragment) {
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
  const ReaderHtmlTextMap(this.text, this._segments, this._emptyOffset);

  factory ReaderHtmlTextMap.fromHtml(String html) {
    return ReaderHtmlTextMap.fromFragment(html_parser.parseFragment(html));
  }

  factory ReaderHtmlTextMap.fromFragment(dom.DocumentFragment fragment) {
    // 按「片段」记录可见文本与源码的对应关系，而不是逐字存一条记录：
    // 长章节动辄几十万字符，逐字记录会产出同量级的小对象，构造一次就是一次掉帧。
    final segments = <_HtmlTextSegment>[];
    final buffer = StringBuffer();
    var sourceOffset = 0;
    var pendingSpace = false;
    int? pendingSpaceStart;
    var atBlockBoundary = true;

    void append(String value, int start, int end) {
      segments.add(
        _HtmlTextSegment(
          renderedStart: buffer.length,
          renderedLength: value.length,
          sourceStart: start,
          sourceEnd: end,
        ),
      );
      buffer.write(value);
      if (value.isNotEmpty) atBlockBoundary = false;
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
        if (_isWhitespaceCodeUnit(data.codeUnitAt(cursor))) {
          final start = cursor;
          while (cursor < data.length &&
              _isWhitespaceCodeUnit(data.codeUnitAt(cursor))) {
            cursor++;
          }
          if (!atBlockBoundary && segments.isNotEmpty) {
            pendingSpace = true;
            pendingSpaceStart ??= sourceOffset + start;
          }
          continue;
        }
        final start = cursor;
        while (cursor < data.length &&
            !_isWhitespaceCodeUnit(data.codeUnitAt(cursor))) {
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
    final emptyOffset = segments.isEmpty ? 0 : segments.first.sourceStart;
    return ReaderHtmlTextMap(buffer.toString(), segments, emptyOffset);
  }

  final String text;
  final List<_HtmlTextSegment> _segments;
  final int _emptyOffset;

  /// 可见文本偏移 → 源码偏移。
  ///
  /// 语义与旧实现一致：返回第 [renderedOffset] 个可见字符之前的源码边界
  /// （即前一个字符的结束位置），越界按首/尾边界收敛。
  int sourceOffset(int renderedOffset) {
    final target = renderedOffset.clamp(0, text.length);
    if (_segments.isEmpty) return _emptyOffset;
    var low = 0;
    var high = _segments.length - 1;
    while (low < high) {
      final mid = (low + high + 1) >> 1;
      if (_segments[mid].renderedStart <= target) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    final segment = _segments[low];
    final delta = target - segment.renderedStart;
    if (delta >= segment.renderedLength) return segment.sourceEnd;
    return segment.sourceStart + delta;
  }
}

class _HtmlTextSegment {
  const _HtmlTextSegment({
    required this.renderedStart,
    required this.renderedLength,
    required this.sourceStart,
    required this.sourceEnd,
  });

  final int renderedStart;
  final int renderedLength;
  final int sourceStart;
  final int sourceEnd;
}

/// 与 ECMAScript `\s` 对齐的空白判定，避免逐字符构造正则。
bool _isWhitespaceCodeUnit(int unit) {
  return unit == 0x20 ||
      unit == 0x09 ||
      unit == 0x0A ||
      unit == 0x0B ||
      unit == 0x0C ||
      unit == 0x0D ||
      unit == 0xA0 ||
      unit == 0x1680 ||
      (unit >= 0x2000 && unit <= 0x200A) ||
      unit == 0x2028 ||
      unit == 0x2029 ||
      unit == 0x202F ||
      unit == 0x205F ||
      unit == 0x3000 ||
      unit == 0xFEFF;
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
//
// [textMap] 可传入整章预先建好的映射：虚拟滚动会把同一章切成多块，
// 每块都重新解析整章 HTML 是长章节滚动掉帧的主因。
List<NovelAnnotation> readerHtmlSourceAnnotations({
  required String html,
  required List<NovelAnnotation> annotations,
  required int visibleBaseOffset,
  ReaderHtmlTextMap? textMap,
}) {
  if (annotations.isEmpty) return const <NovelAnnotation>[];
  final map = textMap ?? ReaderHtmlTextMap.fromHtml(html);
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
  // 收藏/书签/划线是三种独立记录：书签用点线标记自身范围，
  // 不能套用划线的实线，否则用户会看到「划线里又套了一条收藏线」。
  // 同时必须保留节点/片段，否则正文里就没有可点击的定位入口。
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
      // 用普通文本 + 链接包裹渲染批注：自定义 WidgetSpan 会把正文替换成一个占位符，
      // 导致后续 SelectionArea 偏移与正文长度不一致，再次划线时选中的内容发生错位。
      final link = dom.Element.tag('a');
      link.attributes['href'] = readerAnnotationHref(active.id);
      link.attributes['style'] = 'color: inherit; text-decoration: none;';
      link.append(span);
      replacement.append(link);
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
  // 与 HTML 渲染一致：书签参与命中和跳转，用点线标记（区别于划线的实线）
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
  final color = Color(annotation.color);
  final red = color.r.round();
  final green = color.g.round();
  final blue = color.b.round();
  if (annotation.kind == NovelAnnotationKind.thought) {
    return 'background-color: rgba(9, 124, 246, 0.15); border-radius: 2px;';
  }
  if (annotation.kind == NovelAnnotationKind.bookmark) {
    // 书签要有「看得见」的标记，否则用户选完文字找不到它落在哪；
    // 但不能用划线的实线，否则和划线记录混在一起——用点线下划线区分。
    return 'border-bottom: 2px dotted rgba($red, $green, $blue, 0.95);';
  }
  return 'border-bottom: 2px solid rgba($red, $green, $blue, 0.95);';
}

TextStyle _annotatedTextStyle(TextStyle? style, NovelAnnotation annotation) {
  final base = style ?? const TextStyle();
  if (annotation.kind == NovelAnnotationKind.thought) {
    return base.copyWith(backgroundColor: const Color(0x26097CF6));
  }
  if (annotation.kind == NovelAnnotationKind.bookmark) {
    // 与划线同为下划线，但点线样式 + 书签固定色，视觉上能区分开
    return base.copyWith(
      decoration: TextDecoration.underline,
      decorationStyle: TextDecorationStyle.dotted,
      decorationColor: Color(annotation.color),
      decorationThickness: 2,
    );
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
