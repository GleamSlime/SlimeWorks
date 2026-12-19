import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/sidebar_business_row.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/view_models/markdown/markdown_library_viewmodel.dart';

import '../models/markdown_models.dart';

/// 备忘录业务内菜单：桌面端挂到左侧导航，窄屏/移动端作为页内目录页签复用。
class MarkdownLibrarySidebar extends StatelessWidget {
  const MarkdownLibrarySidebar({
    super.key,
    required this.viewModel,
    required this.onOpenRoot,
    required this.onOpenFolder,
  });

  final MarkdownLibraryViewModel viewModel;
  final VoidCallback onOpenRoot;
  final ValueChanged<MarkdownFolder> onOpenFolder;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(context),
        const AppDivider(),
        Expanded(child: Obx(() => _buildTree(context))),
      ],
    );
  }

  /// 标题与当前文档总数。
  Widget _buildHeader(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        m.kSpace16,
        m.kSpace12,
        m.kSpace16,
        m.kSpace8,
      ),
      child: Row(
        children: [
          Expanded(child: Text('备忘录', style: AppTextStyles.cardTitle(context))),
          Obx(
            () => Text(
              '${viewModel.tree.value.documents.length} 篇',
              style: AppTextStyles.caption(
                context,
              ).copyWith(color: s.textTertiary),
            ),
          ),
        ],
      ),
    );
  }

  /// 「全部文档」入口与多级文件夹树。
  Widget _buildTree(BuildContext context) {
    final vm = viewModel;
    final tree = vm.tree.value;
    final currentId = vm.currentFolderId.value;
    final roots =
        tree.folders.where((folder) => folder.parentId.isEmpty).toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    return ListView(
      key: const ValueKey('markdown-sidebar-tree'),
      padding: EdgeInsets.symmetric(vertical: AppTheme.metrics.kSpace4),
      children: [
        _buildRootRow(context, tree.documents.length, currentId.isEmpty),
        if (roots.isNotEmpty) _buildSectionLabel(context, '文件夹'),
        for (final folder in roots)
          _MarkdownSidebarFolderBranch(
            folder: folder,
            depth: 0,
            vm: vm,
            selectedId: currentId,
            onOpenFolder: onOpenFolder,
          ),
        if (roots.isEmpty) _buildEmptyHint(context),
      ],
    );
  }

  /// 根目录入口行。
  Widget _buildRootRow(BuildContext context, int documentCount, bool selected) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return SidebarBusinessMenuRow(
      key: const ValueKey('markdown-sidebar-all'),
      selected: selected,
      leading: DrawIcon(
        StrokeIcons.description,
        size: m.iconSize18,
        color: selected ? s.accent : s.textTertiary,
      ),
      title: '全部文档',
      subtitle: documentCount > 0 ? '$documentCount 篇文档' : null,
      onTap: onOpenRoot,
    );
  }

  /// 文件夹分组标题。
  Widget _buildSectionLabel(BuildContext context, String label) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        m.kSpace16,
        m.kSpace12,
        m.kSpace16,
        m.kSpace4,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: m.fontSize11,
          fontWeight: FontWeight.w600,
          color: s.textTertiary,
          letterSpacing: 1.2,
        ),
      ),
    );
  }

  /// 没有文件夹时的轻提示，列表空态仍由右侧内容区表达。
  Widget _buildEmptyHint(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        m.kSpace16,
        m.kSpace16,
        m.kSpace16,
        m.kSpace8,
      ),
      child: Text(
        '还没有文件夹',
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: s.textTertiary),
      ),
    );
  }
}

/// 递归渲染文件夹分支，缩进封顶避免深层目录挤没文字。
class _MarkdownSidebarFolderBranch extends StatelessWidget {
  const _MarkdownSidebarFolderBranch({
    required this.folder,
    required this.depth,
    required this.vm,
    required this.selectedId,
    required this.onOpenFolder,
  });

  final MarkdownFolder folder;
  final int depth;
  final MarkdownLibraryViewModel vm;
  final String selectedId;
  final ValueChanged<MarkdownFolder> onOpenFolder;

  @override
  Widget build(BuildContext context) {
    final children =
        vm.tree.value.folders
            .where((item) => item.parentId == folder.id)
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final selected = selectedId == folder.id;
    final indent = scaleW(math.min(depth, 4) * 8.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.only(left: indent),
          child: SidebarBusinessMenuRow(
            key: ValueKey('markdown-sidebar-folder-${folder.id}'),
            selected: selected,
            leading: DrawIcon(
              StrokeIcons.folder,
              size: m.iconSize18,
              color: selected
                  ? s.accent
                  : s.accent.withValues(alpha: 0.7),
            ),
            title: folder.name,
            titleColor: selected ? s.accentText : s.textPrimary,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            trailing: folder.encrypted
                ? Icon(
                    folder.locked
                        ? Icons.lock_outline
                        : Icons.lock_open_outlined,
                    size: m.iconSize14,
                    color: selected ? s.accentText : s.textTertiary,
                  )
                : null,
            onTap: () => onOpenFolder(folder),
          ),
        ),
        for (final child in children)
          _MarkdownSidebarFolderBranch(
            folder: child,
            depth: depth + 1,
            vm: vm,
            selectedId: selectedId,
            onOpenFolder: onOpenFolder,
          ),
      ],
    );
  }
}
