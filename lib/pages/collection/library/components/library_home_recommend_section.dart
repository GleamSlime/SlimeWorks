import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/pages/collection/library/components/library_book_list_tile.dart';
import 'package:slime_works/pages/collection/library/components/library_home_common.dart';
import 'package:slime_works/pages/collection/library/library_book_detail_screen.dart';
import 'package:slime_works/view_models/novel_recommendation_controller.dart';

/// 书库首页最底部的「为你推荐」纵向列表区块。
///
/// 只监听推荐控制器自己的 Rx 状态，不参与最近阅读/阅读时长的首次加载；
/// 页面滚动到底部时由外层调用 [controller.loadMore]。
class LibraryHomeRecommendSection extends StatelessWidget {
  const LibraryHomeRecommendSection({
    super.key,
    required this.controller,
    required this.hasAnyBooks,
  });

  final NovelRecommendationController controller;
  final bool hasAnyBooks;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final items = controller.items;
      return LibraryHomeSection(
        title: '为你推荐',
        subtitle: items.isEmpty ? null : '根据最近阅读为你挑选',
        icon: StrokeIcons.autoAwesome,
        child: _buildBody(context, items),
      );
    });
  }

  Widget _buildBody(
    BuildContext context,
    List<NovelRecommendationEntry> items,
  ) {
    if (items.isEmpty) {
      if (controller.isLoading.value) {
        return const _RecommendLoadingCard();
      }
      if (controller.error.value.isNotEmpty) {
        return LibraryHomeEmptyHint(
          icon: StrokeIcons.error,
          text: '推荐暂时加载失败，其他内容不受影响',
          actionLabel: '重试',
          onAction: () => unawaited(controller.retryInitial()),
        );
      }
      if (controller.unsupported.value) {
        return const LibraryHomeEmptyHint(
          icon: StrokeIcons.autoAwesome,
          text: '当前节点版本暂不支持为你推荐',
        );
      }
      return LibraryHomeEmptyHint(
        icon: StrokeIcons.autoAwesome,
        text: hasAnyBooks
            ? '读完几本或给书添加标签后，这里会出现为你推荐'
            : '书库还是空的，导入书籍并开始阅读后会出现推荐',
      );
    }

    final m = AppTheme.metrics;
    return Column(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) SizedBox(height: m.kSpace10),
          _RecommendBookRow(entry: items[i]),
        ],
        SizedBox(height: m.kSpace12),
        _buildFooter(context),
      ],
    );
  }

  Widget _buildFooter(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    if (controller.loadMoreError.value.isNotEmpty) {
      return Row(
        key: const ValueKey('library-home-recommend-load-more-error'),
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '加载更多失败',
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              color: s.textTertiary,
            ),
          ),
          TextButton(
            key: const ValueKey('library-home-recommend-retry-more'),
            onPressed: () => unawaited(controller.retryLoadMore()),
            child: const Text('重试'),
          ),
        ],
      );
    }
    if (controller.isLoadingMore.value) {
      return Padding(
        key: const ValueKey('library-home-recommend-loading-more'),
        padding: EdgeInsets.symmetric(vertical: m.kSpace6),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: m.kSpace14,
              height: m.kSpace14,
              child: CircularProgressIndicator(
                strokeWidth: m.strokeRegular,
                color: s.accent,
              ),
            ),
            SizedBox(width: m.kSpace8),
            Text(
              '正在加载更多推荐',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: s.textTertiary,
              ),
            ),
          ],
        ),
      );
    }
    if (!controller.hasMore.value) {
      return Padding(
        key: const ValueKey('library-home-recommend-no-more'),
        padding: EdgeInsets.symmetric(vertical: m.kSpace4),
        child: Text(
          '没有更多了',
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize11,
            color: s.textTertiary,
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

class _RecommendBookRow extends StatelessWidget {
  const _RecommendBookRow({required this.entry});

  final NovelRecommendationEntry entry;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final novel = entry.novel;
    return LibraryBookListTile(
      key: ValueKey('library-home-recommend-item-${novel.id}'),
      metadata: novel,
      onTap: () => openLibraryBookDetail(context, novel),
      reason: entry.reason.isEmpty ? '相似阅读偏好' : entry.reason,
      backgroundColor: s.surface,
      borderRadius: m.radius16,
      border: Border.all(color: s.border.withValues(alpha: 0.7)),
      padding: EdgeInsets.all(m.kSpace10),
      coverWidth: scaleW(64),
      coverHeight: scaleW(96),
      showArrow: false,
    );
  }
}

class _RecommendLoadingCard extends StatelessWidget {
  const _RecommendLoadingCard();

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      key: const ValueKey('library-home-recommend-loading'),
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace16,
        vertical: m.kSpace20,
      ),
      decoration: BoxDecoration(
        color: s.surface,
        borderRadius: m.radius16,
        border: Border.all(color: s.border.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: m.kSpace16,
            height: m.kSpace16,
            child: CircularProgressIndicator(
              strokeWidth: m.strokeRegular,
              color: s.accent,
            ),
          ),
          SizedBox(width: m.kSpace10),
          Text(
            '正在整理推荐…',
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize13,
              color: s.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
