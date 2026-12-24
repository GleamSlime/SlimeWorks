import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/widgets/app_switch.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_settings_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';

class GameSettingsTab extends StatefulWidget {
  const GameSettingsTab({super.key});

  @override
  State<GameSettingsTab> createState() => _GameSettingsTabState();
}

class _GameSettingsTabState extends State<GameSettingsTab> {
  GameLibrarySettingsViewModel? _viewModel;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final vm = GameLibrarySettingsViewModel();
    await vm.onInitAsync();
    if (!mounted) {
      vm.onClose();
      return;
    }
    setState(() {
      _viewModel = vm;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _viewModel?.onClose();
    super.dispose();
  }

  Widget _buildSwitchRow({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
    required StrokeIcon icon,
  }) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.only(bottom: m.kSpace8),
      child: Row(
        children: [
          Container(
            width: m.kSpace32,
            height: m.kSpace32,
            decoration: BoxDecoration(
              color: s.accentContainer,
              borderRadius: m.radius8,
            ),
            child: DrawIcon(icon, size: m.iconSize16, color: s.accent),
          ),
          SizedBox(width: m.kSpace12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppTextStyles.rowTitle(context),
                ),
                SizedBox(height: m.kSpace2),
                Text(
                  subtitle,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.textTertiary,
                    height: 1.6,
                  ),
                ),
              ],
            ),
          ),
          AppSwitch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || _viewModel == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;

    return Obx(() {
      final GameLibrarySettings? settings = _viewModel!.settings.value;
      if (settings == null) {
        return const Center(child: CircularProgressIndicator());
      }

      return ListView(
        padding: mobileContentPadding(
          context,
          EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace16),
        ),
        children: <Widget>[
          SectionBadgeTitle('功能开关', icon: StrokeIcons.toggleOn),
          SizedBox(height: m.kSpace12),
          AppCard(hoverable: false, fullWidth: true,
            child: Column(
              children: [
                _buildSwitchRow(
                  title: '自动记录游玩时长',
                  subtitle: '启动游戏时自动添加会话记录（演示版为估算时长）',
                  value: settings.autoTrackPlayTime,
                  onChanged: (v) => _viewModel!.saveSettings(settings.copyWith(autoTrackPlayTime: v)),
                  icon: StrokeIcons.timer,
                ),
                Divider(height: m.kSpace8),
                _buildSwitchRow(
                  title: '自动保存编辑',
                  subtitle: '修改游戏详情后自动落盘',
                  value: settings.autoSave,
                  onChanged: (v) => _viewModel!.saveSettings(settings.copyWith(autoSave: v)),
                  icon: StrokeIcons.save,
                ),
                Divider(height: m.kSpace8),
                _buildSwitchRow(
                  title: '允许桌面端直接启动游戏',
                  subtitle: '仅在 Windows/macOS/Linux 生效',
                  value: settings.enableDesktopLaunch,
                  onChanged: (v) => _viewModel!.saveSettings(settings.copyWith(enableDesktopLaunch: v)),
                  icon: StrokeIcons.playCircleOutline,
                ),
              ],
            ),
          ),
          SizedBox(height: m.kSpace24),
          SectionBadgeTitle('排序与数据', icon: StrokeIcons.sort),
          SizedBox(height: m.kSpace12),
          AppCard(hoverable: false, fullWidth: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: m.kSpace32,
                      height: m.kSpace32,
                      decoration: BoxDecoration(
                        color: s.accentContainer,
                        borderRadius: m.radius8,
                      ),
                      child: DrawIcon(StrokeIcons.sort, size: m.iconSize16, color: s.accent),
                    ),
                    SizedBox(width: m.kSpace12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('默认排序', style: AppTextStyles.rowTitle(context)),
                          SizedBox(height: m.kSpace2),
                          Text(
                            settings.defaultSort,
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize12,
                              color: s.textTertiary,
                              height: 1.6,
                            ),
                          ),
                        ],
                      ),
                    ),
                    AppDropdownButton<String>(
                      value: settings.defaultSort,
                      items: const <DropdownMenuItem<String>>[
                        DropdownMenuItem<String>(value: 'updatedAt_desc', child: Text('最近更新')),
                        DropdownMenuItem<String>(value: 'name_asc', child: Text('名称 A-Z')),
                        DropdownMenuItem<String>(value: 'rating_desc', child: Text('评分高到低')),
                        DropdownMenuItem<String>(value: 'last_played_desc', child: Text('最近游玩')),
                      ],
                      onChanged: (String? value) {
                        if (value != null) {
                          _viewModel!.saveSettings(settings.copyWith(defaultSort: value));
                        }
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
          SizedBox(height: m.kSpace24),
          SectionBadgeTitle('数据备份', icon: StrokeIcons.backup),
          SizedBox(height: m.kSpace12),
          AppCard(hoverable: false, fullWidth: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '导出或导入游戏库数据，备份文件为 JSON 格式',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.textSecondary,
                    height: 1.6,
                  ),
                ),
                SizedBox(height: m.kSpace12),
                Wrap(
                  spacing: m.kSpace8,
                  children: <Widget>[
                    AnimatedButton(
                      onTap: _exportBackup,
                      icon: StrokeIcons.download,
                      label: '导出备份',
                    ),
                    OutlinedButton.icon(
                      onPressed: _importBackup,
                      icon: DrawIcon(StrokeIcons.upload),
                      label: const Text('导入备份'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          SizedBox(height: m.kSpace16),
          Text(
            '说明：AI 分析相关能力按迁移要求已排除，保留游戏管理、分类、详情、统计和设置功能。',
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              color: s.textTertiary,
              height: 1.6,
            ),
          ),
        ],
      );
    });
  }

  Future<void> _exportBackup() async {
    final String? path = await FilePicker.platform.saveFile(
      dialogTitle: '导出游戏库备份',
      fileName: 'game_library_backup.json',
      lockParentWindow: true,
    );
    if (path == null) {
      return;
    }

    final String jsonText = _viewModel!.exportBackupJson();
    await File(path).writeAsString(jsonText);
    if (!mounted) {
      return;
    }
    // TODO(#46): 真实备份未实现前只提示说明文件已生成，避免误导用户。
    AppFeedback.warning('已生成备份说明文件（暂未包含可恢复数据）: $path');
  }

  Future<void> _importBackup() async {
    final FilePickerResult? picked = await FilePicker.platform.pickFiles(
      dialogTitle: '导入游戏库备份',
      type: FileType.custom,
      allowedExtensions: <String>['json'],
      lockParentWindow: true,
    );
    final String? path = picked?.files.single.path;
    if (path == null) {
      return;
    }

    final String jsonText = await File(path).readAsString();
    await _viewModel!.importBackupJson(jsonText);
    if (!mounted) {
      return;
    }
    // TODO(#46): 导入恢复尚未实现，修复前不得提示成功。
    AppFeedback.warning('备份导入功能尚未实现，当前未修改任何数据');
  }
}
