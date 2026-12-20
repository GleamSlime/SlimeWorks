// Manga 主页

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/theme/app_viz.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/services/manga_service.dart';
import 'package:slime_works/core/viewmodels/base_page.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/components/common/error_banner.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/escape_back_boundary.dart';
import 'package:slime_works/pages/manga/components/manga_block_words_dialog.dart';
import 'package:slime_works/pages/manga/components/manga_comic_card.dart';
import 'package:slime_works/pages/manga/components/manga_comic_card_layout.dart';
import 'package:slime_works/pages/manga/components/manga_home_sections.dart';
import 'package:slime_works/pages/manga/components/manga_list_skeleton.dart';
import 'package:slime_works/pages/manga/components/manga_image_view.dart';
import 'package:slime_works/pages/manga/components/manga_login_dialog.dart';
import 'package:slime_works/pages/manga/manga_favourites_screen.dart';
import 'package:slime_works/pages/manga/view_models/manga_home_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';

class MangaHomeScreen extends BasePage<MangaHomeViewModel> {
  const MangaHomeScreen({super.key});

  @override
  State<MangaHomeScreen> createState() => _MangaHomeScreenState();
}

class _MangaHomeScreenState extends BasePageState<MangaHomeViewModel, MangaHomeScreen> {
  final ScrollController _scrollController = ScrollController();
  final RxBool _showBackToTop = false.obs;

