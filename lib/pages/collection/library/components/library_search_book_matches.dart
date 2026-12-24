import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/core/utils/size_utils.dart';

/// 单本书在正文搜索中的一条匹配概览。
class LibrarySearchBookMatch {
  const LibrarySearchBookMatch({
    required this.chapterIndex,
    required this.chapterTitle,
    required this.position,
    required this.snippet,
  });

  final int chapterIndex;
  final String chapterTitle;
  final int position;
  final String snippet;

  /// 解析节点侧 `search_in_novel` 返回的原始 map。
  factory LibrarySearchBookMatch.fromNodePayload(Map<String, dynamic> raw) {
    return LibrarySearchBookMatch(
      chapterIndex: int.tryParse('${raw['chapter_index'] ?? 0}') ?? 0,
      chapterTitle: '${raw['chapter_title'] ?? ''}'.trim(),
      position: int.tryParse('${raw['position'] ?? 0}') ?? 0,
      snippet: '${raw['snippet'] ?? ''}'.trim(),
    );
  }
}

/// 展开后的某本书正文匹配概览列表。
class LibrarySearchExpandedPanel extends StatelessWidget {
  const LibrarySearchExpandedPanel({
    super.key,
    required this.keyword,
    required this.loading,
    required this.matches,
    required this.error,
    required this.onTapMatch,
  });

  final String keyword;
  final bool loading;
  final List<LibrarySearchBookMatch> matches;
  final String? error;
  final void Function(LibrarySearchBookMatch match) onTapMatch;

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    return Container(
      key: const ValueKey('library-search-book-matches'),
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(
        metrics.kSpace16,
        0,
        metrics.kSpace16,
        metrics.kSpace10,
      ),
      child: Padding(
        padding: EdgeInsets.only(left: scaleW(54)),
        child: _buildContent(context, semantic, metrics),
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    AppSemantic semantic,
    ThemeMetrics metrics,
  ) {
    if (loading) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: metrics.kSpace6),
        child: Row(
          children: [
            SizedBox(
              width: metrics.kSpace12,
              height: metrics.kSpace12,
              child: CircularProgressIndicator(
                strokeWidth: metrics.strokeRegular,
              ),
            ),
            SizedBox(width: metrics.kSpace8),
            Text('正在加载正文结果…', style: AppTextStyles.caption(context)),
          ],
        ),
      );
    }
    if (error != null && error!.isNotEmpty) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: metrics.kSpace6),
        child: Text(
          '加载失败: $error',
          style: AppTextStyles.caption(context).copyWith(
            color: semantic.danger.color,
          ),
        ),
      );
    }
    if (matches.isEmpty) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: metrics.kSpace6),
        child: Text('没有找到具体正文匹配', style: AppTextStyles.caption(context)),
      );
    }
    const maxVisible = 50;
    final visible = matches.length > maxVisible
        ? matches.sublist(0, maxVisible)
        : matches;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final match in visible)
          _MatchTile(
            keyword: keyword,
            match: match,
            onTap: () => onTapMatch(match),
          ),
        if (matches.length > maxVisible)
          Padding(
            padding: EdgeInsets.only(top: metrics.kSpace4),
            child: Text(
              '仅显示前 $maxVisible 条，共 ${matches.length} 条匹配',
              style: AppTextStyles.caption(
                context,
              ).copyWith(color: semantic.textTertiary),
            ),
          ),
      ],
    );
  }
}

class _MatchTile extends StatelessWidget {
  const _MatchTile({
    required this.keyword,
    required this.match,
    required this.onTap,
  });

  final String keyword;
  final LibrarySearchBookMatch match;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    return InkWell(
      onTap: onTap,
      borderRadius: metrics.radius8,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: metrics.kSpace6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PrivateText(
              match.chapterTitle.isEmpty ? '第 ${match.chapterIndex + 1} 章' : match.chapterTitle,
              maxLines: 1,
              style: AppTextStyles.caption(context).copyWith(
                color: semantic.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
            SizedBox(height: metrics.kSpace2),
            _HighlightedSnippet(snippet: match.snippet, keyword: keyword),
          ],
        ),
      ),
    );
  }
}

/// 在摘要里用主题强调色高亮搜索关键词。
class _HighlightedSnippet extends StatelessWidget {
  const _HighlightedSnippet({required this.snippet, required this.keyword});

  final String snippet;
  final String keyword;

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final base = AppTextStyles.caption(context).copyWith(
      color: semantic.textSecondary,
    );
    final query = keyword.trim();
    if (query.isEmpty || snippet.isEmpty) {
      return PrivateText(snippet, maxLines: 2, style: base);
    }
    final prefs = getIt.isRegistered<MediaPrefsService>()
        ? getIt<MediaPrefsService>()
        : null;
    Widget buildSnippet({required bool hidden}) {
      if (hidden) {
        return Text(
          kPrivacyHiddenText,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: base,
        );
      }
      final regex = RegExp(RegExp.escape(query), caseSensitive: false);
      final spans = <TextSpan>[];
      var cursor = 0;
      for (final match in regex.allMatches(snippet)) {
        if (match.start > cursor) {
          spans.add(TextSpan(text: snippet.substring(cursor, match.start)));
        }
        spans.add(
          TextSpan(
            text: snippet.substring(match.start, match.end),
            style: TextStyle(
              color: semantic.accent,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
        cursor = match.end;
      }
      if (cursor < snippet.length) {
        spans.add(TextSpan(text: snippet.substring(cursor)));
      }
      return RichText(
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        text: TextSpan(style: base, children: spans),
      );
    }

    if (prefs == null) return buildSnippet(hidden: false);
    return Obx(
      () => buildSnippet(hidden: prefs.privacyMode.value),
    );
  }
}
