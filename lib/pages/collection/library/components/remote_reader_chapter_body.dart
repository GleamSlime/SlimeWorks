import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/services/novel_annotation.dart';
import 'package:slime_works/core/utils/reader_annotation_render.dart';
import 'package:slime_works/core/utils/reader_html_block_style.dart';
import 'package:slime_works/pages/novel_reader/components/reader_annotation_menu.dart';
import 'package:slime_works/view_models/novel_annotation_controller.dart';

/// 把远程章节 HTML 中的相对图片地址改写成节点按需取图 URL。
///
/// 已是 `data:` / `http(s)://` / 协议相对地址的 src 保持原样（兼容旧节点内嵌
/// base64 的章节产物）；返回空字符串表示保持原 src。
String rewriteRemoteChapterImageUrls(
  String html,
  String Function(String src) buildUrl,
) {
  if (!html.contains('<img')) return html;
  final imgTagRegex = RegExp(r'<img\b[^>]*>', caseSensitive: false);
  final srcRegex = RegExp(
    r'''(\bsrc\s*=\s*)(["'])([^"']*)\2''',
    caseSensitive: false,
  );
  return html.replaceAllMapped(imgTagRegex, (tagMatch) {
    final tag = tagMatch[0]!;
    return tag.replaceAllMapped(srcRegex, (attrMatch) {
      final src = attrMatch[3] ?? '';
      if (src.isEmpty ||
          src.startsWith('data:') ||
          src.startsWith('http://') ||
          src.startsWith('https://') ||
          src.startsWith('//')) {
        return attrMatch[0]!;
      }
      final url = buildUrl(src);
      if (url.isEmpty) return attrMatch[0]!;
      final escaped = url.replaceAll('&', '&amp;');
      return '${attrMatch[1]}${attrMatch[2]}$escaped${attrMatch[2]}';
    });
  });
}

List<ContextMenuButtonItem> _readerMenuItems(
  List<ContextMenuButtonItem> items,
) {
  return items
      .where(
        (item) =>
            item.type == ContextMenuButtonType.copy ||
            item.type == ContextMenuButtonType.selectAll,
      )
      .toList(growable: false);
}

Widget readerTextSelectionMenu(BuildContext context, EditableTextState state) {
  return AdaptiveTextSelectionToolbar.buttonItems(
    buttonItems: _readerMenuItems(state.contextMenuButtonItems),
    anchors: state.contextMenuAnchors,
  );
}

Widget readerPlainRegionContextMenu(
  BuildContext context,
  SelectableRegionState state,
) {
  return AdaptiveTextSelectionToolbar.buttonItems(
    buttonItems: _readerMenuItems(state.contextMenuButtonItems),
    anchors: state.contextMenuAnchors,
  );
}

void _updateReaderTextSelection(
  NovelAnnotationController controller,
  TextSelection selection, {
  required String source,
  required int chapterIndex,
  required String chapterId,
  required int baseOffset,
}) {
  if (!selection.isValid || selection.isCollapsed || chapterIndex < 0) {
    controller.clearSelection();
    return;
  }
  final start = selection.start.clamp(0, source.length);
  final end = selection.end.clamp(0, source.length);
  if (end <= start) {
    controller.clearSelection();
    return;
  }
  final selected = source.substring(start, end);
  final quote = selected.trim();
  if (quote.isEmpty) {
    controller.clearSelection();
    return;
  }
  final leading = selected.length - selected.trimLeft().length;
  final trailing = selected.length - selected.trimRight().length;
  controller.setSelection(
    ReaderAnnotationSelection(
      chapterIndex: chapterIndex,
      chapterId: chapterId,
      start: baseOffset + start + leading,
      end: baseOffset + end - trailing,
      quote: quote,
    ),
  );
}

