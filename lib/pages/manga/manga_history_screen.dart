library;

/// Manga 观看记录页面
///
/// 展示用户的漫画阅读历史，支持删除单条或清空全部
/// 点击记录可直接跳转到对应章节继续阅读

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/viewmodels/base_page.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/components/common/error_banner.dart';
import 'package:slime_works/pages/manga/components/manga_image_view.dart';
import 'package:slime_works/pages/manga/components/manga_list_skeleton.dart';
import 'package:slime_works/pages/manga/models/manga_models.dart';
import 'package:slime_works/pages/manga/view_models/manga_history_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';

class MangaHistoryScreen extends BasePage<MangaHistoryViewModel> {
  const MangaHistoryScreen({super.key});

  @override
  State<MangaHistoryScreen> createState() => _MangaHistoryScreenState();
}

class _MangaHistoryScreenState
    extends BasePageState<MangaHistoryViewModel, MangaHistoryScreen> {
  @override
  MangaHistoryViewModel createViewModel() => MangaHistoryViewModel();

  @override
  bool get showAppBar => false;

  @override
  Future<void> fetchData() => viewModel.loadHistory();

  @override
  Widget buildLoadingSkeleton(BuildContext context) =>
      const MangaHistorySkeleton();

  @override
  Widget buildContent(BuildContext context) {
    return ScreenChrome(
      data: ScreenChromeData(
        title: '观看记录',
        leading: IconButton(
          icon: DrawIcon(StrokeIcons.arrowBack),
          onPressed: () => goBackOrDashboard(context),
        ),
        actions: [
          Obx(
            () => viewModel.items.isNotEmpty
                ? IconButton(
                    icon: DrawIcon(StrokeIcons.deleteSweep),
                    tooltip: '清空记录',
                    onPressed: () => _confirmClearAll(context),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
      child: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final s = AppSemantic.of(context);
    final metrics = appMetrics;

    return Obx(() {
      final error = viewModel.refreshError.value;
      if (viewModel.isLoading && viewModel.items.isEmpty) {
        return SkeletonSwitcher(
          child: KeyedSubtree(
            key: const ValueKey('manga-history-loading'),
            child: buildLoadingSkeleton(context),
          ),
        );
      }
      if (viewModel.items.isEmpty) {
        if (error != null) {
          return AppPullRefresh(
            onRefresh: viewModel.loadHistory,
            child: RefreshableEmptyView(
              onRefresh: viewModel.loadHistory,
              child: AsyncErrorView(
                error: error,
                onRetry: viewModel.loadHistory,
              ),
            ),
          );
        }
        return AppPullRefresh(
          onRefresh: viewModel.loadHistory,
          child: RefreshableEmptyView(
            onRefresh: viewModel.loadHistory,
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
                        StrokeIcons.history,
                        size: scaleW(36),
                        color: s.accent,
                      ),
                    ),
                    SizedBox(height: metrics.kSpace20),
                    Text('暂无观看记录', style: AppTextStyles.sectionTitle(context)),
                    SizedBox(height: metrics.kSpace8),
                    Text(
                      '阅读漫画后会自动记录在这里',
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
          key: const ValueKey('manga-history-content'),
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
                  child: ErrorBanner(
                    message: error,
                    onRetry: viewModel.loadHistory,
                  ),
                ),
          Expanded(
            child: AppPullRefresh(
              onRefresh: viewModel.loadHistory,
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.symmetric(vertical: metrics.kSpace8),
                itemCount: viewModel.items.length,
                itemBuilder: (ctx, i) {
                  final item = viewModel.items[i];
                  return _HistoryListItem(
                    item: item,
                    onTap: () => _openDetail(context, item),
                    onDelete: () => viewModel.removeItem(item.comicId),
                  );
                },
              ),
            ),
          ),
            ],
          ),
        ),
      );
    });
  }

  /// 点击条目打开漫画详情页
  void _openDetail(BuildContext context, MangaHistoryItem item) {
    MangaComicDetailRoute(comicId: item.comicId).push(context);
  }

  Future<void> _confirmClearAll(BuildContext context) async {
    final confirmed = await AppDialog.confirm(
      context,
      title: '清空记录',
      message: '确定要清空所有观看记录吗？',
      confirmLabel: '清空',
      confirmColor: AppSemantic.of(context).danger.color,
    );
    if (confirmed) {
      await viewModel.clearAll();
    }
  }
}

/// 单条观看记录列表项
class _HistoryListItem extends StatelessWidget {
  const _HistoryListItem({
    required this.item,
    required this.onTap,
    required this.onDelete,
  });

  final MangaHistoryItem item;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final metrics = appMetrics;

    return Dismissible(
      key: ValueKey(item.comicId),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: EdgeInsets.only(right: metrics.kSpace20),
        color: s.danger.color,
        child: DrawIcon(StrokeIcons.deleteOutline, color: s.accentOn),
      ),
      onDismissed: (_) => onDelete(),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: metrics.kSpace16,
            vertical: metrics.kSpace8,
          ),
          child: Row(
            children: [
              /// 封面缩略图
              ClipRRect(
                borderRadius: metrics.radius6,
                child: item.thumbUrl.isNotEmpty
                    ? _ThumbImage(thumbUrl: item.thumbUrl)
                    : Container(
                        width: scaleW(52),
                        height: scaleW(72),
                        color: s.surfaceSunken,
                        child: DrawIcon(
                          StrokeIcons.imageNotSupported,
                          size: scaleW(24),
                          color: s.textDisabled,
                        ),
                      ),
              ),
              SizedBox(width: metrics.kSpace12),

              /// 文字信息
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.comicTitle.isNotEmpty
                          ? item.comicTitle
                          : item.comicId,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.rowTitle(context),
                    ),
                    SizedBox(height: metrics.kSpace4),
                    Text(
                      item.epsTitle.isNotEmpty
                          ? item.epsTitle
                          : '第${item.epsOrder}话',
                      style: AppTextStyles.role(
                        context,
                        fontSize: metrics.fontSize12,
                        color: s.accentText,
                      ),
                    ),
                    SizedBox(height: metrics.kSpace4),
                    Text(
                      _formatTime(item.tick),
                      style: AppTextStyles.caption(context),
                    ),
                  ],
                ),
              ),

              /// 删除按钮
              IconButton(
                icon: DrawIcon(
                  StrokeIcons.close,
                  size: metrics.iconSize16,
                  color: s.textDisabled,
                ),
                onPressed: onDelete,
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatTime(int tick) {
    if (tick == 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(tick * 1000);
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes}分钟前';
    if (diff.inDays < 1) return '${diff.inHours}小时前';
    if (diff.inDays < 7) return '${diff.inDays}天前';
    return '${dt.month}月${dt.day}日';
  }
}

