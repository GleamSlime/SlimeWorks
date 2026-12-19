import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/transcription_task_queue.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_chips.dart';
import 'package:slime_works/core/widgets/empty_state.dart';
import 'package:slime_works/core/widgets/glass_menu.dart';
import 'package:slime_rust/rust/api/music_player.dart' as music_api;
import 'package:slime_works/view_models/music_player_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/pages/music_player/components/playlist_sidebar_widgets.dart';
import 'package:slime_works/components/window/sidebar_business_row.dart';

/// 播放列表业务内菜单：桌面端挂载到左侧导航，移动端在底部面板复用。
class PlaylistSidebar extends StatelessWidget {
  final MusicPlayerViewModel viewModel;
  final VoidCallback? onNavigate;

  const PlaylistSidebar({super.key, required this.viewModel, this.onNavigate});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(context),
        Obx(() => _buildBreadcrumb(context)),
        const AppDivider(),
        Expanded(
          child: Obx(() => _buildContent(context)),
        ),
      ],
    );
  }

  /// 标题 + 新建目录/播放列表入口。
  Widget _buildHeader(BuildContext context) {
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.fromLTRB(m.kSpace16, m.kSpace12, m.kSpace8, m.kSpace8),
      child: Row(
        children: [
          Expanded(
            child: Text('播放列表', style: AppTextStyles.cardTitle(context)),
          ),
          ToolIconButton(
            icon: StrokeIcons.createNewFolder,
            onPressed: () => _showCreateFolderDialog(context),
            tooltip: '新建子目录',
          ),
          ToolIconButton(
            icon: StrokeIcons.add,
            onPressed: () => _showCreatePlaylistDialog(context),
            tooltip: '新建播放列表',
          ),
        ],
      ),
    );
  }

  /// 面包屑导航。
  Widget _buildBreadcrumb(BuildContext context) {
    final breadcrumbs = viewModel.breadcrumbFolders;
    if (breadcrumbs.isEmpty && viewModel.currentFolderId.value == null) {
      return const SizedBox.shrink();
    }
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.fromLTRB(m.kSpace12, 0, m.kSpace12, m.kSpace8),
      child: Wrap(
        alignment: WrapAlignment.start,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: m.kSpace2,
        runSpacing: m.kSpace2,
        children: [
          PlaylistBreadcrumbChip(
            label: '全部',
            onTap: () => _navigate(() => viewModel.navigateToFolder(null)),
            isActive: viewModel.currentFolderId.value == null,
          ),
          for (int i = 0; i < breadcrumbs.length; i++) ...[
            DrawIcon(
              StrokeIcons.chevronRight,
              size: m.iconSize14,
              color: AppSemantic.of(context).textTertiary,
            ),
            PlaylistBreadcrumbChip(
              label: breadcrumbs[i].name,
              onTap: () => _navigate(() => viewModel.navigateToFolder(breadcrumbs[i].id)),
              isActive: i == breadcrumbs.length - 1,
            ),
          ],
        ],
      ),
    );
  }

  /// 路径映射 + 子目录 + 播放列表列表。
  Widget _buildContent(BuildContext context) {
    final m = AppTheme.metrics;
    final currentFolderId = viewModel.currentFolderId.value;
    final mappings = viewModel.pathMappings
        .where((item) => item.folderId == currentFolderId)
        .toList();
    final subFolders = viewModel.currentSubFolders;
    final folderPlaylists = viewModel.currentFolderPlaylists;
    if (mappings.isEmpty && subFolders.isEmpty && folderPlaylists.isEmpty) {
      return EmptyState(
        title: '暂无内容',
        icon: StrokeIcons.folderOpen,
        compact: true,
        action: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton.icon(
              icon: DrawIcon(StrokeIcons.createNewFolder, size: m.iconSize16),
              label: const Text('新建子目录'),
              onPressed: () => _showCreateFolderDialog(context),
            ),
            TextButton.icon(
              icon: DrawIcon(StrokeIcons.add, size: m.iconSize16),
              label: const Text('新建播放列表'),
              onPressed: () => _showCreatePlaylistDialog(context),
            ),
          ],
        ),
      );
    }
    return ListView.builder(
      padding: EdgeInsets.symmetric(vertical: m.kSpace4),
      itemCount: mappings.length + subFolders.length + folderPlaylists.length,
      itemBuilder: (context, index) {
        // 先显示路径映射，再显示子目录，最后播放列表
        if (index < mappings.length) {
          final mapping = mappings[index];
          return _PathMappingTile(
            node: mapping,
            onRemove: () => viewModel.removePathMapping(mapping.path),
            onRefresh: () => viewModel.refreshPathMapping(mapping.path),
          );
        }
        final adjustedIndex = index - mappings.length;
        if (adjustedIndex < subFolders.length) {
          final folder = subFolders[adjustedIndex];
          return _FolderTile(
            folder: folder,
            onTap: () => _navigate(() => viewModel.navigateToFolder(folder.id)),
            onRename: (name) => viewModel.renameFolder(folder.id, name),
            onDelete: () => viewModel.deleteFolder(folder.id),
          );
        }
        final playlist = folderPlaylists[adjustedIndex - subFolders.length];
        final isSelected = viewModel.currentPlaylistId.value == playlist.id;
        return _PlaylistTile(
          playlist: playlist,
          isSelected: isSelected,
          onTap: () => _navigate(() => viewModel.selectPlaylist(playlist.id)),
          onRename: (name) => viewModel.renamePlaylist(playlist.id, name),
          onDelete: () => viewModel.deletePlaylist(playlist.id),
        );
      },
    );
  }

  /// 执行导航并在移动端面板场景通知关闭。
  void _navigate(VoidCallback action) {
    action();
    onNavigate?.call();
  }

  /// 新建播放列表弹窗。
  void _showCreatePlaylistDialog(BuildContext context) {
    showPlaylistNameDialog(
      context,
      title: '新建播放列表',
      initialName: '新播放列表',
      hintText: '播放列表名称',
      confirmText: '创建',
      onSubmit: viewModel.createPlaylist,
    );
  }

  /// 新建子目录弹窗。
  void _showCreateFolderDialog(BuildContext context) {
    showPlaylistNameDialog(
      context,
      title: '新建子目录',
      initialName: '新目录',
      hintText: '目录名称',
      confirmText: '创建',
      onSubmit: viewModel.createSubFolder,
    );
  }
}

