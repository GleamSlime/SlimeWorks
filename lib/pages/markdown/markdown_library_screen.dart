import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';

import '../../components/icons/draw_icon.dart';
import '../../components/icons/stroke_geometry.dart';
import '../../components/icons/stroke_icons.g.dart';
import '../../core/theme/app_semantics.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/size_utils.dart';
import '../../core/viewmodels/base_page.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_refresh.dart';
import '../../core/widgets/app_skeleton.dart';
import '../../core/widgets/app_text_field.dart';
import '../../core/widgets/async_state_view.dart';
import '../../view_models/markdown/markdown_library_viewmodel.dart';
import 'models/markdown_models.dart';
import 'widgets/markdown_dialogs.dart';

class MarkdownLibraryScreen extends BasePage<MarkdownLibraryViewModel> {
  const MarkdownLibraryScreen({super.key});

  @override
  State<MarkdownLibraryScreen> createState() => _MarkdownLibraryScreenState();
}

class _MarkdownLibraryScreenState
    extends BasePageState<MarkdownLibraryViewModel, MarkdownLibraryScreen> {
  @override
  MarkdownLibraryViewModel createViewModel() => MarkdownLibraryViewModel();

  @override
  Widget buildLoadingSkeleton(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 600;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        compact ? AppTheme.metrics.kSpace12 : AppTheme.metrics.kSpace24,
        AppTheme.metrics.kSpace12 + MediaQuery.paddingOf(context).top,
        compact ? AppTheme.metrics.kSpace12 : AppTheme.metrics.kSpace24,
        AppTheme.metrics.kSpace16 + MediaQuery.paddingOf(context).bottom,
      ),
      child: ListSkeleton(
        itemCount: 9,
        leadingSize: AppTheme.metrics.iconSize40,
        padding: EdgeInsets.zero,
      ),
    );
  }

  @override
  Widget buildContent(BuildContext context) {
    return Obx(() {
      final vm = viewModel;
      final folders = vm.childFolders;
      final documents = vm.childDocuments;
      final breadcrumbs = vm.breadcrumbs;
      final m = AppTheme.metrics;
      final width = MediaQuery.sizeOf(context).width;
      final wide = width >= 900;
      final compact = width < 600;

      return Padding(
        padding: EdgeInsets.fromLTRB(
          compact ? m.kSpace12 : m.kSpace24,
          m.kSpace12 + MediaQuery.paddingOf(context).top,
          compact ? m.kSpace12 : m.kSpace24,
          m.kSpace16 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(context, compact),
            SizedBox(height: m.kSpace16),
            if (vm.inlineError.value.isNotEmpty &&
                (vm.hasTreeData || vm.loadError.value == null))
              _InlineError(
                message: vm.inlineError.value,
                onRetry: vm.loadError.value == null ? null : () => vm.reload(),
              ),
            Expanded(
              child: AppCard(
                hoverable: false,
                padding: EdgeInsets.zero,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (wide) _buildFolderTree(context),
                    if (wide) VerticalDivider(width: scaleW(1)),
                    Expanded(
                      child: Column(
                        children: [
                          _buildListToolbar(context, breadcrumbs),
                          Divider(height: scaleW(1)),
                          Expanded(
                            child: AppPullRefresh(
                              onRefresh: () => vm.reload(),
                              child:
                                  !vm.hasTreeData && vm.loadError.value != null
                                  ? RefreshableEmptyView(
                                      onRefresh: () => vm.reload(),
                                      child: AsyncErrorView(
                                        error: vm.loadError.value!,
                                        onRetry: () => vm.reload(),
                                      ),
                                    )
                                  : folders.isEmpty && documents.isEmpty
                                  ? _buildEmpty(context)
                                  : ListView(
                                      physics:
                                          const AlwaysScrollableScrollPhysics(),
                                      padding: EdgeInsets.symmetric(
                                        vertical: m.kSpace8,
                                      ),
                                      children: [
                                        for (final folder in folders)
                                          _FolderTile(
                                            folder: folder,
                                            onOpen: () =>
                                                vm.openFolder(folder.id),
                                            onRename: () =>
                                                _renameFolder(folder),
                                            onMove: () => _moveFolder(folder),
                                            onDelete: () =>
                                                _deleteFolder(folder),
                                            onEncrypt: () =>
                                                _encryptFolder(folder),
                                            onDecrypt: () =>
                                                _decryptFolder(folder),
                                            onUnlock: () =>
                                                _unlockFolder(folder),
                                            onLock: () => vm.lockFolder(folder),
                                          ),
                                        for (final document in documents)
                                          _DocumentTile(
                                            document: document,
                                            onOpen: () =>
                                                _openDocument(document),
                                            onRename: () =>
                                                _renameDocument(document),
                                            onMove: () =>
                                                _moveDocument(document),
                                            onDelete: () =>
                                                _deleteDocument(document),
                                          ),
                                      ],
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    });
  }

  Widget _buildHeader(BuildContext context, bool compact) {
    final m = AppTheme.metrics;
    final title = Row(
      children: [
        Container(
          width: scaleW(38),
          height: scaleW(38),
          decoration: BoxDecoration(
            color: AppSemantic.of(context).accentContainer,
            borderRadius: m.radiusCard,
          ),
          child: DrawIcon(
            StrokeIcons.description,
            color: AppSemantic.of(context).accentText,
          ),
        ),
        SizedBox(width: m.kSpace12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Markdown 文档',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (!compact) ...[
                SizedBox(height: scaleW(2)),
                Text(
                  '自动保存到当前节点，图片与正文一起管理',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: AppSemantic.of(context).textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (compact && context.canPop())
          IconButton(
            key: const ValueKey('markdown-library-back'),
            tooltip: '返回',
            onPressed: () => context.pop(),
            icon: const Icon(Icons.arrow_back),
          ),
        IconButton(
          tooltip: '刷新',
          onPressed: () => viewModel.reload(),
          icon: const DrawIcon(StrokeIcons.refresh),
        ),
        if (!compact) ...[
          SizedBox(width: m.kSpace4),
          OutlinedButton.icon(
            key: const ValueKey('markdown-new-folder'),
            onPressed: _createFolder,
            icon: const DrawIcon(StrokeIcons.createNewFolder),
            label: const Text('新建文件夹'),
          ),
          SizedBox(width: m.kSpace8),
          FilledButton.icon(
            key: const ValueKey('markdown-new-document'),
            onPressed: _createDocument,
            icon: const DrawIcon(StrokeIcons.add),
            label: const Text('新建文档'),
          ),
        ],
      ],
    );
    if (!compact) {
      return Row(
        children: [
          Expanded(child: title),
          actions,
        ],
      );
    }
    return Column(
      children: [
        Row(
          children: [
            Expanded(child: title),
            actions,
          ],
        ),
        SizedBox(height: m.kSpace10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('markdown-new-folder'),
                onPressed: _createFolder,
                icon: const DrawIcon(StrokeIcons.createNewFolder),
                label: const Text('新建文件夹'),
              ),
            ),
            SizedBox(width: m.kSpace8),
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey('markdown-new-document'),
                onPressed: _createDocument,
                icon: const DrawIcon(StrokeIcons.add),
                label: const Text('新建文档'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildFolderTree(BuildContext context) {
    final vm = viewModel;
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final roots =
        vm.tree.value.folders
            .where((folder) => folder.parentId.isEmpty)
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    return SizedBox(
      width: scaleW(238),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              m.kSpace16,
              m.kSpace14,
              m.kSpace16,
              m.kSpace8,
            ),
            child: Text(
              '文件夹',
              style: Theme.of(
                context,
              ).textTheme.labelMedium?.copyWith(color: s.textTertiary),
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.symmetric(horizontal: m.kSpace8),
              children: [
                _TreeTile(
                  label: '全部文档',
                  icon: StrokeIcons.folder,
                  selected: vm.currentFolderId.value.isEmpty,
                  onTap: vm.goRoot,
                ),
                for (final folder in roots)
                  _FolderBranch(
                    folder: folder,
                    depth: 0,
                    vm: vm,
                    selectedId: vm.currentFolderId.value,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildListToolbar(
    BuildContext context,
    List<MarkdownFolder> breadcrumbs,
  ) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final compact = MediaQuery.sizeOf(context).width < 600;
    final breadcrumbRow = Row(
      children: [
        if (breadcrumbs.isNotEmpty)
          IconButton(
            tooltip: '返回上级',
            onPressed: () {
              final parent = breadcrumbs.length > 1
                  ? breadcrumbs[breadcrumbs.length - 2].id
                  : '';
              viewModel.goToFolder(parent);
            },
            icon: const DrawIcon(StrokeIcons.arrowBack),
          ),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _BreadcrumbButton(
                  label: '根目录',
                  onTap: viewModel.goRoot,
                  current: breadcrumbs.isEmpty,
                ),
                for (var i = 0; i < breadcrumbs.length; i++) ...[
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: m.kSpace4),
                    child: DrawIcon(
                      StrokeIcons.chevronRight,
                      size: AppTheme.metrics.iconSize14,
                      color: s.textTertiary,
                    ),
                  ),
                  _BreadcrumbButton(
                    label: breadcrumbs[i].name,
                    current: i == breadcrumbs.length - 1,
                    onTap: () => viewModel.openFolder(breadcrumbs[i].id),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (!compact)
          SizedBox(
            width: scaleW(190),
            child: AppTextField(
              onChanged: (value) => viewModel.query.value = value,
              decoration: InputDecoration(
                hintText: '搜索当前目录',
                prefixIcon: const DrawIcon(StrokeIcons.search),
                isDense: true,
              ),
            ),
          ),
      ],
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        m.kSpace16,
        m.kSpace10,
        m.kSpace16,
        m.kSpace10,
      ),
      child: Column(
        children: [
          breadcrumbRow,
          if (compact) ...[
            SizedBox(height: m.kSpace8),
            AppTextField(
              onChanged: (value) => viewModel.query.value = value,
              decoration: InputDecoration(
                hintText: '搜索当前目录',
                prefixIcon: const DrawIcon(StrokeIcons.search),
                isDense: true,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(height: scaleW(90)),
        Icon(
          Icons.description_outlined,
          size: scaleW(48),
          color: s.textTertiary,
        ),
        SizedBox(height: m.kSpace12),
        Center(
          child: Text(
            viewModel.query.value.isEmpty ? '这个文件夹还是空的' : '没有匹配的文档',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        SizedBox(height: m.kSpace8),
        Center(
          child: Text(
            viewModel.query.value.isEmpty
                ? '新建一篇 Markdown，或整理一个子文件夹'
                : '换个关键词试试',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: s.textSecondary),
          ),
        ),
      ],
    );
  }

  Future<void> _createFolder() async {
    final name = await showMarkdownNameDialog(
      context,
      title: '新建文件夹',
      hint: '例如：学习笔记',
    );
    if (name != null && mounted) await viewModel.createFolder(name);
  }

  Future<void> _createDocument() async {
    final name = await showMarkdownNameDialog(
      context,
      title: '新建 Markdown 文档',
      hint: '输入文档标题',
    );
    if (name == null || !mounted) return;
    final document = await viewModel.createDocument(name);
    if (document != null && mounted) await _openDocument(document.document);
  }

  Future<void> _openDocument(MarkdownDocument document) async {
    await context.push(
      '/markdown/document/${Uri.encodeComponent(document.id)}',
    );
    // 标题、正文更新时间或删除可能发生在文档页；返回后立即刷新当前目录。
    if (mounted) await viewModel.reload(silent: true);
  }

  Future<void> _renameFolder(MarkdownFolder folder) async {
    final name = await showMarkdownNameDialog(
      context,
      title: '重命名文件夹',
      initialValue: folder.name,
      confirmLabel: '保存',
    );
    if (name != null) await viewModel.renameFolder(folder, name);
  }

  Future<void> _moveFolder(MarkdownFolder folder) async {
    final parentId = await showMarkdownMoveDialog(
      context,
      title: '移动文件夹',
      currentParentId: folder.parentId,
      folders: _folderOptions(excludingId: folder.id),
    );
    if (parentId != null) await viewModel.moveFolder(folder, parentId);
  }

  Future<void> _encryptFolder(MarkdownFolder folder) async {
    final result = await showMarkdownPasswordDialog(
      context,
      title: '加密文件夹',
      confirmLabel: '加密',
      requireConfirmation: true,
      description:
          '将递归加密“${folder.name}”及其子文件夹中的正文、图片和附件。'
          '标题和目录名仍可见；密码无法找回，请妥善保管。',
    );
    if (result == null || !mounted) return;
    await viewModel.encryptFolder(folder, result.password);
  }

  Future<void> _decryptFolder(MarkdownFolder folder) async {
    final result = await showMarkdownPasswordDialog(
      context,
      title: '解密文件夹',
      confirmLabel: '解密',
      description: '将递归解密“${folder.name}”及其子文件夹中的正文、图片和附件。',
    );
    if (result == null || !mounted) return;
    await viewModel.decryptFolder(folder, result.password);
  }

  Future<void> _unlockFolder(MarkdownFolder folder) async {
    final result = await showMarkdownPasswordDialog(
      context,
      title: '解锁文件夹',
      confirmLabel: '解锁',
      description: '解锁后可读取和编辑“${folder.name}”中的内容；节点重启后需重新解锁。',
    );
    if (result == null || !mounted) return;
    await viewModel.unlockFolder(folder, result.password);
  }

  Future<void> _deleteFolder(MarkdownFolder folder) async {
    final confirmed = await showMarkdownConfirmDialog(
      context,
      title: '删除文件夹？',
      message: '“${folder.name}”中的子文件夹、文档和图片都会被删除，且无法恢复。',
    );
    if (confirmed) await viewModel.deleteFolder(folder);
  }

  Future<void> _renameDocument(MarkdownDocument document) async {
    final name = await showMarkdownNameDialog(
      context,
      title: '重命名文档',
      initialValue: document.displayTitle,
      confirmLabel: '保存',
    );
    if (name != null) await viewModel.renameDocument(document, name);
  }

  Future<void> _moveDocument(MarkdownDocument document) async {
    final folderId = await showMarkdownMoveDialog(
      context,
      title: '移动文档',
      currentParentId: document.folderId,
      folders: _folderOptions(),
    );
    if (folderId != null) await viewModel.moveDocument(document, folderId);
  }

  List<MarkdownFolderOption> _folderOptions({String? excludingId}) {
    final byId = {for (final f in viewModel.tree.value.folders) f.id: f};
    String path(MarkdownFolder folder) {
      final names = <String>[folder.name];
      var parent = byId[folder.parentId];
      final visited = <String>{folder.id};
      while (parent != null && visited.add(parent.id)) {
        names.insert(0, parent.name);
        parent = byId[parent.parentId];
      }
      return names.join(' / ');
    }

    return viewModel
        .folderOptions(excludingId: excludingId)
        .map(
          (folder) => MarkdownFolderOption(id: folder.id, label: path(folder)),
        )
        .toList();
  }

  Future<void> _deleteDocument(MarkdownDocument document) async {
    final confirmed = await showMarkdownConfirmDialog(
      context,
      title: '删除文档？',
      message: '“${document.displayTitle}”及其上传的图片会被永久删除，且无法恢复。',
    );
    if (confirmed) await viewModel.deleteDocument(document);
  }
}

class _FolderBranch extends StatelessWidget {
  const _FolderBranch({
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
        _TreeTile(
          label: folder.name,
          icon: StrokeIcons.folder,
          depth: depth,
          selected: selectedId == folder.id,
          onTap: () => vm.openFolder(folder.id),
        ),
        for (final child in children)
          _FolderBranch(
            folder: child,
            depth: depth + 1,
            vm: vm,
            selectedId: selectedId,
          ),
      ],
    );
  }
}

class _TreeTile extends StatelessWidget {
  const _TreeTile({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.depth = 0,
  });

  final String label;
  final StrokeIcon icon;
  final bool selected;
  final VoidCallback onTap;
  final int depth;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.only(left: scaleW(depth * 12), bottom: scaleW(2)),
      child: Material(
        color: selected ? s.accentContainer : Colors.transparent,
        borderRadius: m.radiusControl,
        child: InkWell(
          borderRadius: m.radiusControl,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace10,
              vertical: m.kSpace8,
            ),
            child: Row(
              children: [
                DrawIcon(
                  icon,
                  size: AppTheme.metrics.iconSize18,
                  color: selected ? s.accentText : s.textSecondary,
                ),
                SizedBox(width: m.kSpace8),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: selected ? s.accentText : s.textPrimary,
                      fontWeight: selected ? FontWeight.w600 : null,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BreadcrumbButton extends StatelessWidget {
  const _BreadcrumbButton({
    required this.label,
    required this.onTap,
    required this.current,
  });

  final String label;
  final VoidCallback onTap;
  final bool current;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return TextButton(
      onPressed: current ? null : onTap,
      style: TextButton.styleFrom(
        minimumSize: Size(scaleW(32), scaleW(32)),
        padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace8),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: current ? s.textPrimary : s.textSecondary,
          fontWeight: current ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
    );
  }
}

class _FolderTile extends StatelessWidget {
  const _FolderTile({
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

class _DocumentTile extends StatelessWidget {
  const _DocumentTile({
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
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: m.kSpace16,
          vertical: m.kSpace10,
        ),
        child: Row(
          children: [
            Container(
              width: scaleW(36),
              height: scaleW(36),
              decoration: BoxDecoration(
                color: s.surfaceSunken,
                borderRadius: m.radiusControl,
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  DrawIcon(icon, color: s.accentText),
                  if (encrypted)
                    Positioned(
                      right: 1,
                      bottom: 1,
                      child: Icon(
                        locked ? Icons.lock_outline : Icons.lock_open_outlined,
                        size: scaleW(12),
                        color: s.accentText,
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(width: m.kSpace12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  SizedBox(height: scaleW(2)),
                  Text(
                    subtitle,
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: s.textTertiary),
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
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
                const PopupMenuItem(value: 'rename', child: Text('重命名')),
                const PopupMenuItem(value: 'move', child: Text('移动到')),
                const PopupMenuItem(value: 'delete', child: Text('删除')),
                if (vaultAction == 'encrypt')
                  const PopupMenuItem(value: 'encrypt', child: Text('加密')),
                if (vaultAction == 'unlock') ...[
                  const PopupMenuItem(value: 'unlock', child: Text('解锁')),
                  const PopupMenuItem(value: 'decrypt', child: Text('解密')),
                ],
                if (vaultAction == 'decrypt') ...[
                  const PopupMenuItem(value: 'decrypt', child: Text('解密')),
                  const PopupMenuItem(value: 'lock', child: Text('立即锁定')),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _InlineError extends StatelessWidget {
  const _InlineError({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return Container(
      margin: EdgeInsets.only(bottom: AppTheme.metrics.kSpace12),
      padding: EdgeInsets.symmetric(
        horizontal: AppTheme.metrics.kSpace12,
        vertical: AppTheme.metrics.kSpace8,
      ),
      decoration: BoxDecoration(
        color: s.danger.onContainer,
        borderRadius: AppTheme.metrics.radiusControl,
      ),
      child: Row(
        children: [
          Expanded(child: Text(message)),
          if (onRetry != null)
            TextButton(onPressed: onRetry, child: const Text('重试')),
        ],
      ),
    );
  }
}
