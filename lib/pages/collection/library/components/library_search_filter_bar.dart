import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/models/novel_details.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

/// 搜索结果页筛选条：书籍类型（格式/分类）与标签，与关键词组合生效。
class LibrarySearchFilterBar extends StatelessWidget {
  const LibrarySearchFilterBar({
    super.key,
    required this.viewModel,
    required this.results,
  });

  final NovelLibraryViewModel viewModel;

  /// 当前关键词命中的未筛选结果，用于生成分类与标签候选项。
  final List<NovelMetadata> results;

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    return Obx(() {
      final selectedFormats = viewModel.searchResultFormats.toList();
      final categoryCount = viewModel.searchResultCategories.length;
      final tagCount = viewModel.searchResultTags.length;
      return Padding(
        padding: EdgeInsets.fromLTRB(
          metrics.kSpace16,
          0,
          metrics.kSpace16,
          metrics.kSpace8,
        ),
        child: Wrap(
          spacing: metrics.kSpace8,
          runSpacing: metrics.kSpace6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '类型',
              style: AppTextStyles.caption(context).copyWith(
                color: semantic.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              '格式',
              style: AppTextStyles.caption(context).copyWith(
                color: semantic.textSecondary,
              ),
            ),
            for (final format in NovelFormat.values)
              FilterChip(
                key: ValueKey('library-search-format-${format.name}'),
                label: Text(_formatLabel(format)),
                selected: selectedFormats.contains(format.name),
                onSelected: (_) => viewModel.toggleSearchResultFormat(
                  format.name,
                ),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ActionChip(
              key: const ValueKey('library-search-filter-category'),
              label: Text(categoryCount == 0 ? '分类' : '分类 $categoryCount'),
              onPressed: () => _openCategoryDialog(context),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            ActionChip(
              key: const ValueKey('library-search-filter-tag'),
              label: Text(tagCount == 0 ? '标签' : '标签 $tagCount'),
              onPressed: () => _openTagDialog(context),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            if (selectedFormats.isNotEmpty ||
                categoryCount > 0 ||
                tagCount > 0)
              TextButton(
                key: const ValueKey('library-search-filter-clear'),
                onPressed: viewModel.clearSearchResultFilters,
                child: const Text('清除筛选'),
              ),
          ],
        ),
      );
    });
  }

  /// 格式枚举转展示文案。
  String _formatLabel(NovelFormat format) => format.name.toUpperCase();

  /// 弹出分类筛选弹窗（文件夹与类型分类）。
  Future<void> _openCategoryDialog(BuildContext context) async {
    final options = viewModel.searchResultCategoryOptions(results);
    final metrics = AppTheme.metrics;
    final dialogWidth =
        (MediaQuery.sizeOf(context).width * 0.8).clamp(240.0, 420.0);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('筛选分类'),
        content: SizedBox(
          width: dialogWidth,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.5,
            ),
            child: options.isEmpty
                ? const Text('当前结果暂无分类')
                : SingleChildScrollView(
                    child: Obx(
                      () => Wrap(
                        spacing: metrics.kSpace8,
                        runSpacing: metrics.kSpace8,
                        children: [
                          for (final option in options)
                            FilterChip(
                              key: ValueKey(
                                'library-search-category-${option.key}',
                              ),
                              label: Text(option.label),
                              selected: viewModel.searchResultCategories
                                  .contains(option.key),
                              onSelected: (_) => viewModel
                                  .toggleSearchResultCategory(option.key),
                            ),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }

  /// 弹出标签筛选弹窗（当前结果中的全部标签）。
  Future<void> _openTagDialog(BuildContext context) async {
    final tags = viewModel.searchResultAvailableTags(results);
    final metrics = AppTheme.metrics;
    final dialogWidth =
        (MediaQuery.sizeOf(context).width * 0.8).clamp(240.0, 420.0);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('筛选标签'),
        content: SizedBox(
          width: dialogWidth,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.5,
            ),
            child: tags.isEmpty
                ? const Text('当前结果暂无标签')
                : SingleChildScrollView(
                    child: Obx(
                      () => Wrap(
                        spacing: metrics.kSpace8,
                        runSpacing: metrics.kSpace8,
                        children: [
                          for (final tag in tags)
                            FilterChip(
                              key: ValueKey('library-search-tag-$tag'),
                              label: Text(tag),
                              selected: viewModel.searchResultTags.contains(tag),
                              onSelected: (_) =>
                                  viewModel.toggleSearchResultTag(tag),
                            ),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }
}