/// 目录条目。
class _FolderTile extends StatelessWidget {
  final music_api.FolderInfo folder;
  final VoidCallback onTap;
  final Function(String) onRename;
  final VoidCallback onDelete;

  const _FolderTile({
    required this.folder,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return SidebarBusinessMenuRow(
      leading: DrawIcon(
        StrokeIcons.folder,
        size: m.iconSize18,
        // 目录比播放列表低一档权重：同一层里靠饱和度区分，而不是靠字号。
        color: s.accent.withValues(alpha: 0.7),
      ),
      title: folder.name,
      onTap: onTap,
      trailing: PlaylistPopupActionButton(
        tooltip: '目录操作',
        onSelected: (action) {
          switch (action) {
            case 'rename':
              _showRenameDialog(context);
              break;
            case 'delete':
              onDelete();
              break;
            case 'transcribe':
              _transcribeFolder(context);
              break;
          }
        },
        itemBuilder: (ctx) => [
          GlassMenuItem(
            value: 'transcribe',
            label: '批量语音识别',
            icon: StrokeIcons.graphicEq,
          ),
          GlassMenuItem(
            value: 'rename',
            label: '重命名',
            icon: StrokeIcons.driveFileRenameOutline,
          ),
          GlassMenuItem(
            value: 'delete',
            label: '删除',
            icon: StrokeIcons.deleteOutline,
            destructive: true,
          ),
        ],
      ),
    );
  }

  /// 批量识别文件夹下的所有音频。
  /// 性能修复（审计 #4）：getPlaylistItems 已改 async FFI，这里随之 await 化，
  /// 全部入队完成后再提示，不再同步阻塞 UI
  Future<void> _transcribeFolder(BuildContext context) async {
    final viewModel = Get.find<MusicPlayerViewModel>();
    final queue = getIt<TranscriptionTaskQueue>();
    // 获取该文件夹下所有播放列表的歌曲
    final folderPlaylists = viewModel.playlists.where((p) => p.folderId == folder.id);
    for (final playlist in folderPlaylists) {
      final items = await music_api.getPlaylistItems(playlistId: playlist.id);
      for (final item in items) {
        queue.enqueue(audioFilePath: item.filePath, displayName: item.title);
      }
    }
    if (!context.mounted) return;
    AppFeedback.success('已添加文件夹「${folder.name}」的音频到识别队列');
  }

  /// 重命名目录弹窗。
  void _showRenameDialog(BuildContext context) {
    showPlaylistNameDialog(
      context,
      title: '重命名目录',
      initialName: folder.name,
      hintText: '目录名称',
      confirmText: '确定',
      onSubmit: onRename,
    );
  }
}

/// 播放列表条目。
class _PlaylistTile extends StatelessWidget {
  final music_api.Playlist playlist;
  final bool isSelected;
  final VoidCallback onTap;
  final Function(String) onRename;
  final VoidCallback onDelete;

