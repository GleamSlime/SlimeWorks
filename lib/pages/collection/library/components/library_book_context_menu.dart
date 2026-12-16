import 'package:material_ui/material_ui.dart';
import 'package:smart_context_menu/smart_context_menu.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';

import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/pages/collection/picture/components/media_card_context_menu.dart';

/// 书籍卡菜单动作；[name] 同时作为菜单与快捷按钮的稳定测试 id。
enum LibraryBookMenuAction {
  info,
  rename,
  cover,
  favorite,
  select,
  move,
  delete,
}

/// 书籍卡统一悬浮菜单。
///
/// 菜单定义集中在这里，书籍卡只负责动作分发；快捷栏与普通列表共用同一组
/// item，避免同一操作维护两份标题、图标和回调。
class LibraryBookContextMenu extends StatelessWidget {
  const LibraryBookContextMenu({
    super.key,
    required this.metadata,
    required this.enabled,
    required this.onPreviewTap,
    required this.onAction,
    required this.child,
  });

  final NovelMetadata metadata;
  final bool enabled;
  final VoidCallback onPreviewTap;
  final ValueChanged<LibraryBookMenuAction> onAction;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    SmartContextMenuItem item(
      LibraryBookMenuAction action,
      String label,
      StrokeIcon icon, {
      bool destructive = false,
    }) {
      return buildMediaCardMenuAction(
        context,
        MediaCardMenuAction(
          id: action.name,
          label: label,
          icon: icon,
          destructive: destructive,
          onTap: () => onAction(action),
        ),
      );
    }

    return MediaCardContextMenu(
      enabled: enabled,
      onPreviewTap: onPreviewTap,
      quickActionIds: const {
        'info',
        'rename',
        'cover',
        'favorite',
        'select',
      },
      items: [
        item(
          LibraryBookMenuAction.info,
          '书籍信息',
          StrokeIcons.infoOutline,
        ),
        item(LibraryBookMenuAction.rename, '重命名', StrokeIcons.edit),
        item(LibraryBookMenuAction.cover, '更换封面', StrokeIcons.photoLibrary),
        item(
          LibraryBookMenuAction.favorite,
          metadata.isFavorite ? '取消收藏' : '加入收藏',
          metadata.isFavorite
              ? StrokeIcons.favorite
              : StrokeIcons.favoriteBorder,
        ),
        item(
          LibraryBookMenuAction.select,
          '进入多选',
          StrokeIcons.checklist,
        ),
        item(
          LibraryBookMenuAction.move,
          '移动到文件夹',
          StrokeIcons.driveFileMove,
        ),
        mediaCardMenuDivider('destructive_group'),
        item(
          LibraryBookMenuAction.delete,
          '删除',
          StrokeIcons.deleteOutline,
          destructive: true,
        ),
      ],
      child: child,
    );
  }
}
