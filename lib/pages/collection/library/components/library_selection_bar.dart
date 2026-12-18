import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/pages/collection/library/components/library_move_folder_dialog.dart';

/// 批量删除确认：按钮与 Delete 快捷键共用同一入口，并明确书籍/文件夹级联范围。
Future<void> confirmDeleteSelected(
  BuildContext context,
  NovelLibraryViewModel viewModel,
) async {
  final selectedIds = viewModel.selectedIds.toList();
  final count = selectedIds.length;
  if (count == 0) return;
  final folderCount = selectedIds.where((id) {
    return viewModel.isRemoteFolderId(id) ||
        viewModel.folders.any((folder) => folder.id == id);
  }).length;
  final bookCount = count - folderCount;
  final scope = <String>[];
  if (bookCount > 0) {
    scope.add('删除书籍将同时清理其阅读进度、统计、批注与本地缓存');
  }
  if (folderCount > 0) {
    scope.add('删除文件夹仅移除文件夹本身，其中书籍移回根目录');
  }
  final detail = bookCount > 0 && folderCount > 0
      ? '（$bookCount 本书籍、$folderCount 个文件夹）'
      : '';
  final confirmed = await AppDialog.confirm(
    context,
    title: '确认删除',
    message:
        '确定删除已选中的 $count 个项目$detail？${scope.join('；')}。此操作不可撤销。',
    confirmLabel: '确认删除',
    confirmColor: AppSemantic.of(context).danger.color,
  );
  if (confirmed) {
    await viewModel.deleteSelected();
  }
}

/// 多选状态时显示在底部的操作栏
class LibrarySelectionBar extends StatelessWidget {
  final NovelLibraryViewModel viewModel;

  const LibrarySelectionBar({super.key, required this.viewModel});

  Future<void> _confirmDelete(BuildContext context) {
    return confirmDeleteSelected(context, viewModel);
  }

  void _showMoveFolderDialog(BuildContext context) async {
    final vm = viewModel;
    final result = await showLibraryMoveFolderDialog(
      context,
      viewModel: vm,
      contextFolderId: vm.currentFolderId.value,
    );
    if (result == null) return;
    await vm.moveSelectedToFolder(
      result == kLibraryMoveToRootValue ? null : result,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() => _buildBar(context));
  }

  Widget _buildBar(BuildContext context) {
    final s = AppSemantic.of(context);
    final count = viewModel.selectedIds.length;

    final selectedNovels = viewModel.selectedIds
        .map((id) => viewModel.novels.firstWhereOrNull((n) => n.id == id))
        .whereType<NovelMetadata>()
        .toList();
    final allFavorited = selectedNovels.isNotEmpty && selectedNovels.every((n) => n.isFavorite);

    return Container(
      height: appMetrics.kSpace48 + appMetrics.kSpace16,
      decoration: BoxDecoration(
        color: s.surface,
        boxShadow: [
          BoxShadow(
            color: s.shadowKey.withAlpha(20),
            blurRadius: 12,
            offset: const Offset(0, -4),
          ),
        ],
        border: Border(top: BorderSide(color: s.hairline)),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: appMetrics.kSpace16,
          vertical: appMetrics.kSpace8,
        ),
        child: Row(
          children: [
            IconButton(
              onPressed: viewModel.toggleSelectAll,
              icon: DrawIcon(
                viewModel.selectedIds.length == viewModel.filteredItems.length
                    ? StrokeIcons.checkBox
                    : StrokeIcons.checkBoxOutlineBlank,
              ),
              tooltip: '全选',
            ),
            SizedBox(width: AppTheme.metrics.kSpace4),
            Text(
              '已选 $count 项',
              style: AppTextStyles.role(
                context,
                fontSize: AppTheme.metrics.fontSize13,
                weight: FontWeight.w500,
                color: s.textSecondary,
              ),
            ),
            const Spacer(),
            // 收藏 / 取消收藏
            IconButton(
              onPressed: count > 0 && selectedNovels.isNotEmpty
                  ? () => viewModel.favoriteSelected()
                  : null,
              icon: DrawIcon(
                allFavorited
                    ? StrokeIcons.favorite
                    : StrokeIcons.favoriteBorder,
                color: allFavorited ? s.accent : null,
              ),
              tooltip: allFavorited ? '取消收藏' : '加入收藏',
            ),
            // 移动到文件夹
            IconButton(
              onPressed: count > 0 && selectedNovels.isNotEmpty
                  ? () => _showMoveFolderDialog(context)
                  : null,
              icon: DrawIcon(StrokeIcons.driveFileMove),
              tooltip: '移动到文件夹',
            ),
            SizedBox(width: AppTheme.metrics.kSpace4),
            TextButton(onPressed: viewModel.exitSelection, child: const Text('取消')),
            SizedBox(width: AppTheme.metrics.kSpace8),
            FilledButton.icon(
              onPressed: count > 0 ? () => _confirmDelete(context) : null,
              icon: DrawIcon(StrokeIcons.deleteOutline, size: AppTheme.metrics.iconSize18),
              label: const Text('删除'),
              style: FilledButton.styleFrom(
                backgroundColor: s.danger.color,
                // 实心状态底上的字现已有档：onStatusBadge（恒白）
                foregroundColor: s.onStatusBadge,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