  const _PlaylistTile({
    required this.playlist,
    required this.isSelected,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return SidebarBusinessMenuRow(
      selected: isSelected,
      leading: DrawIcon(
        playlist.isDefault ? StrokeIcons.queueMusic : StrokeIcons.playlistPlay,
        size: m.iconSize18,
        color: isSelected ? s.accent : s.textTertiary,
      ),
      title: playlist.name,
      subtitle: '${playlist.itemCount} 首',
      titleColor: isSelected ? s.accentText : s.textPrimary,
      fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
      onTap: onTap,
      trailing: PlaylistPopupActionButton(
        tooltip: '播放列表操作',
        onSelected: (action) {
          switch (action) {
            case 'rename':
              _showRenameDialog(context);
              break;
            case 'delete':
              if (!playlist.isDefault) onDelete();
              break;
          }
        },
        itemBuilder: (ctx) => [
          GlassMenuItem(
            value: 'rename',
            label: '重命名',
            icon: StrokeIcons.driveFileRenameOutline,
          ),
          if (!playlist.isDefault)
            GlassMenuItem(
              value: 'delete',
              label: '删除',
              icon: StrokeIcons.deleteOutline,
              destructive: true,
            ),
        ],
      ),
    );
  }

  /// 重命名播放列表弹窗。
  void _showRenameDialog(BuildContext context) {
    showPlaylistNameDialog(
      context,
      title: '重命名',
      initialName: playlist.name,
      hintText: '播放列表名称',
      confirmText: '确定',
      onSubmit: onRename,
    );
  }
}

/// 路径映射条目（可展开的树形结构）。
class _PathMappingTile extends StatefulWidget {
  final music_api.PathMappingNodeInfo node;
  final VoidCallback onRemove;
  final VoidCallback onRefresh;

  const _PathMappingTile({required this.node, required this.onRemove, required this.onRefresh});

