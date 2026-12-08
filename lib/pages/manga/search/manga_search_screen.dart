library;

/// Manga 搜索页面
///
/// 遵循 头部规范：
/// - 搜索输入框置于 titleWidget 位置，不使用 AppBar
/// - 支持搜索历史 Tag（本地存储，上限 20 条）
/// - 支持排序切换

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/breakpoints.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/viewmodels/base_page.dart';
import 'package:slime_works/core/widgets/empty_state.dart';
import 'package:slime_works/core/widgets/glass_menu.dart';
import 'package:slime_works/pages/manga/components/manga_comic_card.dart';
import 'package:slime_works/pages/manga/models/manga_models.dart';
import 'package:slime_works/pages/manga/view_models/manga_search_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';

class MangaSearchScreen extends BasePage<MangaSearchViewModel> {
  const MangaSearchScreen({super.key, this.keyword = '', this.category = ''});

  final String keyword;
  final String category;

  @override
  State<MangaSearchScreen> createState() => _MangaSearchScreenState();
}

class _MangaSearchScreenState extends BasePageState<MangaSearchViewModel, MangaSearchScreen> {
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();
  final _focusNode = FocusNode();

  /// 是否显示历史记录区（无搜索结果时）
  final RxBool _showHistory = false.obs;

  @override
  MangaSearchViewModel createViewModel() => MangaSearchViewModel();

  @override
  Future<void> onPageInit() async {
    _searchController.text = widget.keyword;
    if (widget.keyword.isNotEmpty || widget.category.isNotEmpty) {
      final initCategories = widget.category.isNotEmpty ? [widget.category] : <String>[];
      await viewModel.search(keyword: widget.keyword, categories: initCategories);
    } else {
      _showHistory.value = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusNode.requestFocus());
    }
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >= _scrollController.position.maxScrollExtent - scaleW(200)) {
      viewModel.loadMore();
    }
  }

  Future<void> _doSearch({String? kw}) async {
    final keyword = kw ?? _searchController.text.trim();
    if (keyword.isEmpty) return;
    _searchController.text = keyword;
    _focusNode.unfocus();
    _showHistory.value = false;
    await viewModel.search(keyword: keyword);
  }

  void _clearSearch() {
    _searchController.clear();
    viewModel.results.clear();
    _showHistory.value = true;
    _focusNode.requestFocus();
  }

  ScreenChromeData _buildChromeData(BuildContext context) {
    return ScreenChromeData(
      forceLocalChrome: true,
      leading: IconButton(
        icon: DrawIcon(StrokeIcons.arrowBack),
        onPressed: () {
          if (context.canPop()) context.pop();
        },
      ),
      titleWidget: _SearchInputField(
        controller: _searchController,
        focusNode: _focusNode,
        onSubmitted: (_) => _doSearch(),
        onClear: _clearSearch,
        onChanged: (val) {
          if (val.isEmpty && viewModel.results.isEmpty) {
            _showHistory.value = true;
          }
        },
      ),
      actions: [
        /// 分类过滤按钮（已选时显示数字徽章）
        Obx(
          () => IconButton(
            tooltip: '分类过滤',
            icon: viewModel.selectedCategories.isEmpty
                ? DrawIcon(StrokeIcons.filterList)
                : Badge(
                    label: Text('${viewModel.selectedCategories.length}'),
                    child: DrawIcon(StrokeIcons.filterList),
                  ),
            onPressed: () => _showCategoryFilter(context),
          ),
        ),

        /// 排序按钮（读取 sort.value，Obx 响应式更新）
        Obx(
          () => _SortButton(
            current: viewModel.sort.value,
            onChanged: (sort) {
              if (viewModel.keyword.isNotEmpty || viewModel.selectedCategories.isNotEmpty) {
                viewModel.search(keyword: viewModel.keyword, newSort: sort);
              } else {
                viewModel.sort.value = sort;
              }
            },
          ),
        ),
        IconButton(icon: DrawIcon(StrokeIcons.search), onPressed: _doSearch),
      ],
    );
  }

  /// 分类过滤 BottomSheet
  void _showCategoryFilter(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: AppTheme.metrics.radius16.topLeft),
      ),
      builder: (_) => _CategoryFilterSheet(
        selected: List<String>.from(viewModel.selectedCategories),
        onApply: (cats) {
          viewModel.selectedCategories.assignAll(cats);
          if (viewModel.keyword.isNotEmpty || cats.isNotEmpty) {
            viewModel.search(keyword: viewModel.keyword, categories: cats);
          }
        },
      ),
    );
  }

  @override
  bool get showAppBar => false;

  @override
  Widget buildContent(BuildContext context) {
    return ScreenChrome(
      data: _buildChromeData(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          /// 历史记录区域（无搜索结果时展示）
          Obx(() {
            if (!_showHistory.value) return const SizedBox.shrink();
            return _SearchHistorySection(
              history: viewModel.searchHistory,
              onTap: (tag) => _doSearch(kw: tag),
              onClear: () => viewModel.clearHistory(),
              onDelete: (tag) => viewModel.removeHistory(tag),
            );
          }),

          /// 搜索结果
          Expanded(child: _buildResults(context)),
        ],
      ),
    );
  }

  /// 搜索结果区域（使用 Obx 监听 RxList 变化，修复 loadMore 后列表不更新的问题）
  Widget _buildResults(BuildContext context) {
    final metrics = appMetrics;

    /// isLoading / errorMessage 由基类 GetBuilder 触发重建，此处直接读取
    if (viewModel.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (viewModel.errorMessage != null) {
      return EmptyState(
        icon: StrokeIcons.cloudOff,
        title: '搜索失败',
        description: viewModel.errorMessage,
        action: FilledButton.icon(
          icon: DrawIcon(StrokeIcons.refresh),
          label: const Text('重试'),
          onPressed: () => viewModel.search(keyword: viewModel.keyword),
        ),
      );
    }

    /// 列表数据由 Obx 监听，确保 loadMore 时新条目即时显示
    return Obx(() {
      if (viewModel.results.isEmpty && viewModel.keyword.isNotEmpty) {
        return Center(
          child: Text(
            '没有找到相关漫画',
            style: AppTextStyles.body(context),
          ),
        );
      }
      if (viewModel.results.isEmpty) {
        return const SizedBox.shrink();
      }
      return LayoutBuilder(
        builder: (context, constraints) => GridView.builder(
          controller: _scrollController,
          padding: EdgeInsets.all(metrics.kSpace16),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: gridColumnsFor(
              constraints.maxWidth,
              phone: 3,
              tablet: 5,
              desktop: 6,
            ),
            mainAxisSpacing: metrics.kSpace8,
            crossAxisSpacing: metrics.kSpace8,
            childAspectRatio: 0.6,
          ),
          itemCount: viewModel.results.length + (viewModel.hasMore ? 1 : 0),
          itemBuilder: (ctx, i) {
            if (i >= viewModel.results.length) {
              return Center(
                child: Padding(
                  padding: EdgeInsets.all(metrics.kSpace16),
                  child: const CircularProgressIndicator(),
                ),
              );
            }
            final comic = viewModel.results[i];
            return MangaComicCard(
              comic: comic,
              onTap: () => MangaComicDetailRoute(comicId: comic.id).push(context),
            );
          },
        ),
      );
    });
  }
}

