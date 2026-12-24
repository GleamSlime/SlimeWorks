import 'dart:io';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_dropdown.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_library_viewmodel.dart';

/// 弹出添加游戏表单，保存成功后关闭弹窗。
Future<void> showGameAddDialog(
  BuildContext context,
  GameLibraryViewModel viewModel,
) async {
  final TextEditingController nameController = TextEditingController();
  final TextEditingController companyController = TextEditingController();
  final TextEditingController summaryController = TextEditingController();
  final TextEditingController ratingController = TextEditingController(text: '8.0');
  final TextEditingController releaseDateController = TextEditingController();
  final TextEditingController pathController = TextEditingController();
  final TextEditingController coverController = TextEditingController();
  GameStatus selectedStatus = GameStatus.notStarted;

  await AppDialog.show<void>(
    context,
    title: '添加游戏',
    maxWidth: scaleW(560),
    body: StatefulBuilder(
      builder: (BuildContext context, void Function(void Function()) setState) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            AppTextField(
              controller: nameController,
              decoration: const InputDecoration(labelText: '游戏名'),
            ),
            SizedBox(height: AppTheme.metrics.kSpace10),
            AppTextField(
              controller: companyController,
              decoration: const InputDecoration(labelText: '公司'),
            ),
            SizedBox(height: AppTheme.metrics.kSpace10),
            AppTextField(
              controller: summaryController,
              decoration: const InputDecoration(labelText: '简介'),
            ),
            SizedBox(height: AppTheme.metrics.kSpace10),
            AppTextField(
              controller: ratingController,
              decoration: const InputDecoration(labelText: '评分 (0-10)'),
              keyboardType: TextInputType.number,
            ),
            SizedBox(height: AppTheme.metrics.kSpace10),
            AppTextField(
              controller: releaseDateController,
              decoration: const InputDecoration(labelText: '发售日期 (YYYY-MM-DD)'),
            ),
            SizedBox(height: AppTheme.metrics.kSpace10),
            Row(
              children: <Widget>[
                Expanded(
                  child: AppTextField(
                    controller: pathController,
                    decoration: const InputDecoration(labelText: '启动路径（桌面端可用）'),
                  ),
                ),
                IconButton(
                  tooltip: '选择可执行文件',
                  onPressed: () async {
                    final String? picked = await viewModel.pickExecutablePath();
                    if (picked != null) {
                      pathController.text = picked;
                      if (nameController.text.trim().isEmpty) {
                        final String derived = viewModel.deriveGameName(picked);
                        if (derived.isNotEmpty) {
                          nameController.text = derived;
                        }
                      }
                    }
                  },
                  icon: DrawIcon(StrokeIcons.folderOpen),
                ),
              ],
            ),
            SizedBox(height: AppTheme.metrics.kSpace10),
            AppTextField(
              controller: coverController,
              decoration: const InputDecoration(labelText: '封面路径（可选）'),
            ),
            SizedBox(height: AppTheme.metrics.kSpace10),
            AppDropdownFormField<GameStatus>(
              initialValue: selectedStatus,
              decoration: const InputDecoration(labelText: '状态'),
              items: GameStatus.values
                  .map(
                    (GameStatus e) => DropdownMenuItem<GameStatus>(
                      value: e,
                      child: Text(e.label),
                    ),
                  )
                  .toList(growable: false),
              onChanged: (GameStatus? value) {
                if (value != null) {
                  setState(() => selectedStatus = value);
                }
              },
            ),
          ],
        );
      },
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
            final double rating = double.tryParse(ratingController.text.trim()) ?? 0;
            final GameItem? game = await viewModel.addGame(
              name: nameController.text,
              company: companyController.text,
              summary: summaryController.text,
              rating: rating,
              releaseDate: releaseDateController.text,
              path: pathController.text,
              status: selectedStatus,
              coverPath: coverController.text,
            );
            if (game == null || !dialogContext.mounted) return;
            Navigator.of(dialogContext).pop();
          },
          label: '保存',
        ),
      ),
    ],
  );

  nameController.dispose();
  companyController.dispose();
  summaryController.dispose();
  ratingController.dispose();
  releaseDateController.dispose();
  pathController.dispose();
  coverController.dispose();
}

/// 选择目录并批量导入游戏。
Future<void> batchImportGames(
  BuildContext context,
  GameLibraryViewModel viewModel,
) async {
  final int count = await viewModel.batchImportFromDirectory();
  if (count <= 0) {
    AppFeedback.warning('未导入新游戏（仅导入 API 能搜索到的游戏）');
    return;
  }
  AppFeedback.success('成功导入 $count 个游戏');
}

