import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';

import '../../components/icons/draw_icon.dart';
import '../../components/icons/stroke_icons.g.dart';
import '../../core/theme/app_semantics.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/size_utils.dart';
import '../../core/viewmodels/base_page.dart';
import '../../core/widgets/app_card.dart';
import '../../core/services/markdown_library_service.dart';
import '../../core/widgets/app_refresh.dart';
import '../../view_models/markdown/markdown_library_viewmodel.dart';
import 'models/markdown_models.dart';
import 'widgets/markdown_backup_dialog.dart';
import 'widgets/markdown_library_actions.dart';
import 'widgets/markdown_dialogs.dart';
import 'widgets/markdown_library_tile.dart';
import 'widgets/markdown_load_states.dart';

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
  Future<void> fetchData() => viewModel.reload(silent: true);

  @override
  Widget buildLoadingSkeleton(BuildContext context) {
    return const MarkdownLibrarySkeleton();
  }

  @override
  Widget buildLoadingContent(BuildContext context) =>
      _buildPage(context, initialLoading: true);

  @override
  Widget buildContent(BuildContext context) => _buildPage(context);

  Widget _buildPage(BuildContext context, {bool initialLoading = false}) {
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
              MarkdownInlineError(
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
                    if (wide)
                      initialLoading
                          ? const MarkdownFolderTreeSkeleton()
                          : _buildFolderTree(context),
                    if (wide) VerticalDivider(width: scaleW(1)),
                    Expanded(
                      child: Column(
                        children: [
                          initialLoading
                              ? const MarkdownListToolbarSkeleton()
                              : _buildListToolbar(context, breadcrumbs),
                          Divider(height: scaleW(1)),
                          Expanded(
                            child: initialLoading
                                ? const MarkdownLibrarySkeleton()
                                : AppPullRefresh(
                                    onRefresh: () => vm.reload(),
                                    child:
                                        !vm.hasTreeData &&
                                            vm.loadError.value != null
                                        ? MarkdownInitialErrorView(
                                            error: vm.loadError.value!,
                                            onRefresh: () => vm.reload(),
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
                                                MarkdownFolderTile(
                                                  folder: folder.copyWith(
                                                    locked: !viewModel
                                                        .isVaultUnlocked(
                                                          viewModel
                                                              .vaultIdForFolder(
                                                                folder,
                                                              ),
                                                        ),
                                                  ),
                                                  onOpen: () =>
                                                      _requestOpenFolder(
                                                        folder,
                                                      ),
                                                  onRename: () =>
                                                      _renameFolder(folder),
                                                  onMove: () =>
                                                      _moveFolder(folder),
                                                  onDelete: () =>
                                                      _deleteFolder(folder),
                                                  onEncrypt: () =>
                                                      _encryptFolder(folder),
                                                  onDecrypt: () =>
                                                      _decryptFolder(folder),
                                                  onUnlock: () =>
                                                      _unlockFolder(folder),
                                                  onLock: () =>
                                                      vm.lockFolder(folder),
                                                ),
                                              for (final document in documents)
                                                MarkdownDocumentTile(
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
              Text('备忘录', style: Theme.of(context).textTheme.titleLarge),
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
        MarkdownLibrarySearchButton(
          query: viewModel.query.value,
          folderId: viewModel.currentFolderId.value,
          onChanged: (value) => viewModel.query.value = value,
        ),
        if (!compact)
          IconButton(
            tooltip: '邮件备份',
            onPressed: _openBackupSettings,
            icon: const Icon(Icons.mark_email_read_outlined),
          ),
        if (!compact)
          IconButton(
            tooltip: '刷新',
            onPressed: () => viewModel.reload(),
            icon: const DrawIcon(StrokeIcons.refresh),
          ),
        if (!compact)
          IconButton(
            key: const ValueKey('markdown-new-folder'),
            tooltip: '新建文件夹',
            onPressed: _createFolder,
            icon: const DrawIcon(StrokeIcons.createNewFolder),
          ),
        if (compact)
          PopupMenuButton<String>(
            key: const ValueKey('markdown-backup-menu'),
            tooltip: '更多操作',
            onSelected: (value) {
              switch (value) {
                case 'backup':
                  _openBackupSettings();
                case 'refresh':
                  viewModel.reload();
                case 'folder':
                  _createFolder();
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'backup', child: Text('邮件备份')),
              PopupMenuItem(value: 'refresh', child: Text('刷新')),
              PopupMenuItem(value: 'folder', child: Text('新建文件夹')),
            ],
          ),
        IconButton(
          key: const ValueKey('markdown-new-document'),
          tooltip: '新建备忘录',
          onPressed: _createDocument,
          icon: const DrawIcon(StrokeIcons.add),
        ),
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
    return Row(
      children: [
        Expanded(child: title),
        actions,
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
                MarkdownTreeTile(
                  label: '全部文档',
                  icon: StrokeIcons.folder,
                  selected: vm.currentFolderId.value.isEmpty,
                  onTap: vm.goRoot,
                ),
                for (final folder in roots)
                  MarkdownFolderBranch(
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
    final breadcrumbRow = Row(
      children: [
        if (breadcrumbs.isNotEmpty)
          IconButton(
            tooltip: '返回上级',
            onPressed: () {
              final parent = breadcrumbs.length > 1
                  ? breadcrumbs[breadcrumbs.length - 2].id
                  : '';
              viewModel.requestOpenFolder(parent);
            },
            icon: const DrawIcon(StrokeIcons.arrowBack),
          ),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                MarkdownBreadcrumbButton(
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
                  MarkdownBreadcrumbButton(
                    label: breadcrumbs[i].name,
                    current: i == breadcrumbs.length - 1,
                    onTap: () => _requestOpenFolder(breadcrumbs[i]),
                  ),
                ],
              ],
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
      child: breadcrumbRow,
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

  Future<void> _openBackupSettings() async {
    await showMarkdownBackupDialog(
      context,
      api: GetIt.instance<MarkdownLibraryService>(),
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
      title: '新建备忘录',
      hint: '输入文档标题',
    );
    if (name == null || !mounted) return;
    final document = await viewModel.createDocument(name);
    if (document != null && mounted) await _openDocument(document.document);
  }

  Future<void> _requestOpenFolder(MarkdownFolder folder) async {
    if (await viewModel.requestOpenFolder(folder.id) || !mounted) return;
    await _showUnlockAndOpen(folder);
  }

  Future<void> _showUnlockAndOpen(MarkdownFolder folder) async {
    await showMarkdownPasswordDialog(
      context,
      title: '解锁并打开文件夹',
      confirmLabel: '解锁并打开',
      description: '请输入“${folder.name}”的密码；验证成功后才会显示内部文档。',
      onValidate: (password) async {
        String? error;
        final success = await viewModel.unlockAndOpen(
          folder.id,
          password,
          onError: (message) => error = message,
        );
        return success ? null : error ?? '解锁失败，请重试';
      },
    );
    if (!mounted) return;
    if (viewModel.currentFolderId.value != folder.id) {
      viewModel.cancelPendingUnlock();
    }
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
    await showMarkdownPasswordDialog(
      context,
      title: '解锁文件夹',
      confirmLabel: '解锁',
      description: '解锁后可读取和编辑“${folder.name}”中的内容；每次重启 App 或节点后都需重新验证。',
      onValidate: (password) async {
        String? error;
        final success = await viewModel.unlockFolder(
          folder,
          password,
          onError: (message) => error = message,
        );
        return success ? null : error ?? '解锁失败，请重试';
      },
    );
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
