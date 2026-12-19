import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/empty_state.dart';
import 'package:slime_works/view_models/music_player_viewmodel.dart';

/// 音乐列表首屏骨架：与真实 `MusicListItem` 的 dense ListTile 行一致。
///
/// 行内为 40px 方形封面、标题/副标题两行、尾部收藏 + 时长 + 更多操作，
/// 列表左右内边距与真实列表同为 `kSpace16`，不再套一层卡片。
class MusicListSkeleton extends StatelessWidget {
  const MusicListSkeleton({super.key, this.itemCount = 10});

  final int itemCount;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AppSkeleton(
      child: ListView.builder(
        key: const ValueKey('music-list-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.symmetric(horizontal: m.kSpace16),
        itemCount: itemCount,
        itemBuilder: (context, index) {
          return Padding(
            padding: EdgeInsets.symmetric(vertical: m.kSpace6),
            child: Row(
              children: [
                SkeletonLine(
                  width: scaleW(40),
                  height: scaleW(40),
                  radius: m.radius4,
                ),
                SizedBox(width: m.kSpace16),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FractionallySizedBox(
                        widthFactor: index.isEven ? 0.56 : 0.44,
                        child: SkeletonLine(height: m.fontSize13),
                      ),
                      SizedBox(height: m.kSpace6),
                      FractionallySizedBox(
                        widthFactor: index % 3 == 0 ? 0.72 : 0.58,
                        child: SkeletonLine(height: m.fontSize11),
                      ),
                    ],
                  ),
                ),
                SizedBox(width: m.kSpace12),
                SkeletonCircle(size: m.iconSize24),
                SizedBox(width: m.kSpace8),
                SkeletonLine(width: scaleW(32), height: m.fontSize11),
                SizedBox(width: m.kSpace8),
                SkeletonCircle(size: m.iconSize20),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 导入进度与当前导入文案；没有任务时不占高度。
class MusicImportStatus extends StatelessWidget {
  const MusicImportStatus({super.key, required this.viewModel});

  final MusicPlayerViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (!viewModel.isImporting.value &&
          viewModel.importingStatus.value.isEmpty) {
        return const SizedBox.shrink();
      }
      final s = AppSemantic.of(context);
      final m = AppTheme.metrics;
      return Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(
          horizontal: m.kSpace16,
          vertical: m.kSpace8,
        ),
        // 强调色容器：原来用 colorScheme.primaryContainer 是 fromSeed 派生出来的，
        // 不跟着 accent 主题色走，换主题色时这块会单独变色。
        color: s.accentContainer,
        child: Row(
          children: [
            // 有确定进度时显示确定进度条，否则转圈
            SizedBox(
              width: m.iconSize16,
              child: viewModel.importingProgress.value < 0
                  ? CircularProgressIndicator(
                      strokeWidth: AppTheme.metrics.strokeRegular,
                      color: s.accent,
                    )
                  : LinearProgressIndicator(
                      value: viewModel.importingProgress.value.clamp(0.0, 1.0),
                      backgroundColor: s.accent.withValues(alpha: 0.2),
                    ),
            ),
            SizedBox(width: m.kSpace12),
            Expanded(
              child: Text(
                viewModel.importingStatus.value,
                style: AppTextStyles.body(
                  context,
                ).copyWith(color: s.accentText),
              ),
            ),
          ],
        ),
      );
    });
  }
}

/// 刷新失败但保留旧列表时的非遮挡提示。
class MusicRefreshErrorBanner extends StatelessWidget {
  const MusicRefreshErrorBanner({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Material(
      color: s.danger.container,
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(left: m.kSpace12),
              child: Text(
                '刷新失败，当前保留上次歌曲列表',
                style: AppTextStyles.caption(context).copyWith(color: s.danger.onContainer),
              ),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}

/// 区分搜索无结果与曲库为空，避免误导用户重复导入。
class MusicSongsEmpty extends StatelessWidget {
  const MusicSongsEmpty({
    super.key,
    required this.searching,
    required this.onPickFiles,
    required this.onPickFolder,
    required this.onImportAsmr,
  });

  final bool searching;
  final VoidCallback onPickFiles;
  final VoidCallback onPickFolder;
  final VoidCallback onImportAsmr;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    // 搜索无结果和真的没导入过是两回事，共用一句"点击导入按钮添加"会让人以为列表被清空了。
    if (searching) {
      return const EmptyState(
        icon: StrokeIcons.search,
        title: '未找到匹配的歌曲',
        description: '换个关键词试试',
      );
    }
    return EmptyState(
      icon: StrokeIcons.musicNote,
      title: '暂无音乐',
      description: '把音频文件直接拖进窗口，或用下面的按钮导入',
      action: Wrap(
        alignment: WrapAlignment.center,
        spacing: m.kSpace8,
        runSpacing: m.kSpace8,
        children: [
          ElevatedButton.icon(
            onPressed: onPickFiles,
            icon: DrawIcon(StrokeIcons.fileOpen),
            label: const Text('选择文件'),
          ),
          ElevatedButton.icon(
            onPressed: onPickFolder,
            icon: DrawIcon(StrokeIcons.folderOpen),
            label: const Text('选择文件夹'),
          ),
          OutlinedButton.icon(
            onPressed: onImportAsmr,
            icon: DrawIcon(StrokeIcons.link),
            label: const Text('ASMR链接'),
          ),
        ],
      ),
    );
  }
}

/// 拖拽音频到窗口时的放置提示。
class MusicDragOverlay extends StatelessWidget {
  const MusicDragOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Padding(
      // 内缩一圈再画描边：贴窗口边的描边会被 macOS 的圆角切掉，看着像渲染坏了。
      padding: EdgeInsets.all(m.kSpace10),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: s.accent.withValues(alpha: 0.08),
          borderRadius: m.radiusPanel,
          border: Border.all(
            color: s.accent,
            width: AppTheme.metrics.strokeRegular,
          ),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DrawIcon(
                StrokeIcons.musicNote,
                size: m.iconSize64,
                color: s.accent,
              ),
              SizedBox(height: m.kSpace12),
              Text(
                '松开以导入音乐',
                style: AppTextStyles.sectionTitle(
                  context,
                ).copyWith(color: s.accentText),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