void _updateReaderRegionSelection(
  NovelAnnotationController controller,
  SelectedContentRange? range, {
  required String source,
  required int chapterIndex,
  required String chapterId,
  required int baseOffset,
  String? html,
}) {
  if (range == null ||
      range.endOffset <= range.startOffset ||
      chapterIndex < 0) {
    controller.clearSelection();
    return;
  }
  if (html != null) {
    final mapped = readerHtmlRangeOffsets(range, html);
    if (mapped == null) {
      controller.clearSelection();
      return;
    }
    controller.setSelection(
      ReaderAnnotationSelection(
        chapterIndex: chapterIndex,
        chapterId: chapterId,
        start: baseOffset + mapped.start,
        end: baseOffset + mapped.end,
        quote: mapped.quote,
      ),
    );
    return;
  }
  final start = range.startOffset.clamp(0, source.length).toInt();
  final end = range.endOffset.clamp(0, source.length).toInt();
  if (end <= start) {
    controller.clearSelection();
    return;
  }
  controller.setSelection(
    ReaderAnnotationSelection(
      chapterIndex: chapterIndex,
      chapterId: chapterId,
      start: baseOffset + start,
      end: baseOffset + end,
      quote: source.substring(start, end),
    ).trimmed(),
  );
}

class ReaderAnnotatedHtmlBody extends StatefulWidget {
  final String html;
  final TextStyle textStyle;
  final double lineHeight;
  final NovelAnnotationController controller;
  final SelectionListenerNotifier notifier;
  final String visibleText;
  final int chapterIndex;
  final String chapterId;
  final int baseOffset;
  final ValueChanged<bool>? onSelectionActiveChanged;
  final GlobalKey selectionKey;
  final VoidCallback onSelectionActivity;

  const ReaderAnnotatedHtmlBody({
    super.key,
    required this.html,
    required this.textStyle,
    required this.lineHeight,
    required this.controller,
    required this.notifier,
    required this.visibleText,
    required this.chapterIndex,
    required this.chapterId,
    required this.baseOffset,
    required this.onSelectionActiveChanged,
    required this.selectionKey,
    required this.onSelectionActivity,
  });

  @override
  State<ReaderAnnotatedHtmlBody> createState() =>
      ReaderAnnotatedHtmlBodyState();
}

class ReaderAnnotatedHtmlBodyState extends State<ReaderAnnotatedHtmlBody> {
  String _selectedQuote = '';

  @override
  void initState() {
    super.initState();
    widget.notifier.addListener(_syncSelection);
  }

  @override
  void didUpdateWidget(covariant ReaderAnnotatedHtmlBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.notifier != widget.notifier) {
      oldWidget.notifier.removeListener(_syncSelection);
      widget.notifier.addListener(_syncSelection);
      _selectedQuote = '';
    }
    if (oldWidget.visibleText != widget.visibleText ||
        oldWidget.chapterIndex != widget.chapterIndex ||
        oldWidget.baseOffset != widget.baseOffset) {
      _selectedQuote = '';
      widget.controller.clearSelection();
    }
  }

  @override
  void dispose() {
    widget.notifier.removeListener(_syncSelection);
    super.dispose();
  }

  void _syncSelection() {
    if (!mounted || !widget.notifier.registered) return;
    _updateReaderRegionSelection(
      widget.controller,
      widget.notifier.selection.range,
      source: widget.visibleText,
      chapterIndex: widget.chapterIndex,
      chapterId: widget.chapterId,
      baseOffset: widget.baseOffset,
      html: widget.html,
    );
  }

  @override
  Widget build(BuildContext context) {
    return SelectionArea(
      key: widget.selectionKey,
      contextMenuBuilder: (context, state) =>
          readerRegionContextMenu(context, state, widget.controller),
      onSelectionChanged: (selected) {
        _selectedQuote = selected?.plainText ?? '';
        widget.onSelectionActiveChanged?.call(_selectedQuote.isNotEmpty);
        _syncSelection();
        widget.onSelectionActivity();
      },
      child: SelectionListener(
        selectionNotifier: widget.notifier,
        child: HtmlWidget(
          widget.html,
          textStyle: widget.textStyle,
          customWidgetBuilder: (element) {
            final id = element.attributes['data-reader-annotation'];
            if (id == null) return null;
            final annotation = widget.controller
                .forChapter(widget.chapterIndex)
                .where((item) => item.id == id)
                .firstOrNull;
            if (annotation == null) return null;
            return InlineCustomWidget(
              child: ReaderAnnotationMark(
                annotation: annotation,
                text: element.text,
                onTap: () => widget.controller.activateAnnotation(annotation),
              ),
            );
          },
          customStylesBuilder: (element) {
            return readerHtmlBlockStyles(
              element,
              lineHeight: widget.lineHeight,
              fontSize: widget.textStyle.fontSize ?? 16,
            );
          },
          renderMode: RenderMode.column,
          enableCaching: true,
        ),
      ),
    );
  }
}

