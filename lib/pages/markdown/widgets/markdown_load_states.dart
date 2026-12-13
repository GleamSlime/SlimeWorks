import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/pages/markdown/widgets/markdown_library_tile.dart';

/// 与真实文档行共用布局的加载列表；桌面端由页面保留文件夹树。
class MarkdownLibrarySkeleton extends StatelessWidget {
  const MarkdownLibrarySkeleton({
    super.key,
    this.rowKeys = const [],
    this.padding,
    this.itemCount = 9,
  });

  final List<Key> rowKeys;
  final EdgeInsetsGeometry? padding;
  final int itemCount;

  @override
  Widget build(BuildContext context) {
    return AppSkeleton(
      child: ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        shrinkWrap: true,
        // 与真实列表一致；留空时 ListView 会自动吃掉顶部状态栏安全区，
        // 在 iOS 上把首行额外下推约一个状态栏高度。
        padding:
            padding ?? EdgeInsets.symmetric(vertical: AppTheme.metrics.kSpace8),
        itemCount: itemCount,
        itemBuilder: (context, index) {
          return MarkdownLibraryTile(
            key: index < rowKeys.length ? rowKeys[index] : null,
            title: '文档标题占位',
            subtitle: '文档摘要信息占位',
            icon: StrokeIcons.description,
            placeholder: true,
            trailing: const SizedBox(width: 48, height: 48),
          );
        },
      ),
    );
  }
}

/// 桌面文件夹树的稳定骨架，宽度和标题位置与真实树一致。
class MarkdownFolderTreeSkeleton extends StatelessWidget {
  const MarkdownFolderTreeSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AppSkeleton(
      child: SizedBox(
        width: scaleW(238),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                m.kSpace16,
                m.kSpace14,
                m.kSpace16,
                m.kSpace8,
              ),
              child: SkeletonLine(width: scaleW(48), height: m.fontSize12),
            ),
            for (var i = 0; i < 7; i++)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: m.kSpace8),
                child: MarkdownTreeTile(
                  label: '文件夹名称占位',
                  icon: StrokeIcons.folder,
                  placeholder: true,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 列表工具栏骨架：保留面包屑和搜索框的位置。
class MarkdownListToolbarSkeleton extends StatelessWidget {
  const MarkdownListToolbarSkeleton({
    super.key = const ValueKey('skeleton-markdown-toolbar'),
  });

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final compact = MediaQuery.sizeOf(context).width < 600;
    return AppSkeleton(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          m.kSpace16,
          m.kSpace10,
          m.kSpace16,
          m.kSpace10,
        ),
        child: Column(
          children: [
            Row(
              children: [
                MarkdownBreadcrumbButton(
                  label: '当前目录',
                  current: true,
                  placeholder: true,
                ),
                const Spacer(),
                if (!compact)
                  SizedBox(
                    width: scaleW(190),
                    child: const MarkdownLibrarySearchField(placeholder: true),
                  ),
              ],
            ),
            if (compact) ...[
              SizedBox(height: m.kSpace8),
              const MarkdownLibrarySearchField(placeholder: true),
            ],
          ],
        ),
      ),
    );
  }
}

/// 尚无文档树数据时的首屏失败态。
class MarkdownInitialErrorView extends StatelessWidget {
  const MarkdownInitialErrorView({
    super.key,
    required this.error,
    required this.onRefresh,
  });

  final Object error;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    return RefreshableEmptyView(
      onRefresh: onRefresh,
      child: AsyncErrorView(error: error, onRetry: onRefresh),
    );
  }
}

/// 文档库操作中的行内错误；没有重试动作时只展示消息。
class MarkdownInlineError extends StatelessWidget {
  const MarkdownInlineError({super.key, required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return Container(
      margin: EdgeInsets.only(bottom: AppTheme.metrics.kSpace12),
      padding: EdgeInsets.symmetric(
        horizontal: AppTheme.metrics.kSpace12,
        vertical: AppTheme.metrics.kSpace8,
      ),
      decoration: BoxDecoration(
        color: s.danger.onContainer,
        borderRadius: AppTheme.metrics.radiusControl,
      ),
      child: Row(
        children: [
          Expanded(child: Text(message)),
          if (onRetry != null)
            TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}
