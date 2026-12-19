import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/desktop_head.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/view_models/media_library_viewmodel.dart';
import 'package:slime_works/core/widgets/app_menu.dart';

/// 桌面端顶栏操作区（ScreenChrome.leading 注入）：
/// 详情模式 = 返回按钮 + 集合内统计 + 列数调节 + 条目排序；
/// 浏览模式 = 面包屑/节点数提示 + 集合排序。
///
/// 从 collection_picture_screen 拆出。响应式语义变化：
/// 旧实现随 screen 的外层大 Obx 重建（一处 Rx 变化 = 整页重建），
/// 这里内部自持 Obx——面包屑/排序/统计的变化只重建本操作栏。
class PictureActionBar extends StatelessWidget {
  const PictureActionBar({
    super.key,
    required this.viewModel,
    required this.onBack,
    required this.detailColumnCount,
    required this.onColumnDecrement,
    required this.onColumnIncrement,
    required this.onExitToRoot,
    required this.onEnterFolder,
    this.showRootRouteBack = false,
  });

  final MediaLibraryViewModel viewModel;

  /// 返回按钮回调。逐级返回的全部判断（预览层 → 集合 → 文件夹）由调用方
  /// 统一实现，本栏不再自行判断层级——避免多处各写一份后互相不一致。
  final VoidCallback onBack;

  /// 详情页网格列数（由 screen 持有，本栏只展示与回调增减）。
  final int detailColumnCount;
  final VoidCallback onColumnDecrement;
  final VoidCallback onColumnIncrement;

  final VoidCallback onExitToRoot;
  final void Function(String id) onEnterFolder;

  /// 根目录没有库内层级可退，但从概览/深链进入且路由可返回时，
  /// 仍在这颗统一按钮上提供路由返回，避免被面包屑操作栏占住 leading 后丢失。
  final bool showRootRouteBack;

  @override
  Widget build(BuildContext context) {
    return Obx(() => _buildActionBar(context));
  }