class _SearchInputField extends StatelessWidget {
  const _SearchInputField({
    required this.controller,
    required this.focusNode,
    required this.onSubmitted,
    required this.onClear,
    required this.onChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return AppTextField(
      controller: controller,
      focusNode: focusNode,
      decoration: InputDecoration(
        hintText: '搜索漫画、作者、标签...',
        border: InputBorder.none,
        hintStyle: AppTheme.fieldTextStyle.copyWith(color: s.textTertiary),
        suffixIcon: ListenableBuilder(
          listenable: controller,
          builder: (_, _) => controller.text.isNotEmpty
              ? IconButton(
                  icon: DrawIcon(StrokeIcons.close,
                    size: AppTheme.metrics.iconSize18,
                    color: s.textTertiary,
                  ),
                  onPressed: onClear,
                )
              : const SizedBox.shrink(),
        ),
        isDense: true,
        contentPadding: EdgeInsets.symmetric(vertical: AppTheme.metrics.kSpace8),
      ),
      onSubmitted: onSubmitted,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
    );
  }
}

/// 搜索历史区域（标签云展示）
class _SearchHistorySection extends StatelessWidget {
  const _SearchHistorySection({
    required this.history,
    required this.onTap,
    required this.onClear,
    required this.onDelete,
  });

  final RxList<String> history;
  final ValueChanged<String> onTap;
  final VoidCallback onClear;
  final ValueChanged<String> onDelete;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final metrics = appMetrics;