  @override
  State<_PathMappingTile> createState() => _PathMappingTileState();
}

class _PathMappingTileState extends State<_PathMappingTile> {
  bool _isExpanded = true;

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SidebarBusinessMenuRow(
          dense: true,
          onTap: () => setState(() => _isExpanded = !_isExpanded),
          leading: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DrawIcon(
                _isExpanded ? StrokeIcons.expandMore : StrokeIcons.chevronRight,
                size: m.iconSize16,
                color: s.textTertiary,
              ),
              SizedBox(width: m.kSpace4),
              DrawIcon(
                StrokeIcons.link,
                size: m.iconSize16,
                color: node.hasAudio ? s.accent : s.textTertiary,
              ),
            ],
          ),
          title: node.name,
          titleColor: node.hasAudio ? s.accent : s.textPrimary,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (node.hasAudio) ...[
                Container(
                  padding: EdgeInsets.symmetric(horizontal: m.kSpace4, vertical: m.kSpace1),
                  decoration: BoxDecoration(
                    color: s.accentContainer,
                    borderRadius: m.radiusControl,
                  ),
                  child: Text(
                    '含音频',
                    style: AppTextStyles.overline(context).copyWith(
                      color: s.accentText,
                      fontSize: m.fontSize10,
                      letterSpacing: 0,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                SizedBox(width: m.kSpace4),
              ],
              PlaylistPopupActionButton(
                tooltip: '映射操作',
                onSelected: (value) {
                  switch (value) {
                    case 'remove':
                      widget.onRemove();
                      break;
                    case 'open_folder':
                      Process.run('open', [node.path]);
                      break;
                    case 'refresh':
                      widget.onRefresh();
                      break;
                  }
                },
                itemBuilder: (context) => [
                  GlassMenuItem(
                    value: 'open_folder',
                    label: '打开文件夹所在位置',
                    icon: StrokeIcons.folderOpen,
                  ),
                  GlassMenuItem(
                    value: 'refresh',
                    label: '刷新映射',
                    icon: StrokeIcons.refresh,
                  ),
                  GlassMenuItem(
                    value: 'remove',
                    label: '移除映射',
                    icon: StrokeIcons.linkOff,
                    destructive: true,
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_isExpanded && node.children.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(left: m.kSpace16),
            child: _buildChildren(node.children),
          ),
      ],
    );
  }

  /// 构建根节点下的子节点树。
  Widget _buildChildren(List<music_api.PathMappingNodeInfo> children) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children.map((child) => _PathMappingChildTile(node: child)).toList(),
    );
  }
}

/// 路径映射子节点。
class _PathMappingChildTile extends StatefulWidget {
  final music_api.PathMappingNodeInfo node;

  const _PathMappingChildTile({required this.node});

