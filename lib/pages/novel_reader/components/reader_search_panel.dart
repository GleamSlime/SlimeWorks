import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/pages/novel_reader/components/reader_theme.dart';

class ReaderSearchResult {
  const ReaderSearchResult({
    required this.chapterIndex,
    required this.chapterTitle,
    required this.snippet,
    this.position = -1,
    this.resultIndex = -1,
  });

  final int chapterIndex;
  final String chapterTitle;
  final String snippet;
  final int position;
  final int resultIndex;
}

class ReaderSearchPanel extends StatefulWidget {
  const ReaderSearchPanel({
    super.key,
    required this.onSearch,
    required this.history,
    required this.paperColor,
    required this.onSelected,
    this.initialQuery = '',
    this.onSearchCompleted,
    this.onClose,
  });

  final Future<List<ReaderSearchResult>> Function(String keyword) onSearch;
  final List<String> history;
  final Color paperColor;
  final ValueChanged<ReaderSearchResult> onSelected;
  final String initialQuery;
  final void Function(String keyword, List<ReaderSearchResult> results)?
  onSearchCompleted;
  final VoidCallback? onClose;

  @override
  State<ReaderSearchPanel> createState() => _ReaderSearchPanelState();
}

class _ReaderSearchPanelState extends State<ReaderSearchPanel> {
  late final TextEditingController _controller;
  Timer? _debounce;
  bool _loading = false;
  String? _error;
  String _query = '';
  List<ReaderSearchResult> _results = const [];
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialQuery);
    _query = widget.initialQuery;
    if (_query.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _search(_query));
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search(String value) async {
    _debounce?.cancel();
    final query = value.trim();
    if (query.isEmpty) return;
    final requestId = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
      _query = query;
    });
    try {
      final results = await widget.onSearch(query);
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _results = results;
        _loading = false;
      });
      widget.onSearchCompleted?.call(query, results);
    } catch (error) {
      if (!mounted || requestId != _requestId) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    if (value.trim().isEmpty) {
      _requestId++;
      setState(() {
        _query = '';
        _results = const [];
        _error = null;
        _loading = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 500), () => _search(value));
  }

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    return SafeArea(
      top: false,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.78,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                scaleW(16),
                scaleW(16),
                scaleW(16),
                scaleW(8),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      '在本书中搜索',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  if (widget.onClose != null)
                    IconButton(
                      tooltip: '关闭搜索',
                      onPressed: widget.onClose,
                      icon: DrawIcon(StrokeIcons.close),
                    ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: scaleW(16)),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      autofocus: widget.initialQuery.isEmpty,
                      textInputAction: TextInputAction.search,
                      onChanged: _onChanged,
                      onSubmitted: _search,
                      style: TextStyle(color: semantic.textPrimary),
                      decoration: InputDecoration(
                        hintText: '输入关键词',
                        hintStyle: TextStyle(color: semantic.textTertiary),
                        prefixIcon: Icon(
                          Icons.search,
                          color: semantic.textTertiary,
                        ),
                        filled: true,
                        fillColor: semantic.surfaceSunken,
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                  SizedBox(width: scaleW(8)),
                  FilledButton(
                    onPressed: _loading
                        ? null
                        : () => _search(_controller.text),
                    child: _loading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('搜索'),
                  ),
                ],
              ),
            ),
            if (widget.history.isNotEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  scaleW(16),
                  scaleW(12),
                  scaleW(16),
                  0,
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: scaleW(8),
                    runSpacing: scaleW(4),
                    children: [
                      for (final keyword in widget.history)
                        ActionChip(
                          label: Text(keyword),
                          onPressed: () {
                            _controller.text = keyword;
                            _controller.selection = TextSelection.collapsed(
                              offset: keyword.length,
                            );
                            _search(keyword);
                          },
                        ),
                    ],
                  ),
                ),
              ),
            if (_query.isNotEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(
                  scaleW(16),
                  scaleW(12),
                  scaleW(16),
                  scaleW(8),
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '本书包含“$_query”的搜索结果 · ${_results.length}',
                    style: TextStyle(
                      fontSize: 12,
                      color: semantic.textTertiary,
                    ),
                  ),
                ),
              ),
            Expanded(
              child: _error != null
                  ? Center(child: Text('搜索失败：$_error'))
                  : _results.isEmpty
                  ? Center(
                      child: Text(
                        _loading
                            ? '正在搜索…'
                            : _query.isEmpty
                            ? '输入关键词后搜索，历史记录全部书籍共享'
                            : '没有找到匹配内容',
                      ),
                    )
                  : ListView.builder(
                      padding: EdgeInsets.only(bottom: scaleW(24)),
                      itemCount: _results.length,
                      itemBuilder: (context, index) {
                        final result = _results[index];
                        final showChapter =
                            index == 0 ||
                            _results[index - 1].chapterIndex !=
                                result.chapterIndex;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (showChapter)
                              Container(
                                width: double.infinity,
                                color: semantic.surface,
                                padding: EdgeInsets.symmetric(
                                  horizontal: scaleW(16),
                                  vertical: scaleW(10),
                                ),
                                child: Text(
                                  result.chapterTitle
                                      .replaceAll(RegExp(r'<[^>]+>'), '')
                                      .trim(),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: semantic.accent,
                                  ),
                                ),
                              ),
                            ListTile(
                              title: _highlightedSnippet(
                                result.snippet,
                                _query,
                              ),
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: scaleW(16),
                                vertical: scaleW(8),
                              ),
                              onTap: () => widget.onSelected(result),
                            ),
                            const Divider(height: 1),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _highlightedSnippet(String snippet, String query) {
    final highlight = AppSemantic.of(context).accent;
    final lower = snippet.toLowerCase();
    final needle = query.toLowerCase();
    final spans = <TextSpan>[];
    var start = 0;
    while (start < snippet.length) {
      final index = lower.indexOf(needle, start);
      if (index < 0) {
        spans.add(TextSpan(text: snippet.substring(start)));
        break;
      }
      if (index > start) {
        spans.add(TextSpan(text: snippet.substring(start, index)));
      }
      spans.add(
        TextSpan(
          text: snippet.substring(index, index + query.length),
          style: TextStyle(color: highlight, fontWeight: FontWeight.bold),
        ),
      );
      start = index + query.length;
    }
    return Text.rich(
      TextSpan(children: spans),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
  }
}

Future<void> showReaderSearchPanel({
  required BuildContext context,
  required Future<List<ReaderSearchResult>> Function(String keyword) onSearch,
  required List<String> history,
  required Color paperColor,
  required ValueChanged<ReaderSearchResult> onSelected,
  String initialQuery = '',
  void Function(String keyword, List<ReaderSearchResult> results)?
  onSearchCompleted,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    // 拖拽柄由 BottomSheet 的同一个 Material 承载；外壳直接使用纸张色，
    // 不能透明后再让正文另铺一层，否则柄区与正文会出现两层底色和圆角。
    backgroundColor: paperColor,
    clipBehavior: Clip.antiAlias,
    showDragHandle: true,
    builder: (sheetContext) => ReaderPaperTheme(
      paperColor: paperColor,
      child: ReaderSearchPanel(
        onSearch: onSearch,
        history: history,
        paperColor: paperColor,
        onSelected: (result) {
          Navigator.of(sheetContext).pop();
          onSelected(result);
        },
        initialQuery: initialQuery,
        onSearchCompleted: onSearchCompleted,
      ),
    ),
  );
}
