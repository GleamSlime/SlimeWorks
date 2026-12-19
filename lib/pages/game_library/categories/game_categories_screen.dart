import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_categories_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/pages/game_library/components/game_page_skeletons.dart';
import 'package:slime_works/core/widgets/app_menu.dart';

class GameCategoriesScreen extends BasePage<GameLibraryCategoriesViewModel> {
  const GameCategoriesScreen({super.key});

  @override
  State<GameCategoriesScreen> createState() => _GameCategoriesScreenState();
}

class _GameCategoriesScreenState
    extends BasePageState<GameLibraryCategoriesViewModel, GameCategoriesScreen> {
  @override
  bool get showAppBar => false;

  @override
  GameLibraryCategoriesViewModel createViewModel() => GameLibraryCategoriesViewModel();

  ScreenChromeData _buildChromeData() {
    return ScreenChromeData(
      title: '分类管理',
      mobileBodyHandlesInsets: true,
      actions: <Widget>[
        FilledButton.icon(
          onPressed: _showCreateDialog,
          icon: DrawIcon(StrokeIcons.createNewFolder),
          label: const Text('新增分类'),
        ),
      ],
      toolbar: SizedBox(
        width: scaleW(280),
        child: AppTextField(
          decoration: const InputDecoration(
            hintText: '搜索分类',
            prefixIcon: DrawIcon(StrokeIcons.search),
            isDense: true,
          ),
          onChanged: (String value) => viewModel.searchQuery.value = value,
        ),
      ),
      toolbarHeight: AppTheme.metrics.kSpace32,
    );
  }

  @override
  Widget buildLoadingSkeleton(BuildContext context) => const GameCategoriesSkeleton();

  @override
  Widget buildContent(BuildContext context) {
    return ScreenChrome(
      data: _buildChromeData(),
      child: Obx(() {
        final List<GameCategory> list = viewModel.filtered;
        if (list.isEmpty) {
          return const Center(child: Text('暂无分类，先创建一个吧'));
        }

        return Builder(builder: (bodyContext) => ListView.separated(
          padding: mobileContentPadding(bodyContext, EdgeInsets.all(AppTheme.metrics.kSpace16)),
          itemCount: list.length,
          separatorBuilder: (_, _) => SizedBox(height: AppTheme.metrics.kSpace8),
          itemBuilder: (BuildContext context, int index) {
            final GameCategory category = list[index];
            final s = AppSemantic.of(context);
            return Card(
              child: ListTile(
                leading: Text(
                  category.emoji,
                  style: AppTextStyles.role(
                    context,
                    fontSize: AppTheme.metrics.fontSize20,
                    color: s.textPrimary,
                  ),
                ),
                title: Text(category.name),
                subtitle: Text('游戏数量 ${category.gameCount}${category.isSystem ? ' · 系统分类' : ''}'),
                onTap: () {
                  GameCategoryDetailRoute(categoryId: category.id).push<void>(context);
                },
                trailing: category.isSystem
                    ? DrawIcon(StrokeIcons.lockOutline)
                    : AppPopupMenuButton<String>(
                        onSelected: (String value) {
                          if (value == 'edit') {
                            _showEditDialog(category);
                          }
                          if (value == 'delete') {
                            _confirmDelete(category);
                          }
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
              ),
            );
          },
        ));
      }),
    );
  }

  Future<void> _showCreateDialog() async {
    final TextEditingController nameController = TextEditingController();
    final TextEditingController emojiController = TextEditingController(text: '📁');

    await showDialog<void>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('新增分类'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              AppTextField(
                controller: nameController,
                decoration: const InputDecoration(labelText: '分类名'),
              ),
              AppTextField(
                controller: emojiController,
                decoration: const InputDecoration(labelText: 'Emoji'),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                await viewModel.addCategory(nameController.text, emojiController.text);
                if (!context.mounted) return;
                Navigator.of(context).pop();
              },
              child: const Text('保存'),
            ),
          ],
        );
      },
    );

    nameController.dispose();
    emojiController.dispose();
  }

  Future<void> _showEditDialog(GameCategory category) async {
    final TextEditingController nameController = TextEditingController(text: category.name);
    final TextEditingController emojiController = TextEditingController(text: category.emoji);

    await showDialog<void>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('编辑分类'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              AppTextField(
                controller: nameController,
                decoration: const InputDecoration(labelText: '分类名'),
              ),
              AppTextField(
                controller: emojiController,
                decoration: const InputDecoration(labelText: 'Emoji'),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                await viewModel.updateCategory(category, nameController.text, emojiController.text);
                if (!context.mounted) return;
                Navigator.of(context).pop();
              },
              child: const Text('保存'),
            ),
          ],
        );
      },
    );

    nameController.dispose();
    emojiController.dispose();
  }

  Future<void> _confirmDelete(GameCategory category) async {
    final confirmed = await AppDialog.confirm(
      context,
      title: '删除分类',
      message: '确认删除 ${category.name} 吗？',
      confirmLabel: '删除',
    );
    if (confirmed) {
      await viewModel.deleteCategory(category.id);
    }
  }
}
