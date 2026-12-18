import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/pages/music_player/components/player_tool_sheets.dart';
import 'package:slime_works/view_models/music_player_viewmodel.dart';

/// 打开播放列表面板：重命名、批量识别、倍速、睡眠定时、A-B 复读与列表文件导入导出。
Future<void> showMusicPlayerSettingsSheet(
  BuildContext context,
  MusicPlayerViewModel viewModel, {
  required VoidCallback onRename,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      final s = AppSemantic.of(ctx);
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: DrawIcon(StrokeIcons.edit),
                title: const Text('重命名'),
                onTap: () {
                  Navigator.pop(ctx);
                  onRename();
                },
              ),
              ListTile(
                leading: DrawIcon(StrokeIcons.photoLibrary),
                title: const Text('更换封面'),
                onTap: () => Navigator.pop(ctx),
              ),
              ListTile(
                leading: DrawIcon(StrokeIcons.folder),
                title: const Text('移动到目录'),
                onTap: () => Navigator.pop(ctx),
              ),
              // 批量语音识别
              ListTile(
                leading: DrawIcon(StrokeIcons.recordVoiceOver),
                title: const Text('批量语音识别'),
                subtitle: Text(
                  '识别当前列表 ${viewModel.currentItems.length} 首歌曲',
                  style: AppTextStyles.caption(ctx),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  viewModel.transcribeAllItems();
                },
              ),
              Obx(
                () => ListTile(
                  key: const ValueKey('music_menu_speed'),
                  leading: DrawIcon(StrokeIcons.speed),
                  title: const Text('播放速度'),
                  trailing: Text(
                    formatPlaybackRate(viewModel.playbackRate.value),
                    style: AppTextStyles.caption(ctx),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    showPlaybackSpeedSheet(context, viewModel);
                  },
                ),
              ),
              Obx(
                () => ListTile(
                  key: const ValueKey('music_menu_sleep'),
                  leading: DrawIcon(StrokeIcons.timer),
                  title: const Text('睡眠定时器'),
                  trailing: Text(
                    viewModel.sleepTimerRemainingSeconds.value > 0
                        ? formatSleepTimerRemaining(
                            viewModel.sleepTimerRemainingSeconds.value,
                          )
                        : '关闭',
                    style: AppTextStyles.caption(ctx),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    showSleepTimerSheet(context, viewModel);
                  },
                ),
              ),
              Obx(
                () => ListTile(
                  key: const ValueKey('music_menu_ab_repeat'),
                  leading: DrawIcon(StrokeIcons.eventRepeat),
                  title: const Text('A-B 复读'),
                  trailing: Text(
                    viewModel.abRepeatActive ? '已设置' : '未设置',
                    style: AppTextStyles.caption(ctx),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    showABRepeatSheet(context, viewModel);
                  },
                ),
              ),
              ListTile(
                key: const ValueKey('music_menu_import_playlist'),
                leading: DrawIcon(StrokeIcons.upload),
                title: const Text('导入 M3U/PLS 播放列表'),
                onTap: () async {
                  Navigator.pop(ctx);
                  if (viewModel.currentPlaylistId.value == null) {
                    AppFeedback.info('请先选择或创建播放列表');
                    return;
                  }
                  final summary = await viewModel.pickAndImportPlaylist();
                  if (summary == null) return;
                  final extra = [
                    if (summary.missing > 0) '跳过 ${summary.missing} 个缺失文件',
                    if (summary.duplicates > 0) '去重 ${summary.duplicates} 条',
                  ].join('，');
                  AppFeedback.success(
                    '导入 ${summary.imported}/${summary.total} 首'
                    '${extra.isEmpty ? '' : '（$extra）'}',
                  );
                },
              ),
              ListTile(
                key: const ValueKey('music_menu_export_m3u'),
                leading: DrawIcon(StrokeIcons.download),
                title: const Text('导出当前列表为 M3U'),
                onTap: () async {
                  Navigator.pop(ctx);
                  if (viewModel.currentItems.isEmpty) {
                    AppFeedback.info('当前播放列表为空');
                    return;
                  }
                  final path = await viewModel.pickAndExportPlaylist(pls: false);
                  if (path != null) AppFeedback.success('已导出到 $path');
                },
              ),
              ListTile(
                key: const ValueKey('music_menu_export_pls'),
                leading: DrawIcon(StrokeIcons.download),
                title: const Text('导出当前列表为 PLS'),
                onTap: () async {
                  Navigator.pop(ctx);
                  if (viewModel.currentItems.isEmpty) {
                    AppFeedback.info('当前播放列表为空');
                    return;
                  }
                  final path = await viewModel.pickAndExportPlaylist(pls: true);
                  if (path != null) AppFeedback.success('已导出到 $path');
                },
              ),
              const AppDivider(),
              // 危险项整行染色：混在一列普通操作里最容易被顺手点到。
              ListTile(
                leading: DrawIcon(StrokeIcons.deleteOutline, color: s.danger.color),
                title: Text(
                  '删除播放列表',
                  style: AppTextStyles.rowTitle(ctx).copyWith(color: s.danger.color),
                ),
                onTap: () => Navigator.pop(ctx),
              ),
            ],
          ),
          ),
        );
    },
  );
}