    return Obx(() {
      if (history.isEmpty) return const SizedBox.shrink();
      return Container(
        padding: EdgeInsets.symmetric(horizontal: metrics.kSpace16, vertical: metrics.kSpace12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                DrawIcon(StrokeIcons.history,
                  size: metrics.iconSize16,
                  color: s.textTertiary,
                ),
                SizedBox(width: metrics.kSpace6),
                Text(
                  '搜索历史',
                  style: AppTextStyles.role(
                    context,
                    fontSize: metrics.fontSize12,
                    color: s.textTertiary,
                    weight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                GestureDetector(
                  onTap: onClear,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DrawIcon(StrokeIcons.deleteSweep,
                        size: metrics.iconSize14,
                        color: s.textDisabled,
                      ),
                      SizedBox(width: metrics.kSpace3),
                      Text(
                        '清空',
                        style: AppTextStyles.caption(context).copyWith(color: s.textDisabled),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            SizedBox(height: metrics.kSpace10),
            Wrap(
              spacing: metrics.kSpace8,
              runSpacing: metrics.kSpace8,
              children: history
                  .map(
                    (tag) => _HistoryTag(
                      label: tag,
                      onTap: () => onTap(tag),
                      onDelete: () => onDelete(tag),
                    ),
                  )
                  .toList(),
            ),
            SizedBox(height: metrics.kSpace4),
          ],
        ),
      );
    });
  }
}

/// 单个历史 Tag 组件
class _HistoryTag extends StatelessWidget {
  const _HistoryTag({required this.label, required this.onTap, required this.onDelete});

  final String label;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final metrics = appMetrics;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: metrics.kSpace10, vertical: metrics.kSpace6),
        decoration: BoxDecoration(
          color: s.surfaceSunken,
          borderRadius: metrics.radius12,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 标签在 Wrap 里，父约束宽度无限，只能给文字加封顶而不是 Flexible。
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: scaleW(140)),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.role(
                  context,
                  fontSize: metrics.fontSize12,
                  color: s.textSecondary,
                ),
              ),
            ),
            SizedBox(width: metrics.kSpace4),
            GestureDetector(
              onTap: onDelete,
              child: DrawIcon(StrokeIcons.close,
                size: metrics.iconSize12,
                color: s.textDisabled,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 排序选择按钮（PopupMenu 展示四种排序方式）
class _SortButton extends StatelessWidget {
  const _SortButton({required this.current, required this.onChanged});

  final MangaSortOrder current;
  final ValueChanged<MangaSortOrder> onChanged;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<MangaSortOrder>(
      tooltip: '排序方式',
      icon: DrawIcon(StrokeIcons.sort),
      initialValue: current,
      onSelected: onChanged,
      itemBuilder: (_) => [
        _buildItem(MangaSortOrder.dateDescending, '最新发布', StrokeIcons.newReleases),
        _buildItem(MangaSortOrder.dateAscending, '最旧发布', StrokeIcons.history),
        _buildItem(MangaSortOrder.likeDescending, '最多点赞', StrokeIcons.favoriteBorder),
        _buildItem(MangaSortOrder.viewDescending, '最多浏览', StrokeIcons.visibility),
      ],
    );
  }

  PopupMenuItem<MangaSortOrder> _buildItem(MangaSortOrder value, String label, StrokeIcon icon) {
    return GlassMenuItem<MangaSortOrder>(
      value: value,
      label: label,
      icon: icon,
      selected: current == value,
    );
  }
}

/// Manga 标准分类列表（来自原项目 CateGoryMgr）
const List<String> _kMangaCategories = [
  '嗶咔漢化',
  '全彩',
  '長篇',
  '同人',
  '短篇',
  '圓神領域',
  '碧藍幻想',
  'CG雜圖',
  '英語 ENG',
  '生肉',
  '純愛',
  '百合花園',
  '耽美花園',
  '偽娘哲學',
  '後宮閃光',
  '扶他樂園',
  '單行本',
  '姐姐系',
  '妹妹系',
  'SM',
  '性轉換',
  '足の恋',
  '人妻',
  'NTR',
  '強暴',
  '非人類',
  '艦隊收藏',
  'Love Live',
  'SAO 刀劍神域',
  'Fate',
  '東方',
  'WEBTOON',
  '禁書目錄',
  '歐美',
  'Cosplay',
  '重口地帶',
];

/// 分类过滤底部弹窗
class _CategoryFilterSheet extends StatefulWidget {
  const _CategoryFilterSheet({required this.selected, required this.onApply});

  final List<String> selected;
  final ValueChanged<List<String>> onApply;

  @override
  State<_CategoryFilterSheet> createState() => _CategoryFilterSheetState();
}

class _CategoryFilterSheetState extends State<_CategoryFilterSheet> {
  late final List<String> _selected;

  @override
  void initState() {
    super.initState();
    _selected = List<String>.from(widget.selected);
  }

  @override
  Widget build(BuildContext context) {
    final metrics = appMetrics;
    return DraggableScrollableSheet(
      initialChildSize: 0.55,
      minChildSize: 0.35,
      maxChildSize: 0.85,
      expand: false,
      builder: (_, controller) => Column(
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: metrics.kSpace16, vertical: metrics.kSpace12),
            child: Row(
              children: [
                Text('分类过滤', style: AppTextStyles.sectionTitle(context)),
                const Spacer(),
                TextButton(
                  onPressed: () => setState(() => _selected.clear()),
                  child: const Text('清空'),
                ),
                SizedBox(width: metrics.kSpace8),
                FilledButton(
                  onPressed: () {
                    Navigator.pop(context);
                    widget.onApply(List<String>.from(_selected));
                  },
                  child: const Text('应用'),
                ),
              ],
            ),
          ),
          // 分割线颜色由主题的 dividerTheme 提供，这里只定高度
          Divider(height: metrics.kSpace1),
          Expanded(
            child: ListView(
              controller: controller,
              padding: EdgeInsets.all(metrics.kSpace12),
              children: [
                Wrap(
                  spacing: metrics.kSpace8,
                  runSpacing: metrics.kSpace6,
                  children: _kMangaCategories.map((cat) {
                    final selected = _selected.contains(cat);
                    return FilterChip(
                      label: Text(cat),
                      selected: selected,
                      onSelected: (v) => setState(() {
                        if (v) {
                          _selected.add(cat);
                        } else {
                          _selected.remove(cat);
                        }
                      }),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
