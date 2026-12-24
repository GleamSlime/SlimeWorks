import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';

/// 书库完全为空时的引导；移动端提示先连接节点。
class NovelLibraryEmptyView extends StatelessWidget {
  const NovelLibraryEmptyView({
    super.key,
    required this.isNarrow,
    required this.onScanFolder,
    required this.onAddNovel,
  });

  final bool isNarrow;
  final VoidCallback onScanFolder;
  final VoidCallback onAddNovel;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    // 移动端没有本机书库：空著的真实原因通常是「没连节点」或「节点上没书」，
    // 而不是「还没添加书籍」——直接说清该做什么，别让用户去本机找文件。
    final mobile = PlatformUtil.isMobile;
    final nodeService = getIt<NodeSettingsService>();
    final mobileNoNode = mobile && nodeService.enabledRemoteNodes.isEmpty;
    final title = mobileNoNode ? '还没有连接节点' : (mobile ? '节点上还没有书籍' : '还没有添加书籍');
    final hint = mobileNoNode
        ? '移动端只能读取远程节点：请到「设置 → 节点」添加一个节点'
        : (mobile ? '书籍保存在节点上，请到节点机器上导入' : '点击右上角按钮添加书籍');
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          DrawIcon(
            StrokeIcons.menuBook,
            size: isNarrow ? scaleW(80) : scaleW(120),
            color: s.textTertiary,
          ),
          SizedBox(height: m.kSpace24),
          Text(
            title,
            style: AppTextStyles.role(
              context,
              fontSize: isNarrow ? m.fontSize18 : m.fontSize20,
              color: s.textTertiary,
              weight: FontWeight.w500,
            ),
          ),
          SizedBox(height: m.kSpace12),
          Text(
            hint,
            textAlign: TextAlign.center,
            style: AppTextStyles.role(
              context,
              fontSize: isNarrow ? m.fontSize14 : m.fontSize16,
              color: s.textTertiary,
            ),
          ),
          SizedBox(height: m.kSpace32),
          Wrap(
            spacing: m.kSpace12,
            runSpacing: m.kSpace12,
            alignment: WrapAlignment.center,
            children: [
              ElevatedButton.icon(
                onPressed: onScanFolder,
                icon: DrawIcon(StrokeIcons.folderOpen),
                label: const Text('扫描文件夹'),
                style: ElevatedButton.styleFrom(
                  padding: EdgeInsets.symmetric(
                    horizontal: isNarrow ? m.kSpace16 : m.kSpace24,
                    vertical: isNarrow ? m.kSpace12 : m.kSpace16,
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: onAddNovel,
                icon: DrawIcon(StrokeIcons.add),
                label: const Text('添加单个文件'),
                style: OutlinedButton.styleFrom(
                  padding: EdgeInsets.symmetric(
                    horizontal: isNarrow ? m.kSpace16 : m.kSpace24,
                    vertical: isNarrow ? m.kSpace12 : m.kSpace16,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 书库网格首屏骨架：与真实 `NovelCard` 的网格列数、比例、间距和卡片
/// 结构（封面、标题、作者、进度、底部删除操作入口）保持一致。
class NovelLibraryGridSkeleton extends StatelessWidget {
  const NovelLibraryGridSkeleton({
    super.key,
    required this.isNarrow,
    this.itemCount = 12,
  });

  final bool isNarrow;
  final int itemCount;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final spacing = isNarrow ? m.kSpace12 : m.kSpace16;
    return AppSkeleton(
      child: GridView.builder(
        key: const ValueKey('novel-library-grid-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: isNarrow ? scaleW(150) : scaleW(200),
          childAspectRatio: 0.65,
          mainAxisSpacing: spacing,
          crossAxisSpacing: spacing,
        ),
        itemCount: itemCount,
        itemBuilder: (context, index) => const _NovelCardSkeleton(),
      ),
    );
  }
}

class _NovelCardSkeleton extends StatelessWidget {
  const _NovelCardSkeleton();

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      key: const ValueKey('novel-card-skeleton'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: s.surface,
        borderRadius: m.radius12,
        border: Border.all(color: s.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AspectRatio(
            aspectRatio: 0.85,
            child: SkeletonLine(
              width: double.infinity,
              height: double.infinity,
              radius: BorderRadius.zero,
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                // 网格较矮时真实卡片也只露出标题；骨架保持同样紧凑，
                // 避免在固定比例的槽位里溢出。
                if (constraints.maxHeight < 72) {
                  return Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: m.kSpace8,
                      vertical: m.kSpace4,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SkeletonLine(
                        width: scaleW(96),
                        height: m.fontSize13,
                      ),
                    ),
                  );
                }
                return Padding(
                  padding: EdgeInsets.all(m.kSpace12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SkeletonLine(
                        width: double.infinity,
                        height: m.kSpace12,
                      ),
                      SizedBox(height: m.kSpace6),
                      SkeletonLine(width: scaleW(72), height: m.fontSize10),
                      SizedBox(height: m.kSpace4),
                      SkeletonLine(width: scaleW(56), height: m.fontSize9),
                    ],
                  ),
                );
              },
            ),
          ),
          // 底部删除操作入口
          Container(
            height: m.kSpace40,
            alignment: Alignment.centerRight,
            padding: EdgeInsets.symmetric(horizontal: m.kSpace12),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: s.hairline)),
            ),
            child: SkeletonCircle(size: m.iconSize20),
          ),
        ],
      ),
    );
  }
}

/// 有书籍数据，但当前搜索没有匹配项。
class NovelNoSearchResults extends StatelessWidget {
  const NovelNoSearchResults({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          DrawIcon(
            StrokeIcons.searchOff,
            size: m.iconSize64,
            color: s.textTertiary,
          ),
          SizedBox(height: m.kSpace16),
          Text(
            '没有找到匹配的书籍',
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize15,
              color: s.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}