Widget buildRemoteChapterBody(
  BuildContext context,
  String content, {
  double fontSize = 16,
  double lineHeight = 1.8,
  Color? textColor,
  TextScaler? textScaler,
  EdgeInsets contentPadding = EdgeInsets.zero,
  bool alignTopLeft = false,
  bool preserveWhitespace = false,
  String? fullContent,
  ReaderHtmlTextMap Function()? fullContentMap,
  List<NovelAnnotation> annotations = const <NovelAnnotation>[],
  NovelAnnotationController? annotationController,
  int? chapterIndex,
  String chapterId = '',
  int baseOffset = 0,
  SelectionListenerNotifier? selectionNotifier,
  void Function(TextSelection, SelectionChangedCause?)? onSelectionChanged,
  ValueChanged<bool>? onSelectionActiveChanged,
}) {
  final source = preserveWhitespace ? content : content.trim();
  if (source.trim().isEmpty) {
    return const Center(child: Text('正文为空'));
  }
  final textStyle = AppTextStyles.body(
    context,
  ).copyWith(fontSize: fontSize, height: lineHeight, color: textColor);

  Widget buildBody(
    GlobalKey selectionKey,
    VoidCallback onActivity, [
    String? htmlOverride,
  ]) {
    final bodySource = htmlOverride ?? source;
    final Widget body;
    if (source.contains(
      RegExp(r'<(?:p|div|img|br|h[1-6]|section)\b', caseSensitive: false),
    )) {
      final pageText = analyzeReaderHtml(bodySource);
      final visibleText = pageText.visibleText;
      final visibleLength = pageText.map.text.length;
      final chapterAnnotations = annotations
          .where(
            (annotation) =>
                annotation.end > baseOffset &&
                annotation.start < baseOffset + visibleLength,
          )
          .toList();
      // 没有批注时别解析整章：readerHtmlSourceAnnotations 会为换算坐标
      // 把 fullContent 整章建成映射，翻页时每页都做一次就是明显的掉帧来源。
      // 返回的是相对当前页 HTML 节点的偏移，必须用整章坐标传入
      // visibleBaseOffset 换算，不能先减 baseOffset（会二次偏移导致批注消失）。
      final sourceAnnotations = chapterAnnotations.isEmpty
          ? const <NovelAnnotation>[]
          : fullContent == null
          ? readerHtmlSourceAnnotations(
              html: source,
              annotations: chapterAnnotations
                  .map(
                    (annotation) => annotation.copyWith(
                      start: (annotation.start - baseOffset).clamp(
                        0,
                        visibleLength,
                      ),
                      end: (annotation.end - baseOffset).clamp(
                        0,
                        visibleLength,
                      ),
                    ),
                  )
                  .toList(),
              visibleBaseOffset: 0,
            )
          : readerHtmlSourceAnnotations(
              html: fullContent,
              textMap: fullContentMap?.call(),
              annotations: chapterAnnotations,
              visibleBaseOffset: baseOffset,
            );
      final annotatedHtml = sourceAnnotations.isEmpty
          ? bodySource
          : applyReaderAnnotationsToHtml(
              bodySource,
              sourceAnnotations
                  .map(
                    (annotation) => annotation.copyWith(
                      start: annotation.start.clamp(0, visibleText.length),
                      end: annotation.end.clamp(0, visibleText.length),
                    ),
                  )
                  .toList(),
            );
      if (annotationController != null && selectionNotifier != null) {
        body = ReaderAnnotatedHtmlBody(
          html: annotatedHtml,
          textStyle: textStyle,
          lineHeight: lineHeight,
          controller: annotationController,
          notifier: selectionNotifier,
          visibleText: visibleText,
          chapterIndex: chapterIndex ?? -1,
          chapterId: chapterId,
          baseOffset: baseOffset,
          onSelectionActiveChanged: onSelectionActiveChanged,
          selectionKey: selectionKey,
          onSelectionActivity: onActivity,
        );
      } else {
        body = SelectionArea(
          key: selectionKey,
          contextMenuBuilder: annotationController == null
              ? readerPlainRegionContextMenu
              : (context, state) => readerRegionContextMenu(
                  context,
                  state,
                  annotationController,
                ),
          onSelectionChanged: onSelectionActiveChanged == null
              ? null
              : (selected) {
                  onSelectionActiveChanged.call(
                    selected?.plainText.isNotEmpty ?? false,
                  );
                  onActivity();
                },
          child: HtmlWidget(
            annotatedHtml,
            // 字号/行距由阅读设置面板的用户取值覆盖，字族仍要从角色层拿
            textStyle: textStyle,
            customWidgetBuilder: (element) {
              final id = element.attributes['data-reader-annotation'];
              if (id == null || annotationController == null) return null;
              final annotation = annotations
                  .where((item) => item.id == id)
                  .firstOrNull;
              if (annotation == null) return null;
              return InlineCustomWidget(
                child: ReaderAnnotationMark(
                  annotation: annotation,
                  text: element.text,
                  onTap: () =>
                      annotationController.activateAnnotation(annotation),
                ),
              );
            },
            customStylesBuilder: (element) {
              return readerHtmlBlockStyles(
                element,
                lineHeight: lineHeight,
                fontSize: textStyle.fontSize ?? 16,
              );
            },
            renderMode: RenderMode.column,
            enableCaching: true,
          ),
        );
      }
    } else if (annotationController == null) {
      // 旧远程对话框不传批注参数，保持原来的 SelectableText 与复制/全选菜单。
      body = SelectableText(
        source,
        style: textStyle,
        textScaler: textScaler,
        contextMenuBuilder: readerTextSelectionMenu,
        onSelectionChanged: onSelectionChanged,
      );
    } else {
      final localAnnotations = annotations
          .where(
            (annotation) =>
                annotation.end > baseOffset &&
                annotation.start < baseOffset + source.length,
          )
          .toList();
      body = ReaderAnnotatedSelectableText(
        key: selectionKey,
        spans: <TextSpan>[TextSpan(text: source)],
        annotations: localAnnotations
            .map(
              (annotation) => annotation.copyWith(
                start: (annotation.start - baseOffset).clamp(0, source.length),
                end: (annotation.end - baseOffset).clamp(0, source.length),
              ),
            )
            .toList(),
        onAnnotationTap: (local) => annotationController.activateAnnotation(
          localAnnotations.firstWhere((item) => item.id == local.id),
        ),
        style: textStyle,
        textScaler: textScaler,
        contextMenuBuilder: (context, state) =>
            readerTextContextMenu(context, state, annotationController),
        onSelectionChanged: (selection, cause) {
          onSelectionChanged?.call(selection, cause);
          _updateReaderTextSelection(
            annotationController,
            selection,
            source: source,
            chapterIndex: chapterIndex ?? -1,
            chapterId: chapterId,
            baseOffset: baseOffset,
          );
          onActivity();
        },
      );
    }

    return body;
  }

  Widget paddedBody(GlobalKey selectionKey, VoidCallback onActivity) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final contentWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth - contentPadding.horizontal
            : 0.0;
        final preparedSource = prepareReaderHtmlForWidth(
          source,
          maxWidth: contentWidth,
        );
        return Padding(
          padding: contentPadding,
          child: alignTopLeft
              ? Align(
                  alignment: Alignment.topLeft,
                  child: buildBody(selectionKey, onActivity, preparedSource),
                )
              : buildBody(selectionKey, onActivity, preparedSource),
        );
      },
    );
  }

  if (annotationController == null) {
    return paddedBody(GlobalKey(), () {});
  }
  return ReaderAnnotationSelectionBubble(
    controller: annotationController,
    childBuilder: paddedBody,
    ownsAnnotation: (annotation) =>
        annotation.chapterIndex == chapterIndex &&
        annotation.start < baseOffset + readerHtmlVisibleText(source).length &&
        annotation.end > baseOffset,
  );
}
