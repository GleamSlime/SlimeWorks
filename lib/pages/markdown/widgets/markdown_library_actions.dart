import 'package:material_ui/material_ui.dart';

import '../../../components/icons/stroke_geometry.dart';
import '../../../components/icons/stroke_icons.g.dart';
import '../../../view_models/markdown/markdown_library_viewmodel.dart';
import '../models/markdown_models.dart';
import 'markdown_library_tile.dart';
import 'package:slime_works/core/widgets/app_menu.dart';

class MarkdownFolderBranch extends StatelessWidget {
  const MarkdownFolderBranch({
    super.key,
    required this.folder,
    required this.depth,
    required this.vm,
    required this.selectedId,
  });

  final MarkdownFolder folder;
  final int depth;
  final MarkdownLibraryViewModel vm;
  final String selectedId;

  @override
  Widget build(BuildContext context) {
    final children =
        vm.tree.value.folders
            .where((item) => item.parentId == folder.id)
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    return Column(
      children: [
        MarkdownTreeTile(
          label: folder.name,
          icon: StrokeIcons.folder,
          depth: depth,
          selected: selectedId == folder.id,
          onTap: () => vm.requestOpenFolder(folder.id),
        ),
        for (final child in children)
          MarkdownFolderBranch(
            folder: child,
            depth: depth + 1,
            vm: vm,
            selectedId: selectedId,
          ),
      ],
    );
  }
}

class MarkdownFolderTile extends StatelessWidget {
  const MarkdownFolderTile({
    super.key,
    required this.folder,
    required this.onOpen,
    required this.onRename,
    required this.onMove,
    required this.onDelete,
    required this.onEncrypt,
    required this.onDecrypt,
    required this.onUnlock,
    required this.onLock,
  });

  final MarkdownFolder folder;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onMove;
  final VoidCallback onDelete;
  final VoidCallback onEncrypt;
  final VoidCallback onDecrypt;
  final VoidCallback onUnlock;
  final VoidCallback onLock;

  @override
  Widget build(BuildContext context) {
    final vaultAction = !folder.encrypted
        ? 'encrypt'
        : folder.locked
        ? 'unlock'
        : 'decrypt';
    return _LibraryTile(
      key: ValueKey('markdown-folder-${folder.id}'),
      title: folder.name,
      subtitle: folder.encrypted
          ? (folder.locked ? '已加密 · 已锁定' : '已加密 · 已解锁')
          : '文件夹',
      icon: StrokeIcons.folder,
      encrypted: folder.encrypted,
      locked: folder.locked,
      onOpen: onOpen,
      onRename: onRename,
      onMove: onMove,
      onDelete: onDelete,
      vaultAction: vaultAction,
      onEncrypt: onEncrypt,
      onDecrypt: onDecrypt,
      onUnlock: onUnlock,
      onLock: onLock,
    );
  }
}

class MarkdownDocumentTile extends StatelessWidget {
  const MarkdownDocumentTile({
    super.key,
    required this.document,
    required this.onOpen,
    required this.onRename,
    required this.onMove,
    required this.onDelete,
  });

  final MarkdownDocument document;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onMove;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return _LibraryTile(
      key: ValueKey('markdown-document-${document.id}'),
      title: document.displayTitle,
      subtitle:
          'Markdown · ${_formatSize(document.size)}'
          '${document.encrypted ? (document.locked ? ' · 已锁定' : ' · 已加密') : ''}',
      icon: StrokeIcons.description,
      encrypted: document.encrypted,
      locked: document.locked,
      onOpen: onOpen,
      onRename: onRename,
      onMove: onMove,
      onDelete: onDelete,
    );
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

class _LibraryTile extends StatelessWidget {
  const _LibraryTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onOpen,
    required this.onRename,
    required this.onMove,
    required this.onDelete,
    this.encrypted = false,
    this.locked = false,
    this.vaultAction = '',
    this.onEncrypt,
    this.onDecrypt,
    this.onUnlock,
    this.onLock,
  });

  final String title;
  final String subtitle;
  final StrokeIcon icon;
  final bool encrypted;
  final bool locked;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onMove;
  final VoidCallback onDelete;
  final String vaultAction;
  final VoidCallback? onEncrypt;
  final VoidCallback? onDecrypt;
  final VoidCallback? onUnlock;
  final VoidCallback? onLock;

  @override
  Widget build(BuildContext context) {
    return MarkdownLibraryTile(
      title: title,
      subtitle: subtitle,
      icon: icon,
      onOpen: onOpen,
      encrypted: encrypted,
      locked: locked,
      trailing: AppPopupMenuButton<String>(
        tooltip: '更多操作',
        onSelected: (value) => switch (value) {
          'rename' => onRename(),
          'move' => onMove(),
          'delete' => onDelete(),
          'encrypt' => onEncrypt?.call(),
          'decrypt' => onDecrypt?.call(),
          'unlock' => onUnlock?.call(),
          'lock' => onLock?.call(),
          _ => null,
        },
        itemBuilder: (context) => [
          const AppMenuItem(value: 'rename', child: Text('重命名')),
          const AppMenuItem(value: 'move', child: Text('移动到')),
          const AppMenuItem(value: 'delete', child: Text('删除')),
          if (vaultAction == 'encrypt')
            const AppMenuItem(value: 'encrypt', child: Text('加密')),
          if (vaultAction == 'unlock') ...[
            const AppMenuItem(value: 'unlock', child: Text('解锁')),
            const AppMenuItem(value: 'decrypt', child: Text('解密')),
          ],
          if (vaultAction == 'decrypt') ...[
            const AppMenuItem(value: 'decrypt', child: Text('解密')),
            const AppMenuItem(value: 'lock', child: Text('立即锁定')),
          ],
        ],
      ),
    );
  }
}
