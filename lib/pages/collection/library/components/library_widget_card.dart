import 'dart:async';

import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/services/novel_library_insights_service.dart';
import 'package:slime_works/core/services/widget/library_widget_service.dart';
import 'package:slime_works/core/services/widget/library_widget_snapshot.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/expandable_card_route.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';

/// 各书库分类对应的描边图标，供首页卡片与概览组件复用。
StrokeIcon libraryWidgetIcon(LibraryWidgetCategory category) {
  return switch (category) {
    LibraryWidgetCategory.favorites => StrokeIcons.star,
    LibraryWidgetCategory.longest => StrokeIcons.schedule,
    LibraryWidgetCategory.recent => StrokeIcons.history,
    LibraryWidgetCategory.continueReading => StrokeIcons.book,
    LibraryWidgetCategory.recentImports => StrokeIcons.fileDownload,
  };
}

/// 将快照错误码转为可读提示，避免失败原因被泛化文案吞掉。
String libraryWidgetErrorHint(String code) {
  return switch (code) {
    'unsupported' => '当前节点不支持书库组件，请升级节点',
    'unauthorized' => '节点鉴权失败，请检查连接设置',
    'offline' => '暂时无法读取书库数据，请检查网络或节点状态',
    _ => '',
  };
}

/// 书库小组件单行副标题：按分类展示阅读时长、进度或时间。
String libraryWidgetBookMeta(LibraryWidgetCategory category, LibraryWidgetBook book) {
  String relative(DateTime? time, String prefix) {
    if (time == null) return category.emptyText;
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return '$prefix刚刚';
    if (diff.inHours < 1) return '$prefix${diff.inMinutes} 分钟前';
    if (diff.inDays < 1) return '$prefix${diff.inHours} 小时前';
    if (diff.inDays < 30) return '$prefix${diff.inDays} 天前';
    return '$prefix${time.year}-${time.month.toString().padLeft(2, '0')}-'
        '${time.day.toString().padLeft(2, '0')}';
  }

  final percent = (book.progress.clamp(0.0, 1.0) * 100).round();
  return switch (category) {
    LibraryWidgetCategory.favorites =>
      book.author?.trim().isNotEmpty == true
          ? '${book.author!.trim()} · 已读 $percent%'
          : '已读 $percent%',
    LibraryWidgetCategory.longest => '累计 ${formatReadingDuration(book.readingSeconds)}',
    LibraryWidgetCategory.recent => relative(book.lastReadTime, ''),
    LibraryWidgetCategory.continueReading => '已读 $percent%',
    LibraryWidgetCategory.recentImports => relative(book.addedTime, ''),
  };
}

/// 纯展示层：接收快照与加载状态，不直接访问服务，便于测试和复用。
class LibraryWidgetContent extends StatelessWidget {
  const LibraryWidgetContent({
    super.key,
    required this.category,
    required this.snapshot,
    required this.loading,
    required this.failed,
    required this.onRetry,
    this.errorCode = '',
    this.maxItems = 3,
    this.compact = false,
    this.onBookTap,
  });

  final LibraryWidgetCategory category;
  final LibraryWidgetSnapshot? snapshot;
  final bool loading;
  final bool failed;
  final VoidCallback onRetry;
  final String errorCode;
  final int maxItems;
  final bool compact;