  /// 防止快速多次点击头像按钮弹出多个底部菜单
  bool _isMenuOpen = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(() {
      _showBackToTop.value = _scrollController.offset > scaleW(600);
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  MangaHomeViewModel createViewModel() => MangaHomeViewModel();

  @override
  String? get title => 'Manga';

  @override
  bool get showAppBar => false;

  @override
  Future<void> fetchData() => viewModel.loadHomeData();

  @override
  Widget buildLoadingSkeleton(BuildContext context) => const MangaHomeSkeleton();

  @override
  Widget buildLoadingContent(BuildContext context) {
    // 首屏骨架保留与真实页一致的 Manga 顶栏，移动端与窄窗不会整体上移。
    return ScreenChrome(
      data: _buildScreenChromeData(context, viewModel),
      child: buildLoadingSkeleton(context),
    );
  }

  ScreenChromeData _buildScreenChromeData(BuildContext context, MangaHomeViewModel vm) {
    final avatarImage = vm.currentUser.value?.avatar;
    return ScreenChromeData(
      title: 'Manga',
      actions: vm.isLoggedIn
          ? [
              IconButton(
                icon: DrawIcon(StrokeIcons.search),
                tooltip: '搜索',
                onPressed: () => _goToSearch(context),
              ),
              Tooltip(
                message: vm.currentUser.value?.name ?? '用户',
                child: InkWell(
                  borderRadius: AppTheme.metrics.radius20,
                  onTap: () => _showUserMenu(context, vm),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: AppTheme.metrics.kSpace8,
                      vertical: AppTheme.metrics.kSpace8,
                    ),
                    child: ClipOval(
                      child: SizedBox(
                        // 头像盒是固定尺寸，走宽度族而不是字号族
                        width: scaleW(28),
                        height: scaleW(28),
                        child: avatarImage != null
                            ? MangaImageView(
                                image: avatarImage,
                                fit: BoxFit.cover,
                                loadingBuilder: (_) => Center(
                                  child: SizedBox(
                                    width: AppTheme.metrics.kSpace14,
                                    height: AppTheme.metrics.kSpace14,
                                    child: CircularProgressIndicator(strokeWidth: AppTheme.metrics.strokeThin),
                                  ),
                                ),
                                errorBuilder: (_, _, _) =>
                                    DrawIcon(StrokeIcons.accountCircle),
                              )
                            : DrawIcon(StrokeIcons.accountCircle,
                                // 圆形头像盒是固定尺寸，图标只能走宽度族
                                size: scaleW(28),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ]
          : const <Widget>[],
    );
  }

  @override
  Widget buildContent(BuildContext context) {
    return GetBuilder<MangaHomeViewModel>(
      builder: (vm) {
        return ScreenChrome(
          data: _buildScreenChromeData(context, vm),
          child: vm.isLoggedIn ? _buildHomeContent(context, vm) : _buildLoginPrompt(context),
        );
      },
    );
  }

  /// 未登录提示区域
  Widget _buildLoginPrompt(BuildContext context) {
    final s = AppSemantic.of(context);
    final metrics = appMetrics;
    return Center(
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
              child: DrawIcon(StrokeIcons.lockPerson,
                size: scaleW(36),
                color: s.accent,
              ),
            ),
            SizedBox(height: metrics.kSpace20),
            Text(
              '请先登录以使用 Manga',
              style: AppTextStyles.sectionTitle(context),
            ),
            SizedBox(height: metrics.kSpace8),
            Text(
              '登录后可浏览、搜索和收藏漫画',
              style: AppTextStyles.caption(context),
            ),
            SizedBox(height: metrics.kSpace24),
            FilledButton.icon(
              icon: DrawIcon(StrokeIcons.login),
              label: const Text('登录'),
              style: FilledButton.styleFrom(
                padding: EdgeInsets.symmetric(
                  horizontal: metrics.kSpace24,
                  vertical: metrics.kSpace12,
                ),
              ),
              onPressed: () async {
                final success = await showMangaLoginDialog(context);
                if (success) {
                  await viewModel.onLoginSuccess();
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  /// 主页内容（已登录）
  Widget _buildHomeContent(BuildContext context, MangaHomeViewModel vm) {
    final metrics = appMetrics;

    return Stack(
      children: [
        AppPullRefresh(
          onRefresh: vm.loadHomeData,
          child: AppLoadMore(
            onLoadMore: vm.loadMoreRandom,
            child: Obx(() {
              final collectionsPending = !vm.collectionsLoaded.value;
              final randomPending = !vm.randomLoaded.value;
              final collections = vm.collections;
              final randomComics = vm.randomComics;
              final errorMessage = vm.errorMessage;
              final hasAnyData =
                  collections.isNotEmpty || randomComics.isNotEmpty;
              final pending = collectionsPending || randomPending;

              final scroll = CustomScrollView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  /// 错误提示：无任何内容时才整页展示，部分数据时用非遮挡错误条
                  if (errorMessage != null && !hasAnyData)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: AsyncErrorView(
                        error: errorMessage,
                        onRetry: vm.loadHomeData,
                      ),
                    )
                  else ...[
                    if (errorMessage != null)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            metrics.kSpace16,
                            metrics.kSpace12,
                            metrics.kSpace16,
                            0,
                          ),
                          child: ErrorBanner(
                            message: errorMessage,
                            onRetry: vm.loadHomeData,
                          ),
                        ),
                      ),

                    /// 精选推荐：未返回时占位，返回后原地替换
                    if (collectionsPending || collections.isNotEmpty)
                      SliverToBoxAdapter(
                        child: SkeletonSwitcher(
                          child: KeyedSubtree(
                            key: ValueKey(
                              collectionsPending
                                  ? 'manga-collections-skeleton'
                                  : 'manga-collections-content',
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                MangaSectionHeader(
                                  title: '精选推荐',
                                  skeleton: collectionsPending,
                                ),
                                if (collectionsPending)
                                  const MangaCollectionSection(
                                    title: '推荐集',
                                    skeleton: true,
                                  )
                                else
                                  for (final collection in collections)
                                    MangaCollectionSection(
                                      title: collection.title,
                                      comics: collection.comics,
                                      onTap: (comic) =>
                                          _goToDetail(context, comic.id),
                                    ),
                              ],
                            ),
                          ),
                        ),
                      ),

                    /// 随机推荐：未返回时保留标题与视口槽位网格
                    if (randomPending || randomComics.isNotEmpty) ...[
                      SliverToBoxAdapter(
                        child: SkeletonSwitcher(
                          child: KeyedSubtree(
                            key: ValueKey(
                              randomPending
                                  ? 'manga-random-header-skeleton'
                                  : 'manga-random-header-content',
                            ),
                            child: MangaSectionHeader(
                              title: '随机推荐',
                              skeleton: randomPending,
                              onRefresh: () => vm.refreshRandom(),
                            ),
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: mangaComicGridPadding(context),
                        sliver: SliverLayoutBuilder(
                          builder: (context, constraints) {
                            final delegate = mangaGridDelegate(
                              context,
                              constraints.crossAxisExtent,
                            );
                            return SliverGrid(
                              gridDelegate: delegate,
                              delegate: SliverChildBuilderDelegate(
                                (context, index) {
                                  final child = randomPending
                                      ? MangaComicCardSkeleton(index: index)
                                      : MangaComicCard(
                                          comic: randomComics[index],
                                          onTap: () => _goToDetail(
                                            context,
                                            randomComics[index].id,
                                          ),
                                        );
                                  // 每个槽位单独交叉淡入，骨架与真实卡片同尺寸。
                                  return SkeletonSwitcher(
                                    child: KeyedSubtree(
                                      key: ValueKey(
                                        randomPending
                                            ? 'manga-grid-skeleton-$index'
                                            : 'manga-grid-content-$index',
                                      ),
                                      child: child,
                                    ),
                                  );
                                },
                                childCount: randomPending
                                    ? mangaFirstScreenSlotCount(
                                        context,
                                        constraints.crossAxisExtent,
                                        constraints.remainingPaintExtent,
                                      )
                                    : randomComics.length,
                              ),
                            );
                          },
                        ),
                      ),
                    ],

                    /// 加载更多指示器
                    SliverToBoxAdapter(
                      child: vm.isLoadingMoreRandom.value
                          ? Padding(
                              padding: EdgeInsets.symmetric(
                                vertical: AppTheme.metrics.kSpace24,
                              ),
                              child: const Center(
                                child: CircularProgressIndicator(),
                              ),
                            )
                          : SizedBox(height: metrics.kSpace24),
                    ),
                  ],
                ],
              );
              // 保留 AppSkeleton 壳稳定子树，局部替换时仍能播放交叉淡入。
              return AppSkeleton(enabled: pending, child: scroll);
            }),
          ),
        ),
        // 返回顶部按钮
        Positioned(
          bottom: AppTheme.metrics.kSpace80,
          right: AppTheme.metrics.kSpace16,
          child: Obx(
            () => AnimatedScale(
              scale: _showBackToTop.value ? 1.0 : 0.0,
              duration: AppMotion.base,
              child: FloatingActionButton.small(
                heroTag: 'home_back_to_top',
                onPressed: () => _scrollController.animateTo(
                  0,
                  duration: AppMotion.slow,
                  curve: AppMotion.standard,
                ),
                tooltip: '返回顶部',
                child: DrawIcon(StrokeIcons.keyboardArrowUp),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 跳转到搜索页
  void _goToSearch(BuildContext context) {
    const MangaSearchRoute().push(context);
  }

  /// 跳转到漫画详情
  void _goToDetail(BuildContext context, String comicId) {
    MangaComicDetailRoute(comicId: comicId).push(context);
  }

  /// 显示用户菜单
  void _showUserMenu(BuildContext context, MangaHomeViewModel vm) {
    if (_isMenuOpen) return;
    _isMenuOpen = true;
    final s = AppSemantic.of(context);
    final viz = AppVizSet.of(context);
    final m = AppTheme.metrics;
    showModalBottomSheet(
      context: context,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: m.radius16.topLeft),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.all(m.kSpace16),
              child: Row(
                children: [
                  ClipOval(
                    child: SizedBox(
                      width: scaleW(44),
                      height: scaleW(44),
                      child: vm.currentUser.value?.avatar != null
                          ? MangaImageView(
                              image: vm.currentUser.value!.avatar!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Container(
                                color: s.accentContainer,
                                child: DrawIcon(StrokeIcons.accountCircle,
                                  size: scaleW(28),
                                  color: s.accent,
                                ),
                              ),
                            )
                          : Container(
                              color: s.accentContainer,
                              child: DrawIcon(StrokeIcons.accountCircle,
                                size: scaleW(28),
                                color: s.accent,
                              ),
                            ),
                    ),
                  ),
                  SizedBox(width: m.kSpace12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          vm.currentUser.value?.name ?? '未知用户',
                          style: AppTextStyles.sectionTitle(context),
                        ),
                        SizedBox(height: m.kSpace2),
                        Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: m.kSpace8,
                            vertical: m.kSpace2,
                          ),
                          decoration: BoxDecoration(
                            color: s.accentContainer,
                            borderRadius: m.radius4,
                          ),
                          child: Text(
                            'Lv.${vm.currentUser.value?.level ?? 0}',
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize11,
                              color: s.accentText,
                              weight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: m.kSpace1, color: s.hairline),
            _MenuTile(
              icon: StrokeIcons.favoriteBorder,
              iconColor: viz.coral.base,
              title: '我的收藏',
              onTap: () {
                Navigator.of(ctx).pop();
                Navigator.of(
                  context,
                ).push(
                  MaterialPageRoute(
                    // 收藏页是裸 MaterialPageRoute 推进来的，进不了路由层那圈
                    // EscapeBackBoundary，所以这里单独补一层，ESC 才和别的漫画页一致
                    builder: (_) => const EscapeBackBoundary(child: MangaFavouritesScreen()),
                  ),
                );
              },
            ),
            _MenuTile(
              icon: StrokeIcons.history,
              iconColor: s.accent,
              title: '观看记录',
              onTap: () {
                Navigator.of(ctx).pop();
                const MangaHistoryRoute().push(context);
              },
            ),
            _MenuTile(
              icon: StrokeIcons.block,
              iconColor: viz.amber.base,
              title: '屏蔽词管理',
              onTap: () {
                Navigator.of(ctx).pop();
                showMangaBlockWordsDialog(context);
              },
            ),
            _MenuTile(
              icon: StrokeIcons.download,
              iconColor: viz.sky.base,
              title: '下载管理',
              onTap: () {
                Navigator.of(ctx).pop();
                const MangaDownloadsRoute().push(context);
              },
            ),
            Divider(height: m.kSpace1, color: s.hairline),
            _MenuTile(
              icon: StrokeIcons.logout,
              iconColor: s.danger.color,
              title: '退出登录',
              onTap: () async {
                Navigator.of(ctx).pop();
                await getIt<MangaService>().logout();
                vm.currentUser.value = null;
                vm.collections.clear();
                vm.randomComics.clear();
                if (context.mounted) setState(() {});
              },
            ),
            SizedBox(height: AppTheme.metrics.kSpace8),
          ],
        ),
      ),
    ).whenComplete(() => _isMenuOpen = false);
  }
}

class _MenuTile extends StatelessWidget {
  const _MenuTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.onTap,
  });

  final StrokeIcon icon;
  final Color iconColor;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return InkWell(
      borderRadius: m.radiusControl,
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: m.kSpace16,
          vertical: m.kSpace12,
        ),
        child: Row(
          children: [
            Container(
              width: m.kSpace32,
              height: m.kSpace32,
              decoration: BoxDecoration(
                color: iconColor.withValues(alpha: 0.12),
                borderRadius: m.radius8,
              ),
              child: DrawIcon(icon, size: scaleW(18), color: iconColor),
            ),
            SizedBox(width: m.kSpace12),
            Expanded(
              child: Text(
                title,
                style: AppTextStyles.rowTitle(context),
              ),
            ),
            DrawIcon(StrokeIcons.chevronRight,
              size: scaleW(20),
              color: s.textDisabled,
            ),
          ],
        ),
      ),
    );
  }
}
