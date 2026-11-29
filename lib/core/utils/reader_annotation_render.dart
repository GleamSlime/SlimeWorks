import 'package:flutter/painting.dart';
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
  final background = 'rgba($red, $green, $blue, 0.38)';
  if (annotation.kind == NovelAnnotationKind.bookmark) {
    return 'background-color: $background; border-bottom: 2px solid rgba($red, $green, $blue, 0.95);';
  }
  return 'background-color: $background; border-radius: 2px;';
}

TextStyle _annotatedTextStyle(TextStyle? style, NovelAnnotation annotation) {
  final base = style ?? const TextStyle();
  final color = Color(annotation.color);
  final background = color.withAlpha(97);
  final mergedBackground = base.backgroundColor == null
      ? background
      : Color.alphaBlend(background, base.backgroundColor!);
  if (annotation.kind == NovelAnnotationKind.bookmark) {
    return base.copyWith(
      backgroundColor: mergedBackground,
      decoration: TextDecoration.underline,
      decorationColor: color.withAlpha(220),
      decorationThickness: 2,
    );
  }
  return base.copyWith(backgroundColor: mergedBackground);
}