  /// 点击卡片内具体书籍时的回调；未提供时沿用卡片整体点击行为。
  final ValueChanged<LibraryWidgetBook>? onBookTap;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return LayoutBuilder(
      builder: (context, constraints) {
        final showHeader = constraints.maxHeight.isInfinite || constraints.maxHeight >= 64;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showHeader) ...[
              Row(
                children: [
                  DrawIcon(
                    libraryWidgetIcon(category),
                    size: compact ? m.iconSize14 : m.iconSize16,
                    color: s.accent,
                  ),
                  SizedBox(width: m.kSpace6),
                  Expanded(
                    child: Text(
                      category.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.role(
                        context,
                        fontSize: compact ? m.fontSize12 : m.fontSize13,
                        weight: FontWeight.w600,
                        color: s.textPrimary,
                      ),
                    ),
                  ),
                  if (loading)
                    SizedBox(
                      width: m.iconSize14,
                      height: m.iconSize14,
                      child: CircularProgressIndicator(
                        strokeWidth: m.strokeRegular,
                        color: s.textTertiary,
                      ),
                    )
                  else if (failed)
                    GestureDetector(
                      onTap: onRetry,
                      child: DrawIcon(
                        StrokeIcons.refresh,
                        size: m.iconSize14,
                        color: s.danger.color,
                      ),
                    )
                  else if (snapshot != null)
                    DrawIcon(StrokeIcons.arrowForward, size: m.iconSize14, color: s.textTertiary),
                ],
              ),
              SizedBox(height: compact ? m.kSpace4 : m.kSpace8),
            ],
            Divider(),
            SizedBox(height: m.kSpace8),
            Expanded(child: _buildBody(context, s, m, constraints)),
          ],
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context,
    AppSemantic s,
    ThemeMetrics m,
    BoxConstraints constraints,
  ) {
    final current = snapshot;
    if (failed && current == null) {
      return _stateView(
        context,
        icon: StrokeIcons.refresh,
        text: '加载失败，点击重试',
        hint: libraryWidgetErrorHint(errorCode),
        onTap: onRetry,
      );
    }
    if (current == null) {
      return loading
          ? _stateView(context, icon: StrokeIcons.history, text: '正在加载…')
          : _stateView(context, icon: libraryWidgetIcon(category), text: category.emptyText);
    }
    if (current.isUnavailable) {
      return _stateView(context, icon: StrokeIcons.refresh, text: '书库组件暂不可用，点击重试', onTap: onRetry);
    }
    final books = current.booksFor(category);
    if (books.isEmpty) {
      return _stateView(context, icon: libraryWidgetIcon(category), text: category.emptyText);
    }
    final shown = books.take(maxItems).toList(growable: false);
    return ListView.separated(
      padding: EdgeInsets.zero,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: shown.length,
      separatorBuilder: (_, _) => SizedBox(height: compact ? m.kSpace4 : m.kSpace8),
      itemBuilder: (context, index) {
        final row = _bookRow(context, s, m, shown[index]);
        final onBookTap = this.onBookTap;
        if (onBookTap == null) return row;
        return GestureDetector(
          key: ValueKey('library-widget-book-${shown[index].id}'),
          behavior: HitTestBehavior.opaque,
          onTap: () {
            ExpandableCardOrigin.capture(context);
            onBookTap(shown[index]);
          },
          child: row,
        );
      },
    );
  }

  Widget _stateView(
    BuildContext context, {
    required StrokeIcon icon,
    required String text,
    String hint = '',
    VoidCallback? onTap,
  }) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final child = Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DrawIcon(icon, size: m.iconSize20, color: s.textTertiary),
          SizedBox(height: m.kSpace6),
          Text(
            text,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.role(context, fontSize: m.fontSize12, color: s.textSecondary),
          ),
          if (hint.isNotEmpty) ...[
            SizedBox(height: m.kSpace2),
            Text(
              hint,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.role(context, fontSize: m.fontSize11, color: s.textTertiary),
            ),
          ],
        ],
      ),
    );
    if (onTap == null) return child;
    return GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: child);
  }

  Widget _bookRow(BuildContext context, AppSemantic s, ThemeMetrics m, LibraryWidgetBook book) {
    final progress = book.progress.clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        PrivateText(
          book.title.isEmpty ? '[暂无书籍名]' : book.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyles.role(
            context,
            fontSize: compact ? m.fontSize12 : m.fontSize13,
            weight: FontWeight.w500,
            color: s.textPrimary,
          ),
        ),
        SizedBox(height: m.kSpace2),
        Row(
          spacing: m.kSpace16,
          children: [
            SizedBox(
              width: m.fontSize11 * 4,
              child: PrivateText(
                libraryWidgetBookMeta(category, book),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.role(context, fontSize: m.fontSize11, color: s.textTertiary),
              ),
            ),
            if (category == LibraryWidgetCategory.continueReading ||
                (category == LibraryWidgetCategory.recent && progress > 0))
              Expanded(
                child: ClipRRect(
                  borderRadius: m.radiusPill,
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: m.kSpace3,
                    backgroundColor: s.surfaceSunken,
                    valueColor: AlwaysStoppedAnimation<Color>(s.accent),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// 书库首页/概览可放置的 App 内书库小组件卡片。
class LibraryWidgetCard extends StatelessWidget {
  const LibraryWidgetCard({
    super.key,
    required this.category,
    required this.onTap,
    this.height,
    this.maxItems = 3,
    this.compact = false,
    this.onBookTap,
  });

  final LibraryWidgetCategory category;
  final VoidCallback onTap;
  final double? height;
  final int maxItems;
  final bool compact;
  final ValueChanged<LibraryWidgetBook>? onBookTap;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final service = GetIt.I.isRegistered<LibraryWidgetService>()
        ? GetIt.I<LibraryWidgetService>()
        : null;
    final padding = compact ? m.kSpace12 : m.kSpace16;

    final body = Container(
      height: height,
      clipBehavior: Clip.none,
      padding: EdgeInsets.symmetric(horizontal: padding, vertical: m.kSpace12),
      decoration: AppCard.glassDecoration(
        context,
        borderRadius: m.radiusCard,
        borderColor: s.border,
      ),
      child: service == null
          ? LibraryWidgetContent(
              category: category,
              snapshot: null,
              loading: false,
              failed: false,
              onRetry: () {},
              maxItems: maxItems,
              compact: compact,
              onBookTap: onBookTap,
            )
          : Obx(() {
              return LibraryWidgetContent(
                category: category,
                snapshot: service.snapshot.value,
                loading: service.loading.value,
                failed: service.failed.value,
                errorCode: service.errorCode.value,
                onRetry: () => unawaited(service.refresh(force: true)),
                maxItems: maxItems,
                compact: compact,
                onBookTap: onBookTap,
              );
            }),
    );
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('library-widget-${category.name}'),
        borderRadius: m.radiusCard,
        onTap: onTap,
        child: body,
      ),
    );
  }
}
