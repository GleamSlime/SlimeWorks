library;

/// Manga 收藏夹页面

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/glass_menu.dart';
import 'package:slime_works/core/viewmodels/base_page.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/components/common/error_banner.dart';
import 'package:slime_works/pages/manga/components/manga_comic_card.dart';
import 'package:slime_works/pages/manga/components/manga_comic_card_layout.dart';
import 'package:slime_works/pages/manga/components/manga_list_skeleton.dart';
import 'package:slime_works/pages/manga/models/manga_models.dart';
import 'package:slime_works/pages/manga/view_models/manga_favourites_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/widgets/app_menu.dart';

class MangaFavouritesScreen extends BasePage<MangaFavouritesViewModel> {
  const MangaFavouritesScreen({super.key});

  @override
  State<MangaFavouritesScreen> createState() => _MangaFavouritesScreenState();
}

class _MangaFavouritesScreenState
    extends BasePageState<MangaFavouritesViewModel, MangaFavouritesScreen> {
  final ScrollController _scrollController = ScrollController();

  @override
  String get pageStateKey => 'manga_favourites';

  @override
  Map<String, Object?> exportPageState() => viewModel.exportPageState();

  @override
  void restorePageState(Map<String, Object?> filters) =>
      viewModel.restorePageState(filters);

  @override
  MangaFavouritesViewModel createViewModel() => MangaFavouritesViewModel();

  @override
  bool get showAppBar => false;

  @override
  Future<void> fetchData() => viewModel.reload();

  @override
  Widget buildLoadingSkeleton(BuildContext context) =>
      const MangaFavouritesSkeleton();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  /// 导出当前已加载的收藏为 JSON 或 CSV 文件。
  Future<void> _exportFavourites({required bool asJson}) async {
    final vm = viewModel;
    final count = vm.comics.length;
    if (count == 0) {
      AppFeedback.info('当前没有可导出的收藏');
      return;
    }
    try {
      final text = asJson ? vm.exportJson() : vm.exportCsv();
      final bytes = Uint8List.fromList(utf8.encode(text));
      final ext = asJson ? 'json' : 'csv';
      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      final path = await FilePicker.platform.saveFile(
        dialogTitle: asJson ? '导出收藏为 JSON' : '导出收藏为 CSV',
        fileName: 'manga_favourites_$stamp.$ext',
        type: FileType.custom,
        allowedExtensions: [ext],
        bytes: bytes,
        lockParentWindow: true,
      );
      if (path == null || !mounted) return;
      if (!Platform.isAndroid && !Platform.isIOS) {
        await File(path).writeAsString(text);
      }
      if (!mounted) return;
      AppFeedback.success('已导出 $count 部收藏到 $path');
    } catch (e) {
      if (!mounted) return;
      AppFeedback.error('导出收藏失败：$e');
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    return ScreenChrome(
      data: ScreenChromeData(
        title: '我的收藏',
        leading: IconButton(
          icon: DrawIcon(StrokeIcons.arrowBack),
          onPressed: () => goBackOrDashboard(context),
        ),
        actions: [
          AppPopupMenuButton<String>(
            tooltip: '导出收藏',
            icon: DrawIcon(StrokeIcons.download),
            itemBuilder: (context) => [
              GlassMenuItem<String>(
                value: 'json',
                label: '导出 JSON 备份',
                icon: StrokeIcons.fileDownload,
              ),
              GlassMenuItem<String>(
                value: 'csv',
                label: '导出 CSV 表格',
                icon: StrokeIcons.saveAlt,
              ),
            ],
            onSelected: (value) =>
                _exportFavourites(asJson: value == 'json'),
          ),
        ],
      ),
      child: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final metrics = appMetrics;
    final s = AppSemantic.of(context);

    return Obx(() {
      final error = viewModel.refreshError.value;
      if (viewModel.isLoading && viewModel.comics.isEmpty) {
        return SkeletonSwitcher(
          child: KeyedSubtree(
            key: const ValueKey('manga-favourites-loading'),
            child: buildLoadingSkeleton(context),
          ),
        );
      }
      if (viewModel.comics.isEmpty) {
        if (error != null) {
          return AppPullRefresh(
            onRefresh: viewModel.reload,
            child: RefreshableEmptyView(
              onRefresh: viewModel.reload,
              child: AsyncErrorView(error: error, onRetry: viewModel.reload),
            ),
          );
        }
        return AppPullRefresh(
          onRefresh: viewModel.reload,
          child: RefreshableEmptyView(
            onRefresh: viewModel.reload,
            child: Center(
              child: Container(
                padding: EdgeInsets.all(metrics.kSpace32),
                margin: EdgeInsets.symmetric(horizontal: metrics.kSpace24),
                decoration: AppCard.glassDecoration(
                  context,
                  borderRadius: metrics.radius16,
                  lifted: true,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: scaleW(72),
                      height: scaleW(72),
                      decoration: BoxDecoration(
                        color: s.accentContainer,
                        borderRadius: metrics.radius16,
                      ),
                      child: DrawIcon(
                        StrokeIcons.favoriteBorder,
                        size: scaleW(36),
                        color: s.accent,
                      ),
                    ),
                    SizedBox(height: metrics.kSpace20),
                    Text(
                      '还没有收藏任何漫画',
                      style: AppTextStyles.sectionTitle(context),
                    ),
                    SizedBox(height: metrics.kSpace8),
                    Text(
                      '浏览漫画时点击收藏按钮即可添加',
                      style: AppTextStyles.caption(context),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }

      return SkeletonSwitcher(
        child: KeyedSubtree(
          key: const ValueKey('manga-favourites-content'),
          child: Column(
            children: [
              if (error != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    metrics.kSpace16,
                    metrics.kSpace12,
                    metrics.kSpace16,
                    0,
                  ),
                  child: ErrorBanner(message: error, onRetry: viewModel.reload),
                ),
          Expanded(
            child: AppPullRefresh(
              onRefresh: viewModel.reload,
              child: AppLoadMore(
                enabled:
                    viewModel.hasMore && viewModel.loadMoreError.value == null,
                onLoadMore: viewModel.loadMore,
                child: CustomScrollView(
                  controller: _scrollController,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    // 排序 chips
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          metrics.kSpace16,
                          metrics.kSpace12,
                          metrics.kSpace16,
                          metrics.kSpace4,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Wrap(
                                spacing: metrics.kSpace8,
                                runSpacing: metrics.kSpace8,
                                children: [
                                  Obx(
                                    () => ChoiceChip(
                                      label: const Text('新到旧'),
                                      selected:
                                          viewModel.sort ==
                                          MangaSortOrder.dateDescending,
                                      onSelected: (_) => viewModel.reload(
                                        sort: MangaSortOrder.dateDescending,
                                      ),
                                    ),
                                  ),
                                  Obx(
                                    () => ChoiceChip(
                                      label: const Text('热门'),
                                      selected:
                                          viewModel.sort ==
                                          MangaSortOrder.likeDescending,
                                      onSelected: (_) => viewModel.reload(
                                        sort: MangaSortOrder.likeDescending,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            SizedBox(width: metrics.kSpace8),
                            // 行尾的计数会跟着字号滑杆变长，必须封顶，否则顶破这一行。
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: metrics.kSpace56,
                              ),
                              child: ClipRect(
                                child: Obx(
                                  () => Text(
                                    '${viewModel.comics.length} 部',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyles.caption(context),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    SliverPadding(
                      padding: EdgeInsets.symmetric(
                        horizontal: metrics.kSpace16,
                      ),
                      sliver: SliverLayoutBuilder(
                        builder: (context, constraints) => SliverGrid(
                          delegate: SliverChildBuilderDelegate((
                            context,
                            index,
                          ) {
                            final comic = viewModel.comics[index];
                            return MangaComicCard(
                              comic: comic,
                              onTap: () => MangaComicDetailRoute(
                                comicId: comic.id,
                              ).push(context),
                            );
                          }, childCount: viewModel.comics.length),
                          gridDelegate: mangaGridDelegate(
                            context,
                            constraints.crossAxisExtent,
                          ),
                        ),
                      ),
                    ),

                    SliverToBoxAdapter(
                      child: ListLoadMoreFooter(
                        hasMore: viewModel.hasMore,
                        loading: viewModel.isLoadingMore.value,
                        error: viewModel.loadMoreError.value,
                        onRetry: viewModel.loadMore,
                      ),
                    ),

                    SliverToBoxAdapter(
                      child: SizedBox(height: metrics.kSpace24),
                    ),
                  ],
                ),
              ),
            ),
          ),
            ],
          ),
        ),
      );
    });
  }
}