  @override
  State<_PathMappingChildTile> createState() => _PathMappingChildTileState();
}

class _PathMappingChildTileState extends State<_PathMappingChildTile> {
  bool _isExpanded = true;

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final isDir = node.nodeType == music_api.PathMappingNodeType.directory;
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SidebarBusinessMenuRow(
          dense: true,
          onTap: isDir
              ? () => setState(() => _isExpanded = !_isExpanded)
              : () => _onFileTap(context),
          leading: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isDir)
                DrawIcon(
                  _isExpanded ? StrokeIcons.expandMore : StrokeIcons.chevronRight,
                  size: m.iconSize14,
                  color: s.textTertiary,
                )
              else
                SizedBox(width: m.iconSize14),
              SizedBox(width: m.kSpace4),
              DrawIcon(_getIcon(node), size: m.iconSize14, color: _getIconColor(context, node)),
            ],
          ),
          title: node.name,
          fontSize: m.fontSize11,
          fontWeight: node.hasAudio ? FontWeight.w500 : FontWeight.w400,
          titleColor: _getTextColor(context, node) ?? s.textPrimary,
          trailing: node.fileSize != null
              ? Text(
                  _formatFileSize(node.fileSize!),
                  style: AppTextStyles.caption(context).copyWith(fontSize: m.fontSize10),
                )
              : null,
        ),
        if (isDir && _isExpanded && node.children.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(left: m.kSpace12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: node.children
                  .map((child) => _PathMappingChildTile(node: child))
                  .toList(),
            ),
          ),
      ],
    );
  }

  /// 节点类型对应图标。
  StrokeIcon _getIcon(music_api.PathMappingNodeInfo node) {
    switch (node.nodeType) {
      case music_api.PathMappingNodeType.directory:
        return StrokeIcons.folder;
      case music_api.PathMappingNodeType.audioFile:
        return StrokeIcons.audiotrack;
      case music_api.PathMappingNodeType.imageFile:
        return StrokeIcons.image;
      case music_api.PathMappingNodeType.cueFile:
        return StrokeIcons.description;
      case music_api.PathMappingNodeType.otherFile:
        return StrokeIcons.insertDriveFile;
    }
  }

  /// 节点类型对应图标色。
  Color _getIconColor(BuildContext context, music_api.PathMappingNodeInfo node) {
    final s = AppSemantic.of(context);
    switch (node.nodeType) {
      case music_api.PathMappingNodeType.directory:
        return s.accent.withValues(alpha: 0.7);
      case music_api.PathMappingNodeType.audioFile:
        return s.accent;
      case music_api.PathMappingNodeType.imageFile:
        // 图片/歌词的类型色走状态色族：裸 Colors.teal / Colors.orange 不随明暗，
        // 在暗色面板上就是一块刺眼的生色。
        return s.info.color;
      case music_api.PathMappingNodeType.cueFile:
        return s.warning.color;
      case music_api.PathMappingNodeType.otherFile:
        return s.textTertiary;
    }
  }

  /// 含音频节点的文字高亮色。
  Color? _getTextColor(BuildContext context, music_api.PathMappingNodeInfo node) {
    if (node.hasAudio || node.nodeType == music_api.PathMappingNodeType.audioFile) {
      return AppSemantic.of(context).accent;
    }
    return null;
  }

  /// 文件大小可读化。
  String _formatFileSize(int bytes) {
    final b = bytes;
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
    if (b < 1024 * 1024 * 1024) return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(b / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  /// 点击文件时的预览操作。
  void _onFileTap(BuildContext context) {
    final node = widget.node;
    switch (node.nodeType) {
      case music_api.PathMappingNodeType.imageFile:
        _previewImage(context, node);
        break;
      case music_api.PathMappingNodeType.cueFile:
        _previewCue(context, node);
        break;
      case music_api.PathMappingNodeType.audioFile:
      default:
        // 音频/其他文件：用系统默认应用打开
        Process.run('open', [node.path]);
        break;
    }
  }

  /// 预览图片。
  void _previewImage(BuildContext context, music_api.PathMappingNodeInfo node) {
    final file = File(node.path);
    if (!file.existsSync()) return;
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.all(m.kSpace8),
              child: Row(
                children: [
                  DrawIcon(StrokeIcons.image, size: m.iconSize16, color: s.info.color),
                  SizedBox(width: m.kSpace8),
                  Expanded(
                    child: Text(
                      node.name,
                      style: AppTextStyles.cardTitle(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: DrawIcon(StrokeIcons.close, size: m.iconSize18),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ),
            Flexible(
              child: Image.file(
                file,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => Padding(
                  padding: EdgeInsets.all(m.kSpace32),
                  child: Text('无法加载图片', style: AppTextStyles.body(context)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 预览 CUE 文件内容。
  void _previewCue(BuildContext context, music_api.PathMappingNodeInfo node) {
    final file = File(node.path);
    if (!file.existsSync()) return;
    final content = file.readAsStringSync();
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        child: SizedBox(
          width: scaleW(480),
          height: scaleW(400),
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.all(m.kSpace8),
                child: Row(
                  children: [
                    DrawIcon(StrokeIcons.description, size: m.iconSize16, color: s.warning.color),
                    SizedBox(width: m.kSpace8),
                    Expanded(
                      child: Text(
                        node.name,
                        style: AppTextStyles.cardTitle(context),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: DrawIcon(StrokeIcons.close, size: m.iconSize18),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              const AppDivider(),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.all(m.kSpace12),
                  child: SelectableText(content, style: AppTextStyles.mono(context)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