  Widget _buildActionBar(BuildContext context) {
    final s = AppSemantic.of(context);
    final inDetail = viewModel.isInDetail;
    final showBack =
        inDetail || viewModel.currentFolderId.value != null || showRootRouteBack;
    if (inDetail) {
      final items = viewModel.currentItems;
      final totalSize = items.fold(BigInt.zero, (sum, item) => sum + item.fileSize);
      return LayoutBuilder(
        builder: (context, constraints) {
          final hasBoundedWidth = constraints.hasBoundedWidth;
          return Padding(
            padding: EdgeInsets.fromLTRB(
              appMetrics.kSpace16,
              appMetrics.kSpace8,
              appMetrics.kSpace8,
              appMetrics.kSpace4,
            ),
            child: Row(
              mainAxisSize: hasBoundedWidth ? MainAxisSize.max : MainAxisSize.min,
              children: [
                // 返回按钮（左侧）：只调统一入口，层级判断在 page 侧
                AnimatedOpacity(
                  opacity: showBack ? 1.0 : 0.0,
                  duration: AppMotion.fast,
                  child: IgnorePointer(
                    ignoring: !showBack,
                    child: DesktopHeadToolsButton(
                      icon: DrawIcon(StrokeIcons.arrowBack),
                      size: AppTheme.metrics.kSpace40,
                      onTap: onBack,
                    ),
                  ),
                ),
                SizedBox(width: appMetrics.kSpace8),
                Flexible(
                  child: Text(
                    '集合内媒体 ${items.length} 项 · ${_formatBytes(totalSize)}',
                    style: AppTextStyles.body(context),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (hasBoundedWidth) const Spacer(),
                if (!hasBoundedWidth) SizedBox(width: appMetrics.kSpace8),
                // 列数调节
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DrawIcon(
                      StrokeIcons.gridView,
                      size: scaleW(16),
                      color: s.textTertiary,
                    ),
                    SizedBox(width: appMetrics.kSpace4),
                    IconButton(
                      icon: DrawIcon(StrokeIcons.remove),
                      iconSize: scaleW(16),
                      padding: EdgeInsets.all(appMetrics.kSpace4),
                      constraints: BoxConstraints(minWidth: scaleW(28), minHeight: scaleW(28)),
                      tooltip: '减少列数',
                      onPressed: detailColumnCount > 1 ? onColumnDecrement : null,
                    ),
                    Text('$detailColumnCount 列', style: AppTextStyles.role(
                      context,
                      fontSize: appMetrics.fontSize12,
                      color: s.textTertiary,
                    )),
                    IconButton(
                      icon: DrawIcon(StrokeIcons.add),
                      iconSize: scaleW(16),
                      padding: EdgeInsets.all(appMetrics.kSpace4),
                      constraints: BoxConstraints(minWidth: scaleW(28), minHeight: scaleW(28)),
                      tooltip: '增加列数',
                      onPressed: detailColumnCount < 10 ? onColumnIncrement : null,
                    ),
                  ],
                ),
                SizedBox(width: appMetrics.kSpace4),
                // 排序按钮
                AppPopupMenuButton<MediaItemSortOrder>(
                  tooltip: '排序',
                  icon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DrawIcon(StrokeIcons.sort, size: scaleW(18)),
                      SizedBox(width: appMetrics.kSpace4),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: scaleW(72)),
                        child: Text(
                          viewModel.itemSortOrder.value.label,
                          style: AppTextStyles.role(
                            context,
                            fontSize: appMetrics.fontSize12,
                            color: s.textTertiary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  onSelected: (v) => viewModel.itemSortOrder.value = v,
                  itemBuilder: (_) => MediaItemSortOrder.values
                      .map(
                        (o) => GlassMenuItem<MediaItemSortOrder>(
                          value: o,
                          label: o.label,
                          selected: viewModel.itemSortOrder.value == o,
                        ),
                      )
                      .toList(),
                ),
              ],
            ),
          );
        },
      );
    }

    // 浏览模式：面包屑 + 集合排序
    final hasBreadcrumb =
        viewModel.currentFolderTrail.isNotEmpty ||
        viewModel.currentSmartFolder != null ||
        viewModel.isInDupGroup;
    final hasNodes = viewModel.enabledRemoteNodes.isNotEmpty;

    // 使用 LayoutBuilder 判断宽度是否有界，避免在 AppBar.leading 等无界父容器中使用
    // Spacer 导致 RenderFlex 宽度约束异常
    return LayoutBuilder(
      builder: (context, constraints) {
        final hasBoundedWidth = constraints.hasBoundedWidth;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            appMetrics.kSpace16,
            appMetrics.kSpace4,
            appMetrics.kSpace8,
            appMetrics.kSpace4,
          ),
          child: Row(
            mainAxisSize: hasBoundedWidth ? MainAxisSize.max : MainAxisSize.min,
            children: [
              // 浏览层返回与面包屑并存：返回只退一层，面包屑可跨级。
              // 根目录不显示，避免与外壳的模块级返回重复。
              if (showBack) ...[
                DesktopHeadToolsButton(
                  key: const ValueKey('media-library-browse-back'),
                  icon: DrawIcon(StrokeIcons.arrowBack),
                  size: AppTheme.metrics.kSpace40,
                  tooltip: '返回上一级',
                  onTap: onBack,
                ),
                SizedBox(width: appMetrics.kSpace8),
              ],
              // 左侧：面包屑 (带文件夹时) 或节点数提示 (纯根目录时)
              if (hasBreadcrumb) Flexible(child: _buildBreadcrumb(context)),
              if (!hasBreadcrumb && hasNodes)
                Flexible(
                  child: Text(
                    '已连接节点 ${viewModel.enabledRemoteNodes.length} 个',
                    style: AppTextStyles.role(
                      context,
                      fontSize: appMetrics.fontSize12,
                      color: s.textTertiary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              // 将左侧内容推到最左，右侧控件紧靠右边
              if (hasBoundedWidth) const Spacer(),
              if (!hasBoundedWidth) SizedBox(width: appMetrics.kSpace8),
              // 右侧：节点数小标签 + 集合排序按钮，整体作为刚性块不溢出（不加宽度上限，避免窄约束下内部 Row 溢出）
              Flexible(
                flex: 0,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (hasBreadcrumb && hasNodes) ...[
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: scaleW(80)),
                        child: Text(
                          '已连接节点 ${viewModel.enabledRemoteNodes.length} 个',
                          style: AppTextStyles.role(
                            context,
                            fontSize: appMetrics.fontSize12,
                            color: s.textTertiary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      SizedBox(width: appMetrics.kSpace8),
                    ],
                    // 集合排序按钮（浏览层：根目录、文件夹内、智能文件夹均显示）
                    AppPopupMenuButton<CollectionSortOrder>(
                      tooltip: '集合排序',
                      icon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DrawIcon(StrokeIcons.sort, size: scaleW(18)),
                          SizedBox(width: appMetrics.kSpace4),
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: scaleW(72)),
                            child: Text(
                              viewModel.collectionSortOrder.value.label,
                              style: AppTextStyles.role(
                                context,
                                fontSize: appMetrics.fontSize12,
                                color: s.textTertiary,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      onSelected: (v) => viewModel.collectionSortOrder.value = v,
                      itemBuilder: (_) => CollectionSortOrder.values
                          .map(
                            (o) => GlassMenuItem<CollectionSortOrder>(
                              value: o,
                              label: o.label,
                              selected: viewModel.collectionSortOrder.value == o,
                            ),
                          )
                          .toList(),
                    ),
                  ],
                ), // Row
              ), // Flexible
            ],
          ),
        );
      },
    );
  }

  Widget _buildBreadcrumb(BuildContext context) {
    final trail = viewModel.currentFolderTrail;
    final smartFolder = viewModel.currentSmartFolder;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            onPressed: () {
              onExitToRoot();
            },
            child: const Text('媒体库'),
          ),
          // Regular folder trail
          for (int index = 0; index < trail.length; index++) ...[
            DrawIcon(StrokeIcons.chevronRight, size: scaleW(18)),
            TextButton(
              onPressed: () => onEnterFolder(trail[index].id),
              child: PrivateText(trail[index].name),
            ),
          ],
          // 同名集合分组标题段（虚拟分组，面包屑末段，不可点击）
          if (viewModel.currentDupGroupTitle != null) ...[
            DrawIcon(StrokeIcons.chevronRight, size: scaleW(18)),
            PrivateText(viewModel.currentDupGroupTitle!, style: AppTextStyles.role(
              context,
              fontSize: appMetrics.fontSize12,
              color: AppSemantic.of(context).textSecondary,
              weight: FontWeight.w500,
            )),
          ],
          // Smart folder in trail (always root-level, no further sub-path)
          if (smartFolder != null) ...[
            DrawIcon(StrokeIcons.chevronRight, size: scaleW(18)),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DrawIcon(StrokeIcons.autoAwesome, size: scaleW(14)),
                SizedBox(width: appMetrics.kSpace4),
                PrivateText(smartFolder.name, style: AppTextStyles.role(
                  context,
                  fontSize: appMetrics.fontSize12,
                  color: AppSemantic.of(context).textSecondary,
                  weight: FontWeight.w500,
                )),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 体积格式化（B/KB/MB/GB），详情模式统计文本专用。
String _formatBytes(BigInt bytes) {
  final d = bytes.toDouble();
  if (d < 1024) return '${d.toStringAsFixed(0)} B';
  if (d < 1024 * 1024) return '${(d / 1024).toStringAsFixed(1)} KB';
  if (d < 1024 * 1024 * 1024) {
    return '${(d / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(d / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
