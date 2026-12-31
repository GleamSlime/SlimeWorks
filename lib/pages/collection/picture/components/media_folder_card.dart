import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:smart_context_menu/smart_context_menu.dart';

import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/utils/format.dart';
import 'package:slime_works/pages/collection/picture/components/lost_badge.dart';
import 'package:slime_works/pages/collection/picture/components/media_card_context_menu.dart';
import 'package:slime_works/core/widgets/expandable_card_route.dart';
import 'package:slime_works/pages/collection/picture/components/media_cutout_card.dart';
import 'package:slime_rust/rust/api/media_collection.dart' as media_api;
import 'package:slime_works/components/icons/stroke_icons.g.dart';

class MediaFolderCard extends StatefulWidget {
  const MediaFolderCard({
    super.key,
    required this.folder,
    required this.coverSource,
    required this.itemCount,
    required this.resourceCount,
    required this.totalSize,
    required this.typeLabel,
    required this.isSelected,
    required this.onTap,
    required this.onLongPress,
    required this.onRename,
    required this.onDelete,
    required this.isRemote,
    required this.nodeName,
    this.onTransfer,
    this.onPullToLocal,
    this.onDeleteNodeFiles,
    this.onRescan,
    this.isLost = false,
    this.coverLoading = false,
  });

  final media_api.MediaFolder folder;
  final String? coverSource;

  /// 点开该文件夹能看到的卡片数（子文件夹 + 本层集合）
  final int itemCount;

  /// 子树内仍然存在的资源条数
  final int resourceCount;

  /// 子树内仍然存在的资源体积
  final BigInt totalSize;

  /// 卡片类型徽章：文件夹 / 同名分组 / 远程文件夹
  final String typeLabel;
  final bool isSelected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final bool isRemote;
  final String? nodeName;
  final VoidCallback? onTransfer;
  final VoidCallback? onPullToLocal;
  final VoidCallback? onDeleteNodeFiles;

  /// 「原路径软链」文件夹专用：右键增量重扫源目录；非软链为 null 不显示。
  final VoidCallback? onRescan;
  final bool isLost;

  /// 文件夹封面来自某个集合，该集合封面正在生成时显示加载态。
  final bool coverLoading;

  @override
  State<MediaFolderCard> createState() => _MediaFolderCardState();
}

class _MediaFolderCardState extends State<MediaFolderCard> {
  bool _hovering = false;

  Worker? _privacyWorker;

  @override
  void initState() {
    super.initState();
    final prefs = getIt.isRegistered<MediaPrefsService>()
        ? getIt.get<MediaPrefsService>()
        : null;
    if (prefs != null) {
      _privacyWorker = ever(prefs.privacyMode, (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _privacyWorker?.dispose();
    super.dispose();
  }

  List<SmartContextMenuItem> _menuItems(BuildContext context) {
    final destructive = <SmartContextMenuItem>[
      if (widget.isRemote && widget.onDeleteNodeFiles != null)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'delete_node_files',
            label: '删除节点本地文件',
            icon: StrokeIcons.cloudOff,
            destructive: true,
            onTap: widget.onDeleteNodeFiles!,
          ),
        ),
      buildMediaCardMenuAction(
        context,
        MediaCardMenuAction(
          id: 'delete',
          label: '删除文件夹',
          icon: StrokeIcons.deleteOutline,
          destructive: true,
          onTap: widget.onDelete,
        ),
      ),
    ];
    return [
      buildMediaCardMenuAction(
        context,
        MediaCardMenuAction(
          id: 'rename',
          label: '重命名文件夹',
          icon: StrokeIcons.driveFileRenameOutline,
          onTap: widget.onRename,
        ),
      ),
      if (widget.onTransfer != null)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'transfer',
            label: '转移集合到...',
            icon: StrokeIcons.driveFolderUpload,
            onTap: widget.onTransfer!,
          ),
        ),
      if (widget.onRescan != null)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
              id: 'rescan',
              label: '重新扫描（软链源目录）',
              icon: StrokeIcons.link,
              onTap: widget.onRescan!),
        ),
      if (widget.isRemote && widget.onPullToLocal != null)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'pull_to_local',
            label: '拉取到本地',
            icon: StrokeIcons.download,
            onTap: widget.onPullToLocal!,
          ),
        ),
      if (mediaCardIsMobile)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
              id: 'select',
              label: '进入多选',
              icon: StrokeIcons.checklist,
              onTap: widget.onLongPress),
        ),
      // 重命名是必有普通项，删除组前始终保留分隔。
      mediaCardMenuDivider('destructive_group'),
      ...destructive,
    ];
  }

  /// 卡片完整视觉（含手势层），build 与展开转场的封面副本共用同一份。
  Widget buildCardVisual(BuildContext context) {
    void handleTap() {
      // 封面副本必须点击瞬间构建：转场时再调用，来源卡片可能已 unmount，
      // 延迟构建会踩失效 context（真机表现为封面白屏、退化为正文直出）。
      ExpandableCardOrigin.capture(context, cover: buildCardVisual(context));
      widget.onTap();
    }

    return MediaCardContextMenu(
      items: _menuItems(context),
      quickActionIds: const {
        'rename',
        'transfer',
        'pull_to_local',
        'select',
      },
      onPreviewTap: handleTap,
      // 点击识别必须位于菜单 RawGestureDetector 的内层；放在外层会在
      // 移动端被菜单的 TapGestureRecognizer 抢走，导致普通点击无效。
      child: GestureDetector(
        onTap: handleTap,
        onLongPress: mediaCardIsMobile ? null : widget.onLongPress,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() => _hovering = false),
          child: MediaCutoutCard(
            selected: widget.isSelected,
            hovered: _hovering,
            label: widget.typeLabel,
            // 「N 项」是点开能看到的卡片数，和正文里的「共 N 资源」两个口径，
            // 分放右上标签和正文正好各自说一件事
            tagLabel: '${widget.itemCount} 项',
            tagIcon: StrokeIcons.folder,
            title: widget.folder.name,
            body: widget.resourceCount > 0
                ? '共 ${widget.resourceCount} 资源'
                : '暂无资源',
            footIcon:
                widget.isRemote ? StrokeIcons.cloud : StrokeIcons.computer,
            footName: widget.isRemote ? (widget.nodeName ?? '远程节点') : '本机',
            footReadout: formatFileSize(widget.totalSize),
            media: MediaCardCover(
              source: widget.coverSource,
              placeholderIcon: StrokeIcons.folder,
              lostIcon: StrokeIcons.folderOff,
              isLost: widget.isLost,
              loading: widget.coverLoading,
            ),
            mediaOverlay: widget.isLost
                ? Align(
                    alignment: Alignment.topLeft,
                    child: Padding(
                      padding: EdgeInsets.only(
                          left: appMetrics.kSpace8, top: appMetrics.kSpace8),
                      child: const LostBadge(),
                    ),
                  )
                : null,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return buildCardVisual(context);
  }
}
