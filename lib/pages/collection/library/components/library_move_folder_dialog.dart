import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

/// 移动目标选择结果：移回根目录的哨兵值（文件夹 id 不会等于它）。
const String kLibraryMoveToRootValue = '__ROOT__';

/// 统一的「移动到文件夹」选择框。
///
/// 返回 `null` 表示取消；[kLibraryMoveToRootValue] 表示移回根目录；其余为目标文件夹 id。
/// 新书库的单书/批量移动与旧书库页共用同一份文件夹树与交互。
Future<String?> showLibraryMoveFolderDialog(
  BuildContext context, {
  required NovelLibraryViewModel viewModel,
  String? contextFolderId,
  String? currentFolderId,
}) async {
  final foldersToShow = contextFolderId != null
      ? viewModel.getChildFolders(contextFolderId)
      : viewModel.getRootFolders();
  // 已是目标文件夹自身不再作为候选项
  final candidates = foldersToShow
      .where((folder) => folder.id != currentFolderId)
      .toList();
  final showRootOption = contextFolderId != null || currentFolderId != null;

  final result = await showDialog<String>(
    context: context,
    builder: (dialogContext) => SimpleDialog(
      title: const Text('移动到文件夹'),
      children: [
        if (showRootOption)
          SimpleDialogOption(
            key: const ValueKey('library-move-folder-root'),
            onPressed: () =>
                Navigator.of(dialogContext).pop(kLibraryMoveToRootValue),
            child: Row(
              children: [
                DrawIcon(StrokeIcons.home),
                SizedBox(width: AppTheme.metrics.kSpace8),
                const Text('移回根目录'),
              ],
            ),
          ),
        ...candidates.map(
          (folder) => SimpleDialogOption(
            key: ValueKey('library-move-folder-${folder.id}'),
            onPressed: () => Navigator.of(dialogContext).pop(folder.id),
            child: Row(
              children: [
                DrawIcon(StrokeIcons.folder),
                SizedBox(width: AppTheme.metrics.kSpace8),
                PrivateText(folder.name),
              ],
            ),
          ),
        ),
        if (candidates.isEmpty && !showRootOption)
          SimpleDialogOption(
            child: Text(
              '暂无文件夹',
              style: AppTextStyles.role(
                context,
                fontSize: AppTheme.metrics.fontSize13,
                color: AppSemantic.of(context).textTertiary,
              ),
            ),
          ),
      ],
    ),
  );
  return result;
}
