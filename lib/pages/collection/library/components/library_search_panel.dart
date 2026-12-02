import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/src/rust/api/novel_reader.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

class LibrarySearchPanel extends StatelessWidget {
  const LibrarySearchPanel({
    super.key,
    required this.viewModel,
    required this.onOpen,
  });

  final NovelLibraryViewModel viewModel;
  final ValueChanged<NovelMetadata> onOpen;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return Obx(() {
      final query = viewModel.searchQuery.value;
      if (query.isEmpty) {
        return Material(
          color: s.surface,
          elevation: 2,
          shadowColor: s.shadowKey,
          child: Padding(
            padding: EdgeInsets.all(AppTheme.metrics.kSpace16),
            child: viewModel.librarySearchHistory.isEmpty
                ? Text(
                    '输入书名关键词，结果会随输入实时更新',
                    style: AppTextStyles.role(
                      context,
                      fontSize: appMetrics.fontSize12,
                      color: s.textTertiary,
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '搜索历史',
                        style: AppTextStyles.role(
                          context,
                          fontSize: appMetrics.fontSize12,
                          weight: FontWeight.w600,
                          color: s.textSecondary,
                        ),
                      ),
                      SizedBox(height: AppTheme.metrics.kSpace8),
                      Wrap(
                        spacing: AppTheme.metrics.kSpace8,
                        runSpacing: AppTheme.metrics.kSpace4,
                        children: [
                          for (final keyword in viewModel.librarySearchHistory)
                            ActionChip(
                              label: Text(keyword),
                              onPressed: () {
                                viewModel.setLibrarySearchQuery(keyword);
                                // 全文模式下点历史词应与回车一致，直接重扫
                                if (viewModel.searchByContent.value) {
                                  unawaited(
                                    viewModel.searchInContent(keyword),
                                  );
                                }
                              },
                            ),
                        ],
                      ),
                    ],
                  ),
          ),
        );
      }

      final results = viewModel.librarySearchResults;
      final selectedId = viewModel.selectedLibrarySearchId.value;
      final contentMode = viewModel.searchByContent.value;
      final searching = viewModel.isSearching.value;
      final progress = viewModel.searchProgress.value;
      final completed = viewModel.searchCompleted.value;
      final total = viewModel.searchTotal.value;
      final resultLabel = contentMode && searching
          ? '正在搜索正文... ${(progress * 100).toStringAsFixed(0)}%（$completed / $total）'
          : '找到 ${results.length} 本书籍';
      final emptyLabel = contentMode
          ? (searching ? '正在逐本扫描正文，请稍候' : '没有找到包含关键词的书籍，按回车重新搜索')
          : '没有找到匹配书籍';
      return Material(
        key: const ValueKey<String>('library-search-panel'),
        color: s.surface,
        elevation: 3,
        shadowColor: s.shadowKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                AppTheme.metrics.kSpace16,
                AppTheme.metrics.kSpace12,
                AppTheme.metrics.kSpace16,
                AppTheme.metrics.kSpace4,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      resultLabel,
                      key: const ValueKey<String>('library-search-result-count'),
                      style: AppTextStyles.role(
                        context,
                        fontSize: appMetrics.fontSize12,
                        weight: FontWeight.w600,
                        color: s.textSecondary,
                      ),
                    ),
                  ),
                  if (searching)
                    TextButton(
                      onPressed: viewModel.cancelSearch,
                      child: const Text('取消'),
                    ),
                ],
              ),
            ),
            if (results.isEmpty)
              Padding(
                padding: EdgeInsets.all(AppTheme.metrics.kSpace24),
                child: Text(
                  emptyLabel,
                  textAlign: TextAlign.center,
                  style: AppTextStyles.role(
                    context,
                    fontSize: appMetrics.fontSize13,
                    color: s.textTertiary,
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: scaleW(280)),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: results.length,
                  itemBuilder: (context, index) {
                    final novel = results[index];
                    final selected = novel.id == selectedId;
                    return ListTile(
                      selected: selected,
                      selectedTileColor: s.accentContainer,
                      leading: DrawIcon(
                        StrokeIcons.menuBook,
                        color: selected ? s.accent : s.textSecondary,
                      ),
                      title: Text(
                        novel.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: novel.tags.isEmpty
                          ? null
                          : Text(
                              novel.tags.join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                      trailing: selected
                          ? DrawIcon(StrokeIcons.chevronRight, color: s.accent)
                          : null,
                      onTap: () {
                        viewModel.selectLibrarySearchNovel(novel.id);
                        onOpen(novel);
                      },
                    );
                  },
                ),
              ),
          ],
        ),
      );
    });
  }
}

class LibrarySearchNavigator extends StatelessWidget {
  const LibrarySearchNavigator({
    super.key,
    required this.viewModel,
    required this.onNavigate,
  });

  final NovelLibraryViewModel viewModel;
  final ValueChanged<int> onNavigate;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return Obx(() {
      final count = viewModel.librarySearchResults.length;
      if (count == 0) return const SizedBox.shrink();
      final selectedIndex = viewModel.selectedLibrarySearchIndex;
      final hasSelection = selectedIndex >= 0;
      final index = hasSelection ? selectedIndex : 0;
      return Material(
        key: const ValueKey<String>('library-search-navigator'),
        color: s.surface,
        elevation: 4,
        shadowColor: s.shadowKey,
        borderRadius: appMetrics.radius12,
        child: Column(
          children: [
            IconButton(
              key: const ValueKey<String>('library-search-previous'),
              tooltip: '上一个搜索结果',
              onPressed: index > 0 ? () => onNavigate(index - 1) : null,
              icon: DrawIcon(StrokeIcons.expandLess),
            ),
            Text(
              '${index + 1}/$count',
              key: const ValueKey<String>('library-search-position'),
              style: AppTextStyles.role(
                context,
                fontSize: appMetrics.fontSize11,
                color: s.textSecondary,
              ),
            ),
            IconButton(
              key: const ValueKey<String>('library-search-next'),
              tooltip: '下一个搜索结果',
              onPressed: !hasSelection || index < count - 1
                  ? () => onNavigate(hasSelection ? index + 1 : 0)
                  : null,
              icon: DrawIcon(StrokeIcons.expandMore),
            ),
            IconButton(
              tooltip: '关闭搜索结果',
              onPressed: viewModel.closeLibrarySearch,
              icon: DrawIcon(StrokeIcons.close),
            ),
          ],
        ),
      );
    });
  }
}
