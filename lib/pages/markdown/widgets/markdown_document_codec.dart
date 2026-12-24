import 'package:super_editor/super_editor.dart';

/// 富文本无法安全表达的 Markdown 块，原样保存在节点正文中。
///
/// 节点仍参与 SuperEditor 的选择、删除和序列化，但使用只读原文组件，
/// 避免解析器把扩展语法或 HTML 静默改名、转义或删除。
class MarkdownRawBlockNode extends BlockNode {
  MarkdownRawBlockNode({required this.id, required this.markdown});

  @override
  final String id;

  final String markdown;

  @override
  String? copyContent(NodeSelection selection) {
    if (selection is! UpstreamDownstreamNodeSelection ||
        selection.isCollapsed) {
      return null;
    }
    return markdown;
  }

  @override
  DocumentNode copyWithAddedMetadata(Map<String, dynamic> newProperties) =>
      MarkdownRawBlockNode(id: id, markdown: markdown);

  @override
  DocumentNode copyAndReplaceMetadata(Map<String, dynamic> newMetadata) =>
      MarkdownRawBlockNode(id: id, markdown: markdown);
}

class MarkdownCodeLanguageMetadata {
  const MarkdownCodeLanguageMetadata._();

  static const String key = 'slimeMarkdownCodeLanguage';
}

/// SuperEditor Markdown 适配层。
///
/// 保存到节点的始终是 Markdown；Document 只存在于编辑会话内。默认序列化器
/// 会丢弃围栏代码语言，因此这里在代码节点 metadata 中保留语言并优先输出。
class MarkdownDocumentCodec {
  const MarkdownDocumentCodec();

  MutableDocument decode(String source) {
    final protected = _scan(source);
    final document = deserializeMarkdownToDocument(protected.markdown);
    _restoreCodeLanguages(document, protected.codeLanguages);
    _replaceRawMarkers(
      document,
      protected.rawBlocks,
      protected.rawMarkerPrefix,
    );
    return document;
  }

  String encodeSelection(Document document, DocumentSelection selection) =>
      _serialize(document, selection: selection);

  String encode(Document document) {
    final markdown = _serialize(document);
    final rawBlocks = document
        .whereType<MarkdownRawBlockNode>()
        .map((node) => node.markdown)
        .toList();
    final markerPrefix = _uniqueMarkerPrefix(markdown, 'SLIMERAWPROTECT');
    var protected = markdown;
    for (var i = 0; i < rawBlocks.length; i++) {
      protected = protected.replaceFirst(rawBlocks[i], '$markerPrefix$i');
    }
    final normalized = _normalizeStrikethrough(protected);
    var restored = normalized;
    for (var i = 0; i < rawBlocks.length; i++) {
      restored = restored.replaceFirst('$markerPrefix$i', rawBlocks[i]);
    }
    return restored;
  }

  String _serialize(Document document, {DocumentSelection? selection}) =>
      serializeDocumentToMarkdown(
        document,
        selection: selection,
        customNodeSerializers: [
          _RawBlockSerializer(),
          _CodeLanguageSerializer(),
        ],
      );

  /// SuperEditor 默认输出单波浪线；统一为 GitHub/CommonMark 常用的 `~~`。
  /// 围栏代码和 raw block 内的字面量不能改写。
  String _normalizeStrikethrough(String source) {
    final lines = source.split('\n');
    final output = <String>[];
    var inFence = false;
    var fenceMarker = '';
    final pattern = RegExp(r'(?<!\\)(?<!~)~(?!~)([^~\n]+)(?<!~)~(?!~)');
    for (final line in lines) {
      final fence = RegExp(r'^\s*(```+|~~~+)').firstMatch(line);
      if (fence != null) {
        final marker = fence.group(1)!;
        if (!inFence) {
          inFence = true;
          fenceMarker = marker[0] * marker.length;
        } else if (RegExp(
          '^\\s*${RegExp.escape(fenceMarker[0])}{${fenceMarker.length},}\\s*\$',
        ).hasMatch(line)) {
          inFence = false;
        }
        output.add(line);
        continue;
      }
      output.add(
        inFence
            ? line
            : line.replaceAllMapped(
                pattern,
                (match) => '~~${match.group(1)}~~',
              ),
      );
    }
    return output.join('\n');
  }

  _ProtectedMarkdown _scan(String source) {
    final lines = source.split('\n');
    final output = <String>[];
    final rawBlocks = <String>[];
    final codeLanguages = <String>[];
    final rawMarkerPrefix = _uniqueMarkerPrefix(source, 'SLIMERAWBLOCK');

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final fence = RegExp(r'^\s*(```+|~~~+)\s*([^`]*)$').firstMatch(line);
      if (fence != null) {
        final marker = fence.group(1)!;
        final language = fence.group(2)!.trim();
        codeLanguages.add(language);
        output.add(line);
        i = _appendFencedCode(lines, i, marker, output);
        continue;
      }

      if (_startsRawBlock(lines, i)) {
        final end = _rawBlockEnd(lines, i);
        final raw = lines.sublist(i, end + 1).join('\n');
        final marker = '$rawMarkerPrefix${rawBlocks.length}TOKEN';
        rawBlocks.add(raw);
        if (output.isNotEmpty && output.last.isNotEmpty) output.add('');
        output.add(marker);
        if (end < lines.length - 1) output.add('');
        i = end;
        continue;
      }

      output.add(line);
    }

