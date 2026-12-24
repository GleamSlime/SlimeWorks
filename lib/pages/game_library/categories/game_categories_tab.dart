import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/core/widgets/app_menu.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_categories_viewmodel.dart';

/// 统一游戏页的「分类」页签：搜索、增删改与进入分类详情。
class GameCategoriesTab extends StatelessWidget {
  const GameCategoriesTab({super.key, required this.viewModel});

  final GameLibraryCategoriesViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Obx(() {
      final List<GameCategory> list = viewModel.filtered;
      if (list.isEmpty) {
        return EmptyState(
          title: viewModel.searchQuery.value.trim().isEmpty ? '暂无分类，先创建一个吧' : '没有匹配的分类',
          description: viewModel.searchQuery.value.trim().isEmpty
              ? '点击右上角「新增分类」创建自定义分类。'
              : '试试调整搜索关键词。',
          icon: StrokeIcons.folderOff,
        );
      }

      return Builder(
        builder: (BuildContext bodyContext) => ListView.separated(
          padding: mobileContentPadding(bodyContext, EdgeInsets.all(m.kSpace16)),
          itemCount: list.length,
          separatorBuilder: (_, _) => SizedBox(height: m.kSpace8),
          itemBuilder: (BuildContext context, int index) {
            final GameCategory category = list[index];
            return _CategoryCard(
              category: category,
              onTap: () => GameCategoryDetailRoute(categoryId: category.id).push<void>(context),
              onEdit: () => showCategoryEditDialog(context, viewModel, category),
              onDelete: () => confirmDeleteCategory(context, viewModel, category),
            );
          },
        ),
      );
    });
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({
    required this.category,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final GameCategory category;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AppCard(
      onTap: onTap,
      padding: EdgeInsets.symmetric(horizontal: m.kSpace16, vertical: m.kSpace12),
      child: Row(
        children: <Widget>[
          Container(
            width: m.kSpace40,
            height: m.kSpace40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: s.info.container,
              borderRadius: m.radiusCard,
            ),
            child: Text(
              category.emoji,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize20,
                color: s.textPrimary,
              ),
            ),
          ),
          SizedBox(width: m.kSpace12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  category.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.cardTitle(context),
                ),
                SizedBox(height: m.kSpace2),
                Text(
                  '${category.gameCount} 个游戏${category.isSystem ? ' · 系统分类' : ''}',
                  style: AppTextStyles.caption(context),
                ),
              ],
            ),
          ),
          if (category.isSystem)
            DrawIcon(StrokeIcons.lockOutline, size: m.iconSize16, color: s.textTertiary)
          else
            AppPopupMenuButton<String>(
              tooltip: '更多操作',
              onSelected: (String value) {
                if (value == 'edit') onEdit();
                if (value == 'delete') onDelete();
              },
              itemBuilder: (_) => <PopupMenuEntry<String>>[
                GlassMenuItem<String>(value: 'edit', label: '编辑', icon: StrokeIcons.edit),
                GlassMenuItem<String>(
                  value: 'delete',
                  label: '删除',
                  icon: StrokeIcons.deleteOutline,
                  destructive: true,
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// 弹出新增分类表单。
Future<void> showCategoryCreateDialog(
  BuildContext context,
  GameLibraryCategoriesViewModel viewModel,
) async {
  await _showCategoryEditor(context, viewModel, null);
}

/// 弹出编辑分类表单。
Future<void> showCategoryEditDialog(
  BuildContext context,
  GameLibraryCategoriesViewModel viewModel,
  GameCategory category,
) async {
  await _showCategoryEditor(context, viewModel, category);
}

/// 新增/编辑分类共用弹窗。
Future<void> _showCategoryEditor(
  BuildContext context,
  GameLibraryCategoriesViewModel viewModel,
  GameCategory? category,
) async {
  final TextEditingController nameController = TextEditingController(text: category?.name ?? '');
  final TextEditingController emojiController = TextEditingController(text: category?.emoji ?? '📁');
  final bool editing = category != null;

  await AppDialog.show<void>(
    context,
    title: editing ? '编辑分类' : '新增分类',
    maxWidth: scaleW(420),
    body: Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        AppTextField(
          controller: nameController,
          decoration: const InputDecoration(labelText: '分类名'),
        ),
        SizedBox(height: AppTheme.metrics.kSpace10),
        AppTextField(
          controller: emojiController,
          decoration: const InputDecoration(labelText: 'Emoji'),
        ),
      ],
    ),
    actions: <Widget>[
      Builder(
        builder: (BuildContext dialogContext) => TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('取消'),
        ),
      ),
      Builder(
        builder: (BuildContext dialogContext) => AnimatedButton(
          onTap: () async {
            if (category != null) {
              await viewModel.updateCategory(
                category,
                nameController.text.trim(),
                emojiController.text.trim(),
              );
            } else {
              await viewModel.addCategory(
                nameController.text.trim(),
                emojiController.text.trim(),
              );
            }
            if (!dialogContext.mounted) return;
            Navigator.of(dialogContext).pop();
          },
          label: '保存',
        ),
      ),
    ],
  );

  nameController.dispose();
  emojiController.dispose();
}

/// 删除分类前的确认弹窗。
Future<void> confirmDeleteCategory(
  BuildContext context,
  GameLibraryCategoriesViewModel viewModel,
  GameCategory category,
) async {
  final bool confirmed = await AppDialog.confirm(
    context,
    title: '删除分类',
    message: '确认删除 ${category.name} 吗？',
    confirmLabel: '删除',
    destructive: true,
  );
  if (confirmed) {
    await viewModel.deleteCategory(category.id);
  }
}