/// 删除单个游戏前的确认弹窗。
Future<void> confirmDeleteGame(
  BuildContext context,
  GameLibraryViewModel viewModel,
  GameItem game,
) async {
  final bool confirmed = await AppDialog.confirm(
    context,
    title: '删除游戏',
    message: '确认删除 ${game.name} 吗？此操作会删除游玩记录。',
    confirmLabel: '删除',
    destructive: true,
  );
  if (confirmed) {
    await viewModel.deleteGame(game.id);
  }
}

/// 批量删除选中游戏前的确认弹窗。
Future<void> confirmBatchDeleteGames(
  BuildContext context,
  GameLibraryViewModel viewModel,
) async {
  final int count = viewModel.selectedIds.length;
  final bool confirmed = await AppDialog.confirm(
    context,
    title: '批量删除',
    message: '确认删除选中的 $count 个游戏？此操作不可撤销。',
    confirmLabel: '删除',
    confirmColor: AppSemantic.of(context).danger.color,
  );
  if (confirmed) {
    await viewModel.batchDelete();
    AppFeedback.success('已删除 $count 个游戏');
  }
}

/// 批量刷新选中游戏的元数据。
Future<void> batchRefreshSelectedMetadata(
  BuildContext context,
  GameLibraryViewModel viewModel,
) async {
  final int count = viewModel.selectedIds.length;
  AppFeedback.info('正在刷新 $count 个游戏元数据...');
  await viewModel.batchRefreshMetadata();
  AppFeedback.success('元数据刷新完成');
}

/// 刷新单个游戏的元数据。
Future<void> refreshSingleGameMetadata(
  BuildContext context,
  GameLibraryViewModel viewModel,
  GameItem game,
) async {
  AppFeedback.info('正在刷新 ${game.name} 元数据...');
  final Set<String> saved = Set<String>.from(viewModel.selectedIds);
  viewModel.selectedIds.assignAll(<String>{game.id});
  await viewModel.batchRefreshMetadata();
  viewModel.selectedIds.assignAll(saved);
  AppFeedback.success('${game.name} 元数据已刷新');
}

/// 从卡片启动游戏；多 exe 且默认路径失效时弹出选择。
Future<void> launchGameFromCard(
  BuildContext context,
  GameLibraryViewModel viewModel,
  GameItem game,
) async {
  final List<String> exePaths = viewModel.getGameExePaths(game);
  String? selectedExe;
  if (exePaths.length > 1 && (game.path.trim().isEmpty || !File(game.path.trim()).existsSync())) {
    if (!context.mounted) return;
    selectedExe = await showExePickerDialog(context, exePaths);
    if (selectedExe == null) return;
  }
  await viewModel.launchGame(game, overrideExePath: selectedExe);
  if (viewModel.errorMessage != null) {
    AppFeedback.error(viewModel.errorMessage!);
  }
}

/// 弹出可执行文件选择弹窗，返回选中路径，取消返回 null。
Future<String?> showExePickerDialog(
  BuildContext context,
  List<String> exePaths,
) {
  final m = AppTheme.metrics;
  return AppDialog.show<String>(
    context,
    title: '选择启动文件',
    maxWidth: scaleW(420),
    body: Column(
      mainAxisSize: MainAxisSize.min,
      children: exePaths.map((String path) {
        final String name = path.split(Platform.pathSeparator).last;
        return Padding(
          padding: EdgeInsets.only(bottom: m.kSpace8),
          child: AppCard(
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace12,
              vertical: m.kSpace10,
            ),
            onTap: () => Navigator.of(context).pop(path),
            child: Row(
              children: <Widget>[
                DrawIcon(StrokeIcons.playArrow, size: m.iconSize18),
                SizedBox(width: m.kSpace8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(name, style: AppTextStyles.rowTitle(context)),
                      SizedBox(height: m.kSpace2),
                      Text(
                        path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.caption(context),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      }).toList(growable: false),
    ),
    actions: <Widget>[
      Builder(
        builder: (BuildContext dialogContext) => TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('取消'),
        ),
      ),
    ],
  );
}

/// 打开路径所在目录（跨平台）。
void openPathInFileManager(String path) {
  if (path.isEmpty) return;
  try {
    if (Platform.isWindows) {
      Process.start('explorer.exe', <String>[path]);
    } else if (Platform.isMacOS) {
      Process.start('open', <String>[path]);
    } else {
      Process.start('xdg-open', <String>[path]);
    }
  } catch (_) {}
}