    return _ProtectedMarkdown(
      output.join('\n'),
      rawBlocks,
      codeLanguages,
      rawMarkerPrefix,
    );
  }

  int _appendFencedCode(
    List<String> lines,
    int start,
    String marker,
    List<String> output,
  ) {
    final pattern = RegExp(
      '^\\s*${RegExp.escape(marker[0])}{${marker.length},}\\s*\$',
    );
    for (var i = start + 1; i < lines.length; i++) {
      output.add(lines[i]);
      if (pattern.hasMatch(lines[i])) return i;
    }
    return lines.length - 1;
  }

  bool _startsRawBlock(List<String> lines, int index) {
    final trimmed = lines[index].trimLeft();
    return trimmed.startsWith('<!--') ||
        RegExp(
          r'^<(?:div|section|article|details|summary|table|script|style|iframe|html|body|head)\b',
          caseSensitive: false,
        ).hasMatch(trimmed) ||
        RegExp(r'^:::\s*[A-Za-z]').hasMatch(trimmed) ||
        RegExp(r'^\$\$').hasMatch(trimmed);
  }

  int _rawBlockEnd(List<String> lines, int start) {
    final first = lines[start].trimLeft();
    if (first.startsWith('<!--')) {
      for (var i = start; i < lines.length; i++) {
        if (lines[i].contains('-->')) return i;
      }
    } else if (first.startsWith(':::')) {
      for (var i = start + 1; i < lines.length; i++) {
        if (RegExp(r'^:::\s*$').hasMatch(lines[i])) return i;
      }
    } else if (first.startsWith(r'$$')) {
      for (var i = start + 1; i < lines.length; i++) {
        if (lines[i].trim().endsWith(r'$$')) return i;
      }
    } else {
      final tag = RegExp(r'^<([A-Za-z][\w-]*)').firstMatch(first)?.group(1);
      if (tag != null) {
        final closing = RegExp('</$tag\\s*>', caseSensitive: false);
        for (var i = start; i < lines.length; i++) {
          if (closing.hasMatch(lines[i])) return i;
        }
      }
    }
    return start;
  }

  void _restoreCodeLanguages(MutableDocument document, List<String> languages) {
    var codeIndex = 0;
    for (final node in document.toList(growable: false)) {
      if (node is ParagraphNode &&
          node.getMetadataValue(NodeMetadata.blockType) == codeAttribution) {
        final language = codeIndex < languages.length
            ? languages[codeIndex]
            : '';
        codeIndex++;
        if (language.isNotEmpty) {
          document.replaceNodeById(
            node.id,
            ParagraphNode(
              id: node.id,
              text: node.text,
              metadata: {
                ...node.metadata,
                MarkdownCodeLanguageMetadata.key: language,
              },
            ),
          );
        }
      }
    }
  }

  String _uniqueMarkerPrefix(String source, String base) {
    var prefix = base;
    var attempt = 0;
    while (source.contains(prefix)) {
      attempt++;
      prefix = '$base${attempt}_';
    }
    return prefix;
  }

  void _replaceRawMarkers(
    MutableDocument document,
    List<String> rawBlocks,
    String markerPrefix,
  ) {
    final pattern = RegExp('^${RegExp.escape(markerPrefix)}(\\d+)TOKEN\$');
    for (final node in document.toList(growable: false)) {
      if (node is! ParagraphNode) continue;
      final match = pattern.firstMatch(node.text.toPlainText().trim());
      if (match == null) continue;
      final index = int.tryParse(match.group(1) ?? '');
      if (index == null || index >= rawBlocks.length) continue;
      document.replaceNodeById(
        node.id,
        MarkdownRawBlockNode(id: node.id, markdown: rawBlocks[index]),
      );
    }
  }
}

class _ProtectedMarkdown {
  const _ProtectedMarkdown(
    this.markdown,
    this.rawBlocks,
    this.codeLanguages,
    this.rawMarkerPrefix,
  );

  final String markdown;
  final List<String> rawBlocks;
  final List<String> codeLanguages;
  final String rawMarkerPrefix;
}

class _RawBlockSerializer
    extends NodeTypedDocumentNodeMarkdownSerializer<MarkdownRawBlockNode> {
  @override
  String doSerialization(
    Document document,
    MarkdownRawBlockNode node, {
    NodeSelection? selection,
  }) {
    if (selection is UpstreamDownstreamNodeSelection && selection.isCollapsed) {
      return '';
    }
    return node.markdown;
  }
}

class _CodeLanguageSerializer extends DocumentNodeMarkdownSerializer {
  @override
  String? serialize(
    Document document,
    DocumentNode node, {
    NodeSelection? selection,
  }) {
    if (node is! ParagraphNode ||
        node.getMetadataValue(NodeMetadata.blockType) != codeAttribution) {
      return null;
    }
    final language = node.getMetadataValue(MarkdownCodeLanguageMetadata.key);
    if (language is! String || language.isEmpty) return null;
    if (selection != null && selection is! TextNodeSelection) return '';
    final textSelection = selection as TextNodeSelection?;
    if (textSelection != null && textSelection.isCollapsed) return '';
    final code =
        (textSelection != null
                ? node.text.copyText(textSelection.start, textSelection.end)
                : node.text)
            .toPlainText();
    return '```$language\n${code.trimRight()}\n```';
  }
}