/// 从 URL 加载封面缩略图（使用 Image.network）
/// 从 thumbUrl（fileServer + /static/ + path 格式）解析出 MangaImage 并用
/// MangaImageView 渲染，保证走 Rust 带鉴权的图片请求通道。
class _ThumbImage extends StatelessWidget {
  const _ThumbImage({required this.thumbUrl});

  final String thumbUrl;

  /// 将 `fullUrl` 拆解回 MangaImage；若格式无法识别则返回 null。
  static MangaImage? _parse(String url) {
    const sep = '/static/';
    final idx = url.indexOf(sep);
    if (idx < 0) return null;
    final path = url.substring(idx + sep.length);
    if (path.isEmpty) return null;
    return MangaImage(
      originalName: path.split('/').last,
      path: path,
      fileServer: url.substring(0, idx),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final image = _parse(thumbUrl);
    if (image == null) {
      return Container(
        width: scaleW(52),
        height: scaleW(72),
        color: s.surfaceSunken,
        child: DrawIcon(
          StrokeIcons.imageNotSupported,
          size: scaleW(20),
          color: s.textDisabled,
        ),
      );
    }
    return MangaImageView(
      image: image,
      width: scaleW(52),
      height: scaleW(72),
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => Container(
        width: scaleW(52),
        height: scaleW(72),
        color: s.surfaceSunken,
        child: DrawIcon(
          StrokeIcons.imageNotSupported,
          size: scaleW(20),
          color: s.textDisabled,
        ),
      ),
    );
  }
}
