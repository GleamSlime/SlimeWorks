import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/pages/collection/picture/components/media_card_context_menu.dart';

/// 文件夹卡菜单动作，同时作为快捷按钮的稳定 id。
enum LibraryFolderMenuAction { rename, select, delete }

/// 书库文件夹的统一悬浮菜单。
class LibraryFolderContextMenu extends StatelessWidget {
  const LibraryFolderContextMenu({
    super.key,
    this.menuKey,
    required this.enabled,
    required this.onPreviewTap,
    required this.onAction,
    required this.child,
  });

  final Key? menuKey;
  final bool enabled;
  final VoidCallback onPreviewTap;
  final ValueChanged<LibraryFolderMenuAction> onAction;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MediaCardContextMenu(
      key: menuKey,
      enabled: enabled,
      onPreviewTap: onPreviewTap,
      quickActionIds: const {'folder_rename', 'folder_select'},
      items: [
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'folder_rename',
            label: '重命名文件夹',
            icon: StrokeIcons.driveFileRenameOutline,
            onTap: () => onAction(LibraryFolderMenuAction.rename),
          ),
        ),
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'folder_select',
            label: '进入多选',
            icon: StrokeIcons.checklist,
            onTap: () => onAction(LibraryFolderMenuAction.select),
          ),
        ),
        mediaCardMenuDivider('destructive_group'),
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'folder_delete',
            label: '删除文件夹',
            icon: StrokeIcons.deleteOutline,
            destructive: true,
            onTap: () => onAction(LibraryFolderMenuAction.delete),
          ),
        ),
      ],
      child: child,
    );
  }
}
